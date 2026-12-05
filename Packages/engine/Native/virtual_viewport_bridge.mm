#include "chrome/browser/arx/virtual_viewport_bridge.h"

#import <AppKit/AppKit.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <iterator>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <tuple>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/ref_counted.h"
#include "base/memory/scoped_refptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/timer/timer.h"
#include "base/values.h"
#include "chrome/browser/arx/capture_bridge.h"
#include "chrome/browser/arx/devtools_bridge.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "components/paint_preview/arx/capture_slot.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "ui/gfx/geometry/size.h"
#include "url/gurl.h"

namespace arx {
namespace {

// PageViewport's ranges in BrowserCore; the app checks them first.
constexpr uint32_t kMinimumSide = 100;
constexpr uint32_t kMaximumSide = 3840;
constexpr double kMinimumScale = 0.5;
constexpr double kMaximumScale = 4;
// The largest texture side Apple GPUs take.
constexpr uint32_t kMaximumDimension = 16384;
constexpr size_t kMaximumPerProfile = 8;
constexpr uint64_t kMaximumPixels = 67108864;
constexpr uint64_t kMaximumEncodedBytes = 67108864;
constexpr uint32_t kMaximumTimeoutMs = 30000;
// A region starts within the first 10,000,000 CSS pixels, CDP's own bound for sizes.
constexpr double kMaximumOffset = 10000000;
// How often a viewport looks for a window, DevTools or a closed session that ends it.
constexpr base::TimeDelta kWatchInterval = base::Milliseconds(250);

bool ValidViewport(const ArxVirtualViewport& viewport) {
  auto physical = [&viewport](uint32_t side) {
    return std::ceil(static_cast<double>(side) * viewport.device_scale);
  };
  return viewport.width >= kMinimumSide && viewport.width <= kMaximumSide &&
         viewport.height >= kMinimumSide && viewport.height <= kMaximumSide &&
         std::isfinite(viewport.device_scale) && viewport.device_scale >= kMinimumScale &&
         viewport.device_scale <= kMaximumScale && physical(viewport.width) <= kMaximumDimension &&
         physical(viewport.height) <= kMaximumDimension;
}

bool ValidLimits(const ArxPageCaptureLimits& limits) {
  return limits.maximum_dimension > 0 && limits.maximum_dimension <= kMaximumDimension &&
         limits.maximum_pixels > 0 && limits.maximum_pixels <= kMaximumPixels &&
         limits.maximum_encoded_bytes > 0 && limits.maximum_encoded_bytes <= kMaximumEncodedBytes &&
         limits.timeout_ms > 0 && limits.timeout_ms <= kMaximumTimeoutMs;
}

bool ValidRegion(const ArxPageRegion& region) {
  if (region.visible_viewport) return true;
  return std::isfinite(region.x) && std::isfinite(region.y) && std::isfinite(region.width) &&
         std::isfinite(region.height) && region.x >= 0 && region.y >= 0 &&
         region.x <= kMaximumOffset && region.y <= kMaximumOffset && region.width > 0 &&
         region.height > 0 && region.width <= kMaximumDimension &&
         region.height <= kMaximumDimension;
}

void ReplyLater(ArxPageCaptureCallback done, void* context, uint64_t request,
                ArxCaptureStatus status) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
      base::BindOnce(done, context, request, status, nullptr));
}

NSView* ContainerView(content::WebContents* contents) {
  return contents ? contents->GetNativeView().GetNativeNSView() : nil;
}

// CRDP writes a reply's id first, {"id":N,...}, so a reply is routed without
// parsing a screenshot's megabytes here. Events carry "method" and no id.
std::optional<int> ReplyID(std::string_view message) {
  static constexpr std::string_view kPrefix = "{\"id\":";
  if (message.substr(0, kPrefix.size()) == kPrefix) {
    size_t end = kPrefix.size();
    while (end < message.size() && end < kPrefix.size() + 10 && message[end] >= '0' &&
           message[end] <= '9')
      ++end;
    int id = 0;
    if (end > kPrefix.size() &&
        base::StringToInt(message.substr(kPrefix.size(), end - kPrefix.size()), &id))
      return id;
    return std::nullopt;
  }
  // Anything else is small: an event, or a reply some future writer orders otherwise.
  if (message.size() > 65536) return std::nullopt;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
  return value ? value->FindInt("id") : std::nullopt;
}

