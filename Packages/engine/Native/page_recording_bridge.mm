#include "chrome/browser/arx/page_recording_bridge.h"

#import <AppKit/AppKit.h>

#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/json/json_reader.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "base/task/sequenced_task_runner.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/values.h"
#include "chrome/browser/arx/devtools_bridge.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "chrome/browser/arx/protocol_session.h"
#include "chrome/browser/arx/virtual_viewport_bridge.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "ui/gfx/geometry/size.h"

namespace arx {
namespace {

using devtools::IsError;
using devtools::ProtocolSession;

// BrowserCore's PageRecording ranges; the app checks them first.
constexpr size_t kMaximumRecordings = 4;
constexpr uint32_t kMaximumFramesPerSecond = 60;
constexpr uint32_t kMinimumFrameSide = 16;
constexpr uint32_t kMaximumFrameSide = 3840;
constexpr size_t kMaximumClockScriptBytes = 262144;
// ArxEngineCapturePageRegion's limits.
constexpr uint32_t kMaximumDimension = 16384;
constexpr uint64_t kMaximumPixels = 67108864;
constexpr uint64_t kMaximumEncodedBytes = 67108864;
constexpr uint32_t kMaximumTimeoutMs = 30000;
// How long the clock may take to install or to step one frame.
constexpr base::TimeDelta kClockTimeout = base::Seconds(10);
// A frame's capture waits for the engine's one capture slot this long, at most.
constexpr base::TimeDelta kBusyRetry = base::Milliseconds(15);
constexpr int kMaximumBusyRetries = 200;
// How often a recording looks for its session closing.
constexpr base::TimeDelta kWatchInterval = base::Milliseconds(500);
// Region captures a recording asks for, numbered apart from the app's own.
constexpr uint64_t kCaptureRequestBase = uint64_t{1} << 62;

// The clock the app's script defines in the page's main world.
constexpr char kClock[] = "globalThis[Symbol.for(\"arx.recordingClock\")]";

bool ValidLimits(const ArxPageCaptureLimits& limits) {
  return limits.maximum_dimension > 0 && limits.maximum_dimension <= kMaximumDimension &&
         limits.maximum_pixels > 0 && limits.maximum_pixels <= kMaximumPixels &&
         limits.maximum_encoded_bytes > 0 && limits.maximum_encoded_bytes <= kMaximumEncodedBytes &&
         limits.timeout_ms > 0 && limits.timeout_ms <= kMaximumTimeoutMs;
}

bool ValidOptions(const ArxPageRecordingOptions& options) {
  if (options.frames_per_second < 1 || options.frames_per_second > kMaximumFramesPerSecond)
    return false;
  switch (options.timing) {
    case ARX_PAGE_RECORDING_REAL_TIME:
      return options.maximum_width >= kMinimumFrameSide &&
             options.maximum_width <= kMaximumFrameSide &&
             options.maximum_height >= kMinimumFrameSide &&
             options.maximum_height <= kMaximumFrameSide && options.jpeg_quality >= 1 &&
             options.jpeg_quality <= 100;
    case ARX_PAGE_RECORDING_DETERMINISTIC: {
      if (!options.clock_script || !ValidLimits(options.limits)) return false;
      const size_t size = strnlen(options.clock_script, kMaximumClockScriptBytes + 1);
      return size > 0 && size <= kMaximumClockScriptBytes;
    }
  }
  return false;
}

// Whether a Runtime.evaluate reply returned true, with no exception.
bool EvaluatedTrue(const std::string& reply) {
  if (IsError(reply)) return false;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(reply, base::JSON_PARSE_RFC);
  const base::DictValue* result = value ? value->FindDict("result") : nullptr;
  if (!result || result->Find("exceptionDetails")) return false;
  const base::DictValue* returned = result->FindDict("result");
  const std::optional<bool> flag = returned ? returned->FindBool("value") : std::nullopt;
  return flag.value_or(false);
}

base::DictValue Evaluation(std::string expression) {
  base::DictValue params;
  params.Set("expression", std::move(expression));
  params.Set("returnByValue", true);
  params.Set("awaitPromise", true);
  params.Set("userGesture", false);
  return params;
}

// A JPEG's size, from its first start-of-frame segment.
bool JPEGSize(const std::vector<uint8_t>& jpeg, uint32_t* width, uint32_t* height) {
  if (jpeg.size() < 4 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return false;
  size_t at = 2;
  while (at + 4 <= jpeg.size()) {
    if (jpeg[at] != 0xFF) return false;
    const uint8_t marker = jpeg[at + 1];
    if (marker == 0xFF) {
      ++at;
      continue;
    }
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD8)) {
      at += 2;
      continue;
    }
    const size_t length = (static_cast<size_t>(jpeg[at + 2]) << 8) | jpeg[at + 3];
    if (length < 2) return false;
    const bool start_of_frame =
        marker >= 0xC0 && marker <= 0xCF && marker != 0xC4 && marker != 0xC8 && marker != 0xCC;
    if (start_of_frame) {
      if (at + 9 > jpeg.size()) return false;
      *height = (static_cast<uint32_t>(jpeg[at + 5]) << 8) | jpeg[at + 6];
      *width = (static_cast<uint32_t>(jpeg[at + 7]) << 8) | jpeg[at + 8];
      return *width > 0 && *height > 0;
    }
    at += 2 + length;
  }
  return false;
}

// A screencast frame, decoded off the UI sequence: it carries the whole JPEG as base64.
struct ScreencastFrame {
  bool decoded = false;
  std::vector<uint8_t> jpeg;
  uint32_t width = 0, height = 0;
};

ScreencastFrame DecodeScreencastFrame(std::string data) {
  ScreencastFrame frame;
  std::optional<std::vector<uint8_t>> jpeg = base::Base64Decode(data);
  if (!jpeg || !JPEGSize(*jpeg, &frame.width, &frame.height)) return frame;
  frame.jpeg = std::move(*jpeg);
  frame.decoded = true;
  return frame;
}

uint64_t NextCaptureRequest() {
  static uint64_t next = kCaptureRequestBase;
  return ++next;
}

class PageRecording;

std::map<uint64_t, std::unique_ptr<PageRecording>>& Recordings() {
  static base::NoDestructor<std::map<uint64_t, std::unique_ptr<PageRecording>>> recordings;
  return *recordings;
}

// A region capture in flight, by its request, to the recording that asked.
std::map<uint64_t, uint64_t>& CaptureRequests() {
  static base::NoDestructor<std::map<uint64_t, uint64_t>> requests;
  return *requests;
}

PageRecording* FindRecording(uint64_t request) {
  auto found = Recordings().find(request);
  return found == Recordings().end() ? nullptr : found->second.get();
}

void CaptureReplied(void*, uint64_t capture, ArxCaptureStatus status,
                    const ArxPageCaptureSnapshot* snapshot);

// One page's recording, on a DevTools session of its own: device emulation
// stays on a virtual viewport's session, and the deterministic frames go
// through ArxEngineCapturePageRegion, which picks the right one.
class PageRecording final : public content::WebContentsObserver {
 public:
  PageRecording(content::WebContents* contents, uint64_t page, uint64_t request,
                const ArxPageRecordingOptions& options, ArxPageRecordingFrameCallback frame,
                ArxPageRecordingEndCallback ended, void* context)
      : WebContentsObserver(contents), page_(page), request_(request), options_(options),
        clock_script_(options.timing == ARX_PAGE_RECORDING_DETERMINISTIC ? options.clock_script
                                                                        : ""),
        frame_(frame), ended_(ended), context_(context),
        frame_ms_(1000.0 / options.frames_per_second) {
    options_.clock_script = nullptr;
  }