// Arx's own DevTools protocol session on one page, shared by its viewport and
// the region captures that read it: device emulation belongs to a session, and
// Chromium's screenshot puts back that session's emulation after it, so a
// capture of a viewport page must go through the viewport's session. Replies
// are routed by id; a closed session answers every pending reply with "".
class ProtocolSession final : public base::RefCounted<ProtocolSession>,
                              public content::DevToolsAgentHostClient {
 public:
  using Reply = base::OnceCallback<void(std::string message)>;

  explicit ProtocolSession(content::WebContents* contents)
      : host_(content::DevToolsAgentHost::GetOrCreateFor(contents)) {}

  ProtocolSession(const ProtocolSession&) = delete;
  ProtocolSession& operator=(const ProtocolSession&) = delete;

  bool Attach() {
    attached_ = host_ && host_->AttachClient(this);
    return attached_;
  }

  bool attached() const { return attached_; }

  // `reply` may run re-entrantly, inside this call, for an immediate failure.
  void Send(const char* method, base::DictValue params, Reply reply = {}) {
    if (!attached_) {
      if (reply) std::move(reply).Run(std::string());
      return;
    }
    const int id = next_id_++;
    if (reply) replies_[id] = std::move(reply);
    base::DictValue message;
    message.Set("id", id);
    message.Set("method", method);
    message.Set("params", std::move(params));
    std::string json;
    base::JSONWriter::Write(message, &json);
    host_->DispatchProtocolMessage(this, base::as_byte_span(json));
  }

  // content::DevToolsAgentHostClient:
  void DispatchProtocolMessage(content::DevToolsAgentHost*,
                               base::span<const uint8_t> message) override {
    std::string text(reinterpret_cast<const char*>(message.data()), message.size());
    std::optional<int> id = ReplyID(text);
    if (!id) return;
    auto found = replies_.find(*id);
    if (found == replies_.end()) return;
    Reply reply = std::move(found->second);
    replies_.erase(found);
    // A reply may drop the last other reference: never detach inside Chromium's dispatch.
    scoped_refptr<ProtocolSession> self(this);
    std::move(reply).Run(std::move(text));
    base::SingleThreadTaskRunner::GetCurrentDefault()->ReleaseSoon(FROM_HERE, std::move(self));
  }

  void AgentHostClosed(content::DevToolsAgentHost*) override {
    attached_ = false;
    scoped_refptr<ProtocolSession> self(this);
    std::map<int, Reply> replies = std::move(replies_);
    replies_.clear();
    for (auto& [id, reply] : replies) std::move(reply).Run(std::string());
    base::SingleThreadTaskRunner::GetCurrentDefault()->ReleaseSoon(FROM_HERE, std::move(self));
  }

  bool MayAttachToURL(const GURL&, bool is_webui) override { return !is_webui; }

 private:
  friend class base::RefCounted<ProtocolSession>;

  ~ProtocolSession() override {
    if (host_ && attached_) host_->DetachClient(this);
  }

  scoped_refptr<content::DevToolsAgentHost> host_;
  bool attached_ = false;
  int next_id_ = 1;
  std::map<int, Reply> replies_;
};

// Whether a small reply is a protocol error.
bool IsError(const std::string& message) {
  if (message.empty()) return true;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
  return !value || value->Find("error") != nullptr;
}

uint64_t NextGeneration() {
  static uint64_t generation = 0;
  return ++generation;
}

class VirtualViewport;

std::map<content::WebContents*, std::unique_ptr<VirtualViewport>>& Viewports() {
  static base::NoDestructor<std::map<content::WebContents*, std::unique_ptr<VirtualViewport>>>
      viewports;
  return *viewports;
}

VirtualViewport* FindViewport(content::WebContents* contents) {
  auto found = Viewports().find(contents);
  return found == Viewports().end() ? nullptr : found->second.get();
}

void EndViewport(content::WebContents* contents);

// One page's viewport. Its view is sized in the WebContents view, which has no
// window; a capturer keeps it rendering, hidden or visible; and Arx's session
// emulates the device. It watches for what ends it: a window, DevTools, the
// session closing, the page going away.
class VirtualViewport final : public content::WebContentsObserver {
 public:
  VirtualViewport(content::WebContents* contents, scoped_refptr<ProtocolSession> session)
      : WebContentsObserver(contents), session_(std::move(session)) {
    watch_.Start(FROM_HERE, kWatchInterval,
                 base::BindRepeating(&VirtualViewport::Check, base::Unretained(this)));
  }

  ~VirtualViewport() override { Release(); }

  const ArxVirtualViewport& params() const { return params_; }
  uint64_t generation() const { return generation_; }
  const scoped_refptr<ProtocolSession>& session() const { return session_; }

  void Apply(const ArxVirtualViewport& params) {
    params_ = params;
    generation_ = NextGeneration();
    // The new capturer comes before the old one goes, so the page never drops
    // to hidden in between. A hidden one paints without counting as visible.
    capturer_ = web_contents()->IncrementCapturerCount(
        gfx::Size(static_cast<int>(params.width), static_cast<int>(params.height)),
        /*stay_hidden=*/!params.treat_as_visible, /*stay_awake=*/true, /*is_activity=*/false);
    Resize();
    Emulate();
  }