  ~PageRecording() override {
    for (auto it = CaptureRequests().begin(); it != CaptureRequests().end();) {
      it = it->second == request_ ? CaptureRequests().erase(it) : std::next(it);
    }
  }

  bool deterministic() const { return options_.timing == ARX_PAGE_RECORDING_DETERMINISTIC; }

  ArxPageRecordingStartStatus Start() {
    session_ = base::MakeRefCounted<ProtocolSession>(web_contents());
    if (!session_->Attach()) return ARX_PAGE_RECORDING_FAILED;
    start_ = base::TimeTicks::Now();
    wall_start_ = base::Time::Now();
    watch_.Start(FROM_HERE, kWatchInterval,
                 base::BindRepeating(&PageRecording::Watch, base::Unretained(this)));
    if (deterministic()) {
      clock_timer_.Start(FROM_HERE, kClockTimeout,
                         base::BindOnce(&PageRecording::End, weak_factory_.GetWeakPtr(),
                                        ARX_PAGE_RECORDING_ENDED_CLOCK_FAILED));
      session_->Send("Runtime.evaluate", Evaluation(clock_script_),
                     base::BindOnce(&PageRecording::ClockInstalled, weak_factory_.GetWeakPtr()));
      return ARX_PAGE_RECORDING_OK;
    }
    decoder_ = base::ThreadPool::CreateSequencedTaskRunner({base::TaskPriority::USER_VISIBLE});
    session_->SetEventHandler(
        base::BindRepeating(&PageRecording::Event, weak_factory_.GetWeakPtr()));
    base::DictValue params;
    params.Set("format", "jpeg");
    params.Set("quality", static_cast<int>(options_.jpeg_quality));
    params.Set("maxWidth", static_cast<int>(options_.maximum_width));
    params.Set("maxHeight", static_cast<int>(options_.maximum_height));
    params.Set("everyNthFrame", 1);
    session_->Send("Page.startScreencast", std::move(params),
                   base::BindOnce(&PageRecording::ScreencastStarted, weak_factory_.GetWeakPtr()));
    return ARX_PAGE_RECORDING_OK;
  }