  // Ends emulation and lets the page go back to what it was. Idempotent.
  void Release() {
    if (released_) return;
    released_ = true;
    watch_.Stop();
    weak_factory_.InvalidateWeakPtrs();
    if (session_ && session_->attached()) {
      session_->Send("Emulation.clearDeviceMetricsOverride", base::DictValue());
      base::DictValue touch;
      touch.Set("enabled", false);
      session_->Send("Emulation.setTouchEmulationEnabled", std::move(touch));
      base::DictValue focus;
      focus.Set("enabled", false);
      session_->Send("Emulation.setFocusEmulationEnabled", std::move(focus));
    }
    // A page that joined a window takes the window's size; one that didn't
    // goes back to the size it had.
    NSView* container = ContainerView(web_contents());
    if (container && !container.window && had_size_) [container setFrameSize:original_size_];
    capturer_.RunAndReset();
    session_.reset();
  }

  // content::WebContentsObserver:
  void WebContentsDestroyed() override {
    // The capturer's closure holds a weak WebContents: drop it unrun.
    std::ignore = capturer_.Release();
    released_ = true;
    watch_.Stop();
    session_.reset();
    EndLater();
  }
  // A cross-site navigation or a renderer restarted after a crash brings a new
  // view, which takes the viewport's size.
  void RenderFrameHostChanged(content::RenderFrameHost*,
                              content::RenderFrameHost* new_host) override {
    if (new_host && new_host->IsInPrimaryMainFrame()) ResizeLater();
  }
  void RenderViewReady() override { ResizeLater(); }
  void OnVisibilityWillChange(content::Visibility) override { CheckLater(); }
  void PrimaryMainFrameWasResized(bool) override { CheckLater(); }

 private:
  void Resize() {
    if (released_) return;
    const gfx::Size size(static_cast<int>(params_.width), static_cast<int>(params_.height));
    NSView* container = ContainerView(web_contents());
    if (container && !container.window) {
      if (!had_size_) {
        original_size_ = container.frame.size;
        had_size_ = true;
      }
      [container setFrameSize:NSMakeSize(size.width(), size.height())];
    }
    if (auto* view = web_contents()->GetRenderWidgetHostView(); view && !container.window)
      view->SetSize(size);
  }

  void Emulate() {
    base::DictValue metrics;
    metrics.Set("width", static_cast<int>(params_.width));
    metrics.Set("height", static_cast<int>(params_.height));
    metrics.Set("deviceScaleFactor", params_.device_scale);
    metrics.Set("mobile", params_.mobile);
    metrics.Set("screenWidth", static_cast<int>(params_.width));
    metrics.Set("screenHeight", static_cast<int>(params_.height));
    session_->Send("Emulation.setDeviceMetricsOverride", std::move(metrics),
                   base::BindOnce(&VirtualViewport::Emulated, weak_factory_.GetWeakPtr(),
                                  generation_));
    base::DictValue touch;
    touch.Set("enabled", params_.mobile);
    if (params_.mobile) touch.Set("maxTouchPoints", 5);
    session_->Send("Emulation.setTouchEmulationEnabled", std::move(touch));
    // A visible page is told it has focus, as a foreground tab in a key window is.
    base::DictValue focus;
    focus.Set("enabled", params_.treat_as_visible);
    session_->Send("Emulation.setFocusEmulationEnabled", std::move(focus));
  }

  // A device Chromium refused leaves the page at its own size: the viewport ends.
  void Emulated(uint64_t generation, std::string reply) {
    if (generation == generation_ && IsError(reply)) EndLater();
  }

  void Check() {
    if (released_) return;
    NSView* container = ContainerView(web_contents());
    if (!container || container.window || !session_ || !session_->attached() ||
        DevToolsIsOpen(web_contents()))
      EndLater();
  }

  void CheckLater() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
        base::BindOnce(&VirtualViewport::Check, weak_factory_.GetWeakPtr()));
  }

  void ResizeLater() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
        base::BindOnce(&VirtualViewport::Resize, weak_factory_.GetWeakPtr()));
  }

  // Never end inside an observer stack: the map lets go of this on the next turn.
  void EndLater() {
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
        base::BindOnce(
            [](content::WebContents* contents, uint64_t generation) {
              VirtualViewport* viewport = FindViewport(contents);
              if (viewport && viewport->generation() == generation) EndViewport(contents);
            },
            web_contents_key_, generation_));
  }

  // The map's key, which outlives web_contents() going null.
  content::WebContents* const web_contents_key_ = web_contents();
  scoped_refptr<ProtocolSession> session_;
  ArxVirtualViewport params_ = {};
  uint64_t generation_ = 0;
  base::ScopedClosureRunner capturer_;
  NSSize original_size_ = NSZeroSize;
  bool had_size_ = false;
  bool released_ = false;
  base::RepeatingTimer watch_;
  base::WeakPtrFactory<VirtualViewport> weak_factory_{this};
};

void EndViewport(content::WebContents* contents) {
  auto node = Viewports().extract(contents);
  if (node.empty()) return;
  node.mapped()->Release();
  // Deleted on the next turn: a caller may be inside one of its own frames.
  base::SingleThreadTaskRunner::GetCurrentDefault()->DeleteSoon(FROM_HERE,
                                                                std::move(node.mapped()));
}

uint64_t ViewportGeneration(content::WebContents* contents) {
  VirtualViewport* viewport = FindViewport(contents);
  return viewport ? viewport->generation() : 0;
}

// The screenshot reply, decoded off the UI sequence: it carries the whole PNG as base64.
struct Screenshot {
  bool is_reply = false;
  ArxCaptureStatus status = ARX_CAPTURE_UNSUPPORTED;
  std::vector<uint8_t> png;
  uint32_t width = 0, height = 0;
};

// A PNG starts with its signature, then IHDR: width and height, big-endian, at 16 and 20.
bool PNGSize(const std::vector<uint8_t>& png, uint32_t* width, uint32_t* height) {
  static constexpr uint8_t kSignature[] = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'};
  if (png.size() < 24 || !std::equal(std::begin(kSignature), std::end(kSignature), png.begin()) ||
      std::memcmp(png.data() + 12, "IHDR", 4) != 0) return false;
  auto read = [&png](size_t at) {
    return (static_cast<uint32_t>(png[at]) << 24) | (static_cast<uint32_t>(png[at + 1]) << 16) |
           (static_cast<uint32_t>(png[at + 2]) << 8) | static_cast<uint32_t>(png[at + 3]);
  };
  *width = read(16);
  *height = read(20);
  return *width > 0 && *height > 0;
}

Screenshot Decode(std::string message, uint64_t maximum_bytes) {
  Screenshot result;
  if (message.empty()) return result;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
  if (!value) return result;
  result.is_reply = true;
  // An error reply ("Unable to capture screenshot") has no data.
  const std::string* data = value->FindStringByDottedPath("result.data");
  if (!data || data->empty()) return result;
  // Base64 is 4 characters for 3 bytes: refuse an oversized image before decoding it.
  if (data->size() / 4 * 3 > maximum_bytes + 3) {
    result.status = ARX_CAPTURE_LIMIT;
    return result;
  }
  std::optional<std::vector<uint8_t>> png = base::Base64Decode(*data);
  if (!png || png->empty()) {
    result.status = ARX_CAPTURE_ENCODING_FAILED;
    return result;
  }
  if (png->size() > maximum_bytes) {
    result.status = ARX_CAPTURE_LIMIT;
    return result;
  }
  if (!PNGSize(*png, &result.width, &result.height)) {
    result.status = ARX_CAPTURE_ENCODING_FAILED;
    return result;
  }
  result.status = ARX_CAPTURE_SUCCESS;
  result.png = std::move(*png);
  return result;
}

class RegionCapture;

std::unique_ptr<RegionCapture>& ActiveRegion() {
  static base::NoDestructor<std::unique_ptr<RegionCapture>> capture;
  return *capture;
}

// One region capture, holding the engine's one capture slot, modeled on
// WholePageCapture (page_capture_bridge.mm): logical completion and physical
// drainage are separate, and once its screenshot is out it keeps the slot and
// the session until that screenshot returns, because Chromium puts the page's
// size and emulation back just before it replies.
class RegionCapture final : public content::WebContentsObserver {
 public:
  RegionCapture(content::WebContents* contents, std::string document_id, uint64_t request,
                ArxPageRegion region, ArxPageCaptureLimits limits, ArxPageCaptureCallback done,
                void* context, scoped_refptr<ProtocolSession> session, uint64_t viewport,
                double viewport_scale, bool owns_session)
      : WebContentsObserver(contents), document_id_(std::move(document_id)), request_(request),
        region_(region), limits_(limits), done_(done), context_(context),
        document_(contents->GetPrimaryMainFrame()->GetWeakDocumentPtr()),
        view_(contents->GetRenderWidgetHostView()), viewport_(view_->GetVisibleViewportSize()),
        container_(contents->GetContainerBounds().size()),
        scale_(viewport ? viewport_scale : view_->GetDeviceScaleFactor()),
        zoom_level_(content::HostZoomMap::GetZoomLevel(contents)),
        zoom_(blink::ZoomLevelToZoomFactor(zoom_level_)), was_loading_(contents->IsLoading()),
        session_(std::move(session)), viewport_generation_(viewport),
        owns_session_(owns_session) {}