  bool RequestFrame() {
    if (ended_flag_) return false;
    if (!deterministic()) {
      // The app is done with the oldest frame it has: the screencast may send another.
      if (!unacknowledged_.empty()) {
        base::DictValue ack;
        ack.Set("sessionId", unacknowledged_.front());
        unacknowledged_.pop_front();
        session_->Send("Page.screencastFrameAck", std::move(ack));
      }
      return true;
    }
    if (awaiting_) return false;
    awaiting_ = true;
    if (clock_installed_) Advance();
    return true;
  }

  // Ends once; the app hears on a later turn, outside any observer or DevTools stack.
  void End(ArxPageRecordingEnd reason) {
    if (ended_flag_) return;
    ended_flag_ = true;
    watch_.Stop();
    clock_timer_.Stop();
    weak_factory_.InvalidateWeakPtrs();
    if (session_ && session_->attached()) {
      session_->SetEventHandler({});
      if (deterministic() && clock_installed_) {
        // The page's clock goes back to real time. The reply holds the session
        // until the page has run it.
        session_->Send("Runtime.evaluate", Evaluation(std::string(kClock) + "?.restore() ?? true"),
                       base::BindOnce([](scoped_refptr<ProtocolSession>, std::string) {},
                                      session_));
      } else if (!deterministic()) {
        session_->Send("Page.stopScreencast", base::DictValue());
      }
    }
    session_.reset();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
        base::BindOnce(
            [](uint64_t request, ArxPageRecordingEnd reason) {
              auto node = Recordings().extract(request);
              if (node.empty()) return;
              PageRecording* recording = node.mapped().get();
              recording->ended_(recording->context_, request, reason);
              base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(
                  FROM_HERE, std::move(node.mapped()));
            },
            request_, reason));
  }

  // Ends with no callback: shutdown.
  void Silence() {
    ended_flag_ = true;
    watch_.Stop();
    clock_timer_.Stop();
    weak_factory_.InvalidateWeakPtrs();
    session_.reset();
  }

  void Captured(ArxCaptureStatus status, const ArxPageCaptureSnapshot* snapshot) {
    if (ended_flag_) return;
    if (status == ARX_CAPTURE_BUSY && busy_retries_ < kMaximumBusyRetries) {
      ++busy_retries_;
      base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(FROM_HERE,
          base::BindOnce(&PageRecording::Capture, weak_factory_.GetWeakPtr()), kBusyRetry);
      return;
    }
    if (status != ARX_CAPTURE_SUCCESS || !snapshot || !snapshot->png) {
      End(ARX_PAGE_RECORDING_ENDED_CAPTURE_FAILED);
      return;
    }
    busy_retries_ = 0;
    awaiting_ = false;
    const ArxPageRecordingFrame frame = {
        snapshot->png, snapshot->png_size, /*png=*/true, snapshot->width, snapshot->height,
        clock_ms_, snapshot->captured_width, snapshot->captured_height, index_++};
    // A posted reply on the UI sequence, outside any observer stack. Swift copies
    // the borrowed PNG before it returns.
    frame_(context_, request_, &frame);
  }

  // content::WebContentsObserver:
  void WebContentsDestroyed() override { End(ARX_PAGE_RECORDING_ENDED_PAGE_GONE); }
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override {
    End(ARX_PAGE_RECORDING_ENDED_PAGE_GONE);
  }
  void DidFinishNavigation(content::NavigationHandle* navigation) override {
    if (deterministic() && navigation->IsInPrimaryMainFrame() && navigation->HasCommitted() &&
        !navigation->IsSameDocument())
      End(ARX_PAGE_RECORDING_ENDED_NAVIGATED);
  }