  ~RegionCapture() override { RestoreClipping(); }

  uint64_t request() const { return request_; }

  void Start() {
    timeout_.Start(FROM_HERE, base::Milliseconds(limits_.timeout_ms),
        base::BindOnce(&RegionCapture::Complete, weak_factory_.GetWeakPtr(),
                       ARX_CAPTURE_TIMEOUT));
    if (owns_session_ && !session_->Attach()) {
      Complete(ARX_CAPTURE_UNAVAILABLE);
      Drain();
      return;
    }
    if (!session_->attached()) {
      Complete(ARX_CAPTURE_STALE);
      Drain();
      return;
    }
    awaiting_metrics_ = true;
    session_->Send("Page.getLayoutMetrics", base::DictValue(),
                   base::BindOnce(&RegionCapture::Measured, weak_factory_.GetWeakPtr()));
  }

  // The caller hears once; Chromium's work may still be out. Only a screenshot
  // in flight keeps the slot.
  void Complete(ArxCaptureStatus status) {
    if (completed_) return;
    completed_ = true;
    timeout_.Stop();
    // Never call Swift inside an observer or a DevTools dispatch stack.
    ReplyLater(done_, context_, request_, status);
    if (!awaiting_screenshot_) Drain();
  }

  // content::WebContentsObserver. The capture itself resizes the page, so a
  // resize isn't a reason to stop; IsCurrent() compares the geometry after.
  void DidStartNavigation(content::NavigationHandle* navigation) override {
    if (navigation->IsInPrimaryMainFrame()) Complete(ARX_CAPTURE_STALE);
  }
  // The page's widget is gone: Chromium drops its screenshot without a reply.
  void PrimaryMainFrameRenderProcessGone(base::TerminationStatus) override { Lost(); }
  void RenderFrameHostChanged(content::RenderFrameHost*,
                              content::RenderFrameHost* new_host) override {
    if (new_host && new_host->IsInPrimaryMainFrame() &&
        web_contents()->GetRenderWidgetHostView() != view_)
      Lost();
  }
  void PrimaryPageWillBeDeactivated(content::Page&) override { Complete(ARX_CAPTURE_STALE); }
  void OnVisibilityWillChange(content::Visibility visibility) override {
    if (!viewport_generation_ && visibility != content::Visibility::VISIBLE)
      Complete(ARX_CAPTURE_STALE);
  }
  void WebContentsDestroyed() override { Lost(); }

 private:
  void Lost() {
    awaiting_screenshot_ = false;
    Complete(ARX_CAPTURE_STALE);
    Drain();
  }

  bool IsCurrent() const {
    auto* contents = web_contents();
    auto* document = document_.AsRenderFrameHostIfValid();
    if (!contents || !document || contents->GetPrimaryMainFrame() != document ||
        contents->GetRenderWidgetHostView() != view_ ||
        content::HostZoomMap::GetZoomLevel(contents) != zoom_level_)
      return false;
    if (viewport_generation_) return ViewportGeneration(contents) == viewport_generation_;
    return view_->IsShowing() && contents->GetVisibility() == content::Visibility::VISIBLE &&
           contents->GetContainerBounds().size() == container_ &&
           view_->GetVisibleViewportSize() == viewport_ &&
           view_->GetDeviceScaleFactor() == scale_;
  }

  // Page.getLayoutMetrics: the document's CSS size, scroll and visual viewport.
  // The clip is in DIP, so CSS pixels are scaled by the browser zoom first, as
  // for the whole page; the image comes back at the device scale (the
  // viewport's own on a page with one).
  void Measured(std::string message) {
    awaiting_metrics_ = false;
    if (completed_) { Drain(); return; }
    if (message.empty()) { Lost(); return; }
    if (!IsCurrent()) { Complete(ARX_CAPTURE_STALE); Drain(); return; }
    std::optional<base::DictValue> reply =
        base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
    const base::DictValue* result = reply ? reply->FindDict("result") : nullptr;
    const base::DictValue* content = result ? result->FindDict("cssContentSize") : nullptr;
    const base::DictValue* layout = result ? result->FindDict("cssLayoutViewport") : nullptr;
    const base::DictValue* visual = result ? result->FindDict("cssVisualViewport") : nullptr;
    const std::optional<double> width = content ? content->FindDouble("width") : std::nullopt;
    const std::optional<double> height = content ? content->FindDouble("height") : std::nullopt;
    if (!width || !height || !std::isfinite(*width) || !std::isfinite(*height) || *width <= 0 ||
        *height <= 0 || !std::isfinite(scale_) || scale_ <= 0 || !std::isfinite(zoom_) ||
        zoom_ <= 0) {
      Complete(ARX_CAPTURE_UNSUPPORTED);
      Drain();
      return;
    }
    document_width_ = std::ceil(*width) * zoom_;
    document_height_ = std::ceil(*height) * zoom_;
    if (layout) {
      scroll_x_ = layout->FindDouble("pageX").value_or(0) * zoom_;
      scroll_y_ = layout->FindDouble("pageY").value_or(0) * zoom_;
    }

    // CSS pixels, then the clip's own scale.
    double x = region_.x, y = region_.y, clip_width = region_.width, clip_height = region_.height;
    double clip_scale = 1;
    if (region_.visible_viewport) {
      if (!visual) {
        Complete(ARX_CAPTURE_UNSUPPORTED);
        Drain();
        return;
      }
      x = visual->FindDouble("pageX").value_or(0);
      y = visual->FindDouble("pageY").value_or(0);
      clip_width = visual->FindDouble("clientWidth").value_or(0);
      clip_height = visual->FindDouble("clientHeight").value_or(0);
      clip_scale = visual->FindDouble("scale").value_or(1);
    }
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(clip_width) ||
        !std::isfinite(clip_height) || !std::isfinite(clip_scale) || x < 0 || y < 0 ||
        clip_width <= 0 || clip_height <= 0 || clip_scale <= 0) {
      Complete(ARX_CAPTURE_UNSUPPORTED);
      Drain();
      return;
    }
    captured_width_ = clip_width * zoom_ * clip_scale;
    captured_height_ = clip_height * zoom_ * clip_scale;
    // Chromium's own rounding of a clip to the image's size.
    auto pixels = [this](double dip) {
      return std::max<int64_t>(1, std::llround(dip * scale_));
    };
    const int64_t image_width = pixels(captured_width_);
    const int64_t image_height = pixels(captured_height_);
    if (image_width > limits_.maximum_dimension || image_height > limits_.maximum_dimension ||
        static_cast<uint64_t>(image_width) * static_cast<uint64_t>(image_height) >
            limits_.maximum_pixels) {
      Complete(ARX_CAPTURE_LIMIT);
      Drain();
      return;
    }
    expected_ = gfx::Size(static_cast<int>(image_width), static_cast<int>(image_height));