 private:
  void Watch() {
    if (!session_ || !session_->attached()) End(ARX_PAGE_RECORDING_ENDED_SESSION_CLOSED);
  }

  void ClockInstalled(std::string reply) {
    clock_timer_.Stop();
    if (!EvaluatedTrue(reply)) {
      End(reply.empty() ? ARX_PAGE_RECORDING_ENDED_SESSION_CLOSED
                        : ARX_PAGE_RECORDING_ENDED_CLOCK_FAILED);
      return;
    }
    clock_installed_ = true;
    if (awaiting_) Advance();
  }

  // Frame 0 is the page as it is; each later one is a frame's time on.
  void Advance() {
    if (DevToolsIsOpen(web_contents())) {
      End(ARX_PAGE_RECORDING_ENDED_DEVTOOLS);
      return;
    }
    if (index_ == 0) {
      Capture();
      return;
    }
    clock_timer_.Start(FROM_HERE, kClockTimeout,
                       base::BindOnce(&PageRecording::End, weak_factory_.GetWeakPtr(),
                                      ARX_PAGE_RECORDING_ENDED_CLOCK_FAILED));
    session_->Send("Runtime.evaluate",
                   Evaluation(std::string(kClock) + "?.step(" +
                              base::NumberToString(frame_ms_) + ") ?? false"),
                   base::BindOnce(&PageRecording::Stepped, weak_factory_.GetWeakPtr()));
  }

  void Stepped(std::string reply) {
    clock_timer_.Stop();
    if (!EvaluatedTrue(reply)) {
      End(reply.empty() ? ARX_PAGE_RECORDING_ENDED_SESSION_CLOSED
                        : ARX_PAGE_RECORDING_ENDED_CLOCK_FAILED);
      return;
    }
    clock_ms_ += frame_ms_;
    Capture();
  }

  void Capture() {
    if (ended_flag_) return;
    const uint64_t capture = NextCaptureRequest();
    CaptureRequests()[capture] = request_;
    const ArxPageRegion region = {0, 0, 0, 0, /*visible_viewport=*/true};
    if (!ArxEngineCapturePageRegion(page_, capture, &region, &options_.limits, &CaptureReplied,
                                    nullptr)) {
      CaptureRequests().erase(capture);
      End(ARX_PAGE_RECORDING_ENDED_CAPTURE_FAILED);
    }
  }

  void ScreencastStarted(std::string reply) {
    if (IsError(reply))
      End(reply.empty() ? ARX_PAGE_RECORDING_ENDED_SESSION_CLOSED
                        : ARX_PAGE_RECORDING_ENDED_CAPTURE_FAILED);
  }

  void Event(const std::string& method, base::DictValue params) {
    if (method != "Page.screencastFrame") return;
    const std::optional<int> session = params.FindInt("sessionId");
    std::string* data = params.FindString("data");
    if (!session || !data) return;
    const base::DictValue* metadata = params.FindDict("metadata");
    double timestamp_ms = (base::TimeTicks::Now() - start_).InMillisecondsF();
    double width = 0, height = 0;
    if (metadata) {
      if (std::optional<double> seconds = metadata->FindDouble("timestamp"))
        timestamp_ms = *seconds * 1000 - wall_start_.InMillisecondsFSinceUnixEpoch();
      width = metadata->FindDouble("deviceWidth").value_or(0);
      height = metadata->FindDouble("deviceHeight").value_or(0);
    }
    if (width <= 0 || height <= 0) {
      if (auto* view = web_contents()->GetRenderWidgetHostView()) {
        const gfx::Size size = view->GetVisibleViewportSize();
        width = size.width();
        height = size.height();
      }
    }
    decoder_->PostTaskAndReplyWithResult(FROM_HERE,
        base::BindOnce(&DecodeScreencastFrame, std::move(*data)),
        base::BindOnce(&PageRecording::Decoded, weak_factory_.GetWeakPtr(), *session,
                       std::max(0.0, timestamp_ms), width, height));
  }

  void Decoded(int session, double timestamp_ms, double width, double height,
               ScreencastFrame decoded) {
    if (ended_flag_) return;
    unacknowledged_.push_back(session);
    if (!decoded.decoded || width <= 0 || height <= 0) {
      // Nothing to show: let the next one come.
      RequestFrame();
      return;
    }
    const ArxPageRecordingFrame frame = {
        decoded.jpeg.data(), decoded.jpeg.size(), /*png=*/false, decoded.width, decoded.height,
        timestamp_ms, width, height, index_++};
    frame_(context_, request_, &frame);
  }

  const uint64_t page_;
  const uint64_t request_;
  ArxPageRecordingOptions options_;
  const std::string clock_script_;
  const ArxPageRecordingFrameCallback frame_;
  const ArxPageRecordingEndCallback ended_;
  void* const context_;
  const double frame_ms_;
  scoped_refptr<ProtocolSession> session_;
  scoped_refptr<base::SequencedTaskRunner> decoder_;
  base::TimeTicks start_;
  base::Time wall_start_;
  // Screencast frames the app has and hasn't asked past.
  std::deque<int> unacknowledged_;
  double clock_ms_ = 0;
  uint64_t index_ = 0;
  int busy_retries_ = 0;
  bool clock_installed_ = false;
  bool awaiting_ = false;
  bool ended_flag_ = false;
  base::OneShotTimer clock_timer_;
  base::RepeatingTimer watch_;
  base::WeakPtrFactory<PageRecording> weak_factory_{this};
};

void CaptureReplied(void*, uint64_t capture, ArxCaptureStatus status,
                    const ArxPageCaptureSnapshot* snapshot) {
  auto found = CaptureRequests().find(capture);
  if (found == CaptureRequests().end()) return;
  const uint64_t request = found->second;
  CaptureRequests().erase(found);
  if (PageRecording* recording = FindRecording(request)) recording->Captured(status, snapshot);
}

}  // namespace

bool RecordsPage(content::WebContents* contents) {
  if (!contents) return false;
  for (const auto& [_, recording] : Recordings())
    if (recording->web_contents() == contents) return true;
  return false;
}

void StopPageRecordings() {
  std::map<uint64_t, std::unique_ptr<PageRecording>> recordings = std::move(Recordings());
  Recordings().clear();
  for (auto& [_, recording] : recordings) recording->Silence();
  recordings.clear();
  CaptureRequests().clear();
}

}  // namespace arx

extern "C" __attribute__((visibility("default")))
ArxPageRecordingStartStatus ArxEngineStartPageRecording(uint64_t page, uint64_t request,
                                                        const ArxPageRecordingOptions* options,
                                                        ArxPageRecordingFrameCallback frame,
                                                        ArxPageRecordingEndCallback ended,
                                                        void* context) {
  CHECK([NSThread isMainThread]);
  if (!arx::IsEmbedded()) return ARX_PAGE_RECORDING_UNKNOWN_PAGE;
  content::WebContents* contents = arx::PageContents(page);
  if (!contents || contents->IsCrashed()) return ARX_PAGE_RECORDING_UNKNOWN_PAGE;
  if (!options || !frame || !ended || !arx::ValidOptions(*options))
    return ARX_PAGE_RECORDING_INVALID;
  if (arx::FindRecording(request) || arx::RecordsPage(contents) ||
      arx::Recordings().size() >= arx::kMaximumRecordings)
    return ARX_PAGE_RECORDING_BUSY;
  if (options->timing == ARX_PAGE_RECORDING_DETERMINISTIC && arx::DevToolsIsOpen(contents))
    return ARX_PAGE_RECORDING_DEVTOOLS;
  auto recording = std::make_unique<arx::PageRecording>(contents, page, request, *options, frame,
                                                        ended, context);
  arx::PageRecording* started = recording.get();
  arx::Recordings()[request] = std::move(recording);
  const ArxPageRecordingStartStatus status = started->Start();
  if (status != ARX_PAGE_RECORDING_OK) {
    started->Silence();
    arx::Recordings().erase(request);
  }
  return status;
}

extern "C" __attribute__((visibility("default")))
bool ArxEngineRequestPageRecordingFrame(uint64_t request) {
  CHECK([NSThread isMainThread]);
  arx::PageRecording* recording = arx::FindRecording(request);
  return recording && recording->RequestFrame();
}

extern "C" __attribute__((visibility("default")))
void ArxEngineStopPageRecording(uint64_t request) {
  CHECK([NSThread isMainThread]);
  if (arx::PageRecording* recording = arx::FindRecording(request))
    recording->End(ARX_PAGE_RECORDING_ENDED_STOPPED);
}