    base::DictValue clip;
    clip.Set("x", x * zoom_);
    clip.Set("y", y * zoom_);
    clip.Set("width", clip_width * zoom_);
    clip.Set("height", clip_height * zoom_);
    clip.Set("scale", clip_scale);
    base::DictValue params;
    params.Set("format", "png");
    params.Set("clip", std::move(clip));
    params.Set("fromSurface", true);
    params.Set("captureBeyondViewport", true);
    if (!viewport_generation_) ClipPage();
    awaiting_screenshot_ = true;
    session_->Send("Page.captureScreenshot", std::move(params),
                   base::BindOnce(&RegionCapture::Screenshotted, weak_factory_.GetWeakPtr()));
  }

  void Screenshotted(std::string message) {
    if (message.empty()) { Lost(); return; }
    base::ThreadPool::PostTaskAndReplyWithResult(FROM_HERE, {base::TaskPriority::USER_VISIBLE},
        base::BindOnce(&Decode, std::move(message), limits_.maximum_encoded_bytes),
        base::BindOnce(&RegionCapture::Captured, weak_factory_.GetWeakPtr()));
  }

  void Captured(Screenshot screenshot) {
    // Chromium has put the page back to its own size: the work has returned.
    awaiting_screenshot_ = false;
    RestoreClipping();
    FitResizedPage();
    if (completed_) { Drain(); return; }
    if (!screenshot.is_reply) { Complete(ARX_CAPTURE_UNSUPPORTED); Drain(); return; }
    if (!IsCurrent()) { Complete(ARX_CAPTURE_STALE); Drain(); return; }
    if (screenshot.status != ARX_CAPTURE_SUCCESS) { Complete(screenshot.status); Drain(); return; }
    // A frame of another size isn't the region as measured: the app falls back.
    if (screenshot.width != static_cast<uint32_t>(expected_.width()) ||
        screenshot.height != static_cast<uint32_t>(expected_.height())) {
      Complete(ARX_CAPTURE_UNSUPPORTED);
      Drain();
      return;
    }
    completed_ = true;
    timeout_.Stop();
    const ArxPageCaptureSnapshot snapshot = {
        document_id_.c_str(), screenshot.png.data(), screenshot.png.size(),
        screenshot.width, screenshot.height,
        document_width_, document_height_, captured_width_, captured_height_,
        scroll_x_, scroll_y_,
        static_cast<double>(viewport_.width()), static_cast<double>(viewport_.height()),
        scale_, zoom_level_,
        /*cut=*/false, was_loading_};
    // A posted reply on the UI sequence, outside any observer stack. Swift copies
    // the borrowed PNG before it returns.
    done_(context_, request_, ARX_CAPTURE_SUCCESS, &snapshot);
    Drain();
  }

  // A shown page's view grows past the window's page area while the clip is
  // laid out; the WebContents view clips it there until the size is restored.
  void ClipPage() {
    if (@available(macOS 14.0, *)) {
      NSView* page = ContainerView(web_contents());
      if (!page || clipped_) return;
      clipped_ = page;
      was_clipping_ = page.clipsToBounds;
      page.clipsToBounds = YES;
    }
  }

  void FitResizedPage() {
    if (viewport_generation_) return;
    auto* contents = web_contents();
    if (!contents || contents->GetRenderWidgetHostView() != view_) return;
    const gfx::Size container = contents->GetContainerBounds().size();
    if (container != container_ && !container.IsEmpty()) view_->SetSize(container);
  }

  void RestoreClipping() {
    if (@available(macOS 14.0, *)) {
      if (!clipped_) return;
      clipped_.clipsToBounds = was_clipping_;
      clipped_ = nil;
    }
  }

  void Drain() {
    // Deleting on the next UI turn keeps this object alive through the current stack.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE,
        base::BindOnce([](uint64_t request) {
          if (ActiveRegion() && ActiveRegion()->request() == request) ActiveRegion().reset();
        }, request_));
  }

  const capture::Lease physical_slot_;
  const std::string document_id_;
  const uint64_t request_;
  const ArxPageRegion region_;
  const ArxPageCaptureLimits limits_;
  const ArxPageCaptureCallback done_;
  void* const context_;
  const content::WeakDocumentPtr document_;
  content::RenderWidgetHostView* const view_;
  const gfx::Size viewport_;
  const gfx::Size container_;
  const double scale_;
  const double zoom_level_;
  const double zoom_;
  const bool was_loading_;
  // Held until the screenshot returns, even past the viewport's end: Chromium
  // restores the session's emulation just before it replies.
  scoped_refptr<ProtocolSession> session_;
  // The viewport this capture reads through, or 0 for a shown page.
  const uint64_t viewport_generation_;
  const bool owns_session_;
  bool completed_ = false;
  bool awaiting_metrics_ = false;
  bool awaiting_screenshot_ = false;
  double document_width_ = 0, document_height_ = 0;
  double captured_width_ = 0, captured_height_ = 0;
  double scroll_x_ = 0, scroll_y_ = 0;
  gfx::Size expected_;
  NSView* __strong clipped_ = nil;
  bool was_clipping_ = false;
  base::OneShotTimer timeout_;
  base::WeakPtrFactory<RegionCapture> weak_factory_{this};
};

}  // namespace

bool HasVirtualViewport(content::WebContents* contents) {
  return contents && FindViewport(contents);
}

bool CapturesPageRegion(content::WebContents* contents) {
  return contents && ActiveRegion() && ActiveRegion()->web_contents() == contents;
}

void StopVirtualViewports() {
  ActiveRegion().reset();
  std::map<content::WebContents*, std::unique_ptr<VirtualViewport>> viewports =
      std::move(Viewports());
  Viewports().clear();
  viewports.clear();
}

}  // namespace arx

extern "C" __attribute__((visibility("default")))
ArxVirtualViewportStatus ArxEngineSetVirtualViewport(uint64_t page,
                                                     const ArxVirtualViewport* viewport) {
  CHECK([NSThread isMainThread]);
  if (!arx::IsEmbedded()) return ARX_VIRTUAL_VIEWPORT_UNKNOWN_PAGE;
  content::WebContents* contents = arx::PageContents(page);
  if (!contents) return ARX_VIRTUAL_VIEWPORT_UNKNOWN_PAGE;
  if (!viewport) {
    arx::EndViewport(contents);
    return ARX_VIRTUAL_VIEWPORT_OK;
  }
  if (!arx::ValidViewport(*viewport)) return ARX_VIRTUAL_VIEWPORT_INVALID;
  NSView* container = arx::ContainerView(contents);
  if (!container || contents->IsCrashed()) return ARX_VIRTUAL_VIEWPORT_UNKNOWN_PAGE;
  if (container.window) return ARX_VIRTUAL_VIEWPORT_PAGE_SHOWN;
  if (arx::DevToolsIsOpen(contents)) return ARX_VIRTUAL_VIEWPORT_DEVTOOLS_OPEN;
  arx::VirtualViewport* existing = arx::FindViewport(contents);
  if (!existing) {
    size_t in_profile = 0;
    for (const auto& [other, _] : arx::Viewports())
      if (other->GetBrowserContext() == contents->GetBrowserContext()) ++in_profile;
    if (in_profile >= arx::kMaximumPerProfile) return ARX_VIRTUAL_VIEWPORT_LIMIT;
    auto session = base::MakeRefCounted<arx::ProtocolSession>(contents);
    if (!session->Attach()) return ARX_VIRTUAL_VIEWPORT_FAILED;
    auto created = std::make_unique<arx::VirtualViewport>(contents, std::move(session));
    existing = created.get();
    arx::Viewports()[contents] = std::move(created);
  }
  existing->Apply(*viewport);
  return ARX_VIRTUAL_VIEWPORT_OK;
}

extern "C" __attribute__((visibility("default")))
bool ArxEngineGetVirtualViewport(uint64_t page, ArxVirtualViewport* viewport) {
  CHECK([NSThread isMainThread]);
  if (!arx::IsEmbedded()) return false;
  arx::VirtualViewport* existing = arx::FindViewport(arx::PageContents(page));
  if (!existing) return false;
  if (viewport) *viewport = existing->params();
  return true;
}

extern "C" __attribute__((visibility("default")))
bool ArxEngineCapturePageRegion(uint64_t page, uint64_t request, const ArxPageRegion* region,
                                const ArxPageCaptureLimits* limits, ArxPageCaptureCallback done,
                                void* context) {
  CHECK([NSThread isMainThread]);
  if (!region || !limits || !done || !arx::IsEmbedded() || !arx::ValidLimits(*limits) ||
      !arx::ValidRegion(*region))
    return false;
  content::WebContents* contents = arx::PageContents(page);
  const std::string document_id = arx::PageDocumentID(page);
  if (!contents || document_id.empty()) return false;
  if (arx::CaptureInFlight() || arx::ActiveRegion()) {
    arx::ReplyLater(done, context, request, ARX_CAPTURE_BUSY);
    return true;
  }
  // A page that joined a window before its viewport noticed is a shown page now.
  NSView* container = arx::ContainerView(contents);
  if (arx::FindViewport(contents) && container && container.window) arx::EndViewport(contents);
  arx::VirtualViewport* viewport = arx::FindViewport(contents);
  auto* view = contents->GetRenderWidgetHostView();
  const float scale = view ? view->GetDeviceScaleFactor() : 0;
  if (!view || !contents->GetPrimaryMainFrame() || contents->IsCrashed() ||
      view->GetVisibleViewportSize().IsEmpty() || !std::isfinite(scale) || scale <= 0) {
    arx::ReplyLater(done, context, request, ARX_CAPTURE_UNAVAILABLE);
    return true;
  }
  // The screenshot applies the session's device emulation and puts it back
  // after, which would turn off DevTools' device toolbar: the app falls back.
  if (arx::DevToolsIsOpen(contents)) {
    arx::ReplyLater(done, context, request, ARX_CAPTURE_UNSUPPORTED);
    return true;
  }
  scoped_refptr<arx::ProtocolSession> session;
  if (viewport) {
    if (!viewport->session() || !viewport->session()->attached()) {
      arx::ReplyLater(done, context, request, ARX_CAPTURE_UNAVAILABLE);
      return true;
    }
    session = viewport->session();
  } else {
    // Chromium's screenshot CHECKs that the page isn't hidden: only a shown page.
    if (!view->IsShowing() || contents->GetVisibility() != content::Visibility::VISIBLE) {
      arx::ReplyLater(done, context, request, ARX_CAPTURE_UNAVAILABLE);
      return true;
    }
    session = base::MakeRefCounted<arx::ProtocolSession>(contents);
  }
  const bool owns_session = !viewport;
  arx::ActiveRegion() = std::make_unique<arx::RegionCapture>(
      contents, document_id, request, *region, *limits, done, context, std::move(session),
      viewport ? viewport->generation() : 0, viewport ? viewport->params().device_scale : 0,
      owns_session);
  arx::ActiveRegion()->Start();
  return true;
}

extern "C" __attribute__((visibility("default")))
void ArxEngineCancelPageRegionCapture(uint64_t request) {
  CHECK([NSThread isMainThread]);
  if (arx::ActiveRegion() && arx::ActiveRegion()->request() == request)
    arx::ActiveRegion()->Complete(ARX_CAPTURE_CANCELLED);
}
