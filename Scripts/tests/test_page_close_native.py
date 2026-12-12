"""Execute the production page close (DEV-1544) with deterministic peers.

A closed page's document still runs its pagehide, visibilitychange and unload
handlers: the contents outlive the page until Chromium's close path reports back.
"""
import unittest

from Scripts.engine.config import PACKAGE
from Scripts.tests.test_erasure_policy import run_policy


class PageCloseNativeTests(unittest.TestCase):
    def test_a_closed_pages_contents_stay_until_its_unload_handlers_have_run(self):
        engine = (PACKAGE / "Native/engine_bridge.mm").read_text()
        # The page's destructor hands its contents over with these two lines.
        handover = ("    if (unload_handlers_on_destruction_ && HasUnloadHandlersToRun(contents_.get()))\n"
                    "      CloseAfterUnloadHandlers(std::move(contents_));\n")
        self.assertEqual(engine.count(handover), 1)
        start = "constexpr base::TimeDelta kClosingContentsLimit"
        policy = start + engine.split(start, 1)[1].split("void DestroyPage(uint64_t id) {", 1)[0]
        policy += "void DestroyPage(uint64_t id) {" + engine.split("void DestroyPage(uint64_t id) {", 1)[1].split("\n}\n", 1)[0] + "\n}\n"
        # Quitting ends them with the pages.
        self.assertIn("    state.pages.clear();\n    state.closing_contents.clear();\n", engine)
        source = r'''
#include <cassert>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <vector>
#define FROM_HERE 0
namespace base {
struct TimeDelta { int milliseconds; };
constexpr TimeDelta Seconds(int seconds) { return {seconds * 1000}; }
template <typename T> class NoDestructor {
 public:
  T* get() { return &value_; }
 private:
  T value_;
};
struct Task { std::function<void()> run; int delay; };
std::vector<Task> tasks;
template <typename F, typename... A> std::function<void()> BindOnce(F function, A... arguments) {
  return [=] { function(arguments...); };
}
struct SingleThreadTaskRunner {
  static SingleThreadTaskRunner* GetCurrentDefault() { static SingleThreadTaskRunner runner; return &runner; }
  void PostTask(int, std::function<void()> task) { tasks.push_back({std::move(task), 0}); }
  void PostDelayedTask(int, std::function<void()> task, TimeDelta delay) {
    tasks.push_back({std::move(task), delay.milliseconds});
  }
};
}  // namespace base
// Runs what is due `elapsed` ms after it was posted; later tasks stay queued.
void Run(int elapsed) {
  std::vector<base::Task> due, later;
  for (auto& task : base::tasks) (task.delay <= elapsed ? due : later).push_back(std::move(task));
  base::tasks = std::move(later);
  for (auto& task : due) task.run();
}
namespace blink::mojom {
enum class SuddenTerminationDisablerType { kBeforeUnloadHandler, kPageHideHandler, kUnloadHandler, kVisibilityChangeHandler };
}  // namespace blink::mojom
namespace content {
struct RenderFrameHost {
  bool live = true, visibility_handler = false;
  std::vector<RenderFrameHost> subframes;
  bool IsRenderFrameLive() { return live; }
  bool GetSuddenTerminationDisablerState(blink::mojom::SuddenTerminationDisablerType type) {
    return type == blink::mojom::SuddenTerminationDisablerType::kVisibilityChangeHandler && visibility_handler;
  }
  template <typename F> void ForEachRenderFrameHost(F on_frame) {
    on_frame(this);
    for (auto& frame : subframes) on_frame(&frame);
  }
};
struct BrowserContext {
  bool off_the_record = false;
  bool IsOffTheRecord() { return off_the_record; }
};
class WebContents;
class WebContentsDelegate {
 public:
  virtual ~WebContentsDelegate() = default;
  virtual void CloseContents(WebContents*) {}
};
int destroyed = 0, destroyed_with_delegate = 0;
class WebContents {
 public:
  WebContents(BrowserContext* context, bool handlers) : context(context), handlers(handlers) {}
  ~WebContents() { ++destroyed; if (delegate) ++destroyed_with_delegate; }
  BrowserContext* GetBrowserContext() { return context; }
  RenderFrameHost* GetPrimaryMainFrame() { return &main_frame; }
  // Chromium's count: a hidden page's visibilitychange handler isn't in it.
  bool NeedToFireBeforeUnloadOrUnloadEvents() { return handlers; }
  void SetAudioMuted(bool mute) { muted = mute; }
  void SetDelegate(WebContentsDelegate* next) { delegate = next; }
  // Chromium reports CloseContents inside ClosePage when nothing is left to run.
  void ClosePage() { ++close_page_calls; if (answers_inside_close_page) Answer(); }
  void Answer() { if (delegate) delegate->CloseContents(this); }
  BrowserContext* context;
  RenderFrameHost main_frame;
  bool handlers, answers_inside_close_page = false, muted = false;
  int close_page_calls = 0;
  WebContentsDelegate* delegate = nullptr;
};
}  // namespace content
bool HasUnloadHandlersToRun(content::WebContents* contents);
void CloseAfterUnloadHandlers(std::unique_ptr<content::WebContents> contents);
struct Page {
  explicit Page(std::unique_ptr<content::WebContents> contents) : contents_(std::move(contents)) {}
  std::unique_ptr<content::WebContents> contents_;
  bool unload_handlers_on_destruction_ = false;
  void RunUnloadHandlersOnDestruction() { unload_handlers_on_destruction_ = true; }
  ~Page() {
''' + handover + r'''
  }
};
struct Adoption {
  bool defer = false;
  bool DeferDestroy(uint64_t) { return defer; }
};
struct Runtime {
  bool running = true;
  std::map<uint64_t, std::unique_ptr<Page>> pages;
  std::map<uint64_t, std::unique_ptr<content::WebContents>> closing_contents;
  uint64_t next_closing_contents = 1;
  Adoption adoption_scope;
};
Runtime& State() { static Runtime value; return value; }
void CheckThread() {}
Page* Find(uint64_t id) {
  auto& state = State();
  if (!state.running) return nullptr;
  auto found = state.pages.find(id);
  return found == state.pages.end() ? nullptr : found->second.get();
}
''' + policy + r'''
content::WebContents* Open(uint64_t id, content::BrowserContext* context, bool handlers) {
  auto contents = std::make_unique<content::WebContents>(context, handlers);
  auto* raw = contents.get();
  State().pages[id] = std::make_unique<Page>(std::move(contents));
  return raw;
}

int main() {
  auto& state = State();
  content::BrowserContext ordinary, other, private_context{true};
  using content::destroyed;

  // Nothing to run: the contents go with the page, as before.
  Open(1, &ordinary, false);
  DestroyPage(1);
  assert(destroyed == 1 && state.pages.empty() && state.closing_contents.empty() && base::tasks.empty());

  // Handlers to run: the page is gone at once, its contents stay, muted, with
  // Chromium's close under way and the limit posted.
  auto* closing = Open(2, &ordinary, true);
  DestroyPage(2);
  assert(destroyed == 1 && state.pages.empty() && state.closing_contents.size() == 1);
  assert(closing->close_page_calls == 1 && closing->muted && closing->delegate);
  assert(base::tasks.size() == 1 && base::tasks[0].delay == 1000);
  // The renderer answers: the contents go from a posted task, never inside the report.
  closing->Answer();
  assert(destroyed == 1 && state.closing_contents.size() == 1);
  Run(0);
  assert(destroyed == 2 && state.closing_contents.empty());
  // The limit, due later, finds nothing.
  Run(1000);
  assert(destroyed == 2 && base::tasks.empty());

  // Chromium answers inside ClosePage: the same posted end.
  closing = Open(3, &ordinary, true);
  closing->answers_inside_close_page = true;
  DestroyPage(3);
  assert(destroyed == 2 && state.closing_contents.size() == 1);
  Run(0);
  assert(destroyed == 3 && state.closing_contents.empty());
  Run(1000);

  // A renderer that never answers: the limit ends it, and a late answer is nobody's.
  Open(4, &ordinary, true);
  DestroyPage(4);
  Run(999);
  assert(destroyed == 3 && state.closing_contents.size() == 1);
  Run(1000);
  assert(destroyed == 4 && state.closing_contents.empty() && base::tasks.empty());

  // A private page goes at once: its browsing context is released right after it.
  Open(5, &private_context, true);
  DestroyPage(5);
  assert(destroyed == 5 && state.closing_contents.empty() && base::tasks.empty());

  // A destroy the adoption scope defers changes nothing here.
  Open(6, &ordinary, true);
  state.adoption_scope.defer = true;
  DestroyPage(6);
  assert(destroyed == 5 && state.pages.size() == 1 && state.closing_contents.empty());
  state.adoption_scope.defer = false;
  // A page the engine drops itself, not closed by the app, runs nothing.
  state.pages.erase(6);
  assert(destroyed == 6 && state.closing_contents.empty() && base::tasks.empty());

  // A stopped runtime keeps nothing.
  Open(7, &ordinary, true);
  state.running = false;
  DestroyPage(7);
  assert(destroyed == 7 && state.closing_contents.empty() && base::tasks.empty());
  state.running = true;

  // Releasing or erasing a profile ends its closing contents, and only its own.
  Open(8, &ordinary, true);
  auto* survivor = Open(9, &other, true);
  DestroyPage(8);
  DestroyPage(9);
  assert(destroyed == 7 && state.closing_contents.size() == 2);
  EndClosingContentsOf(&ordinary);
  assert(destroyed == 8 && state.closing_contents.size() == 1);
  assert(state.closing_contents.begin()->second.get() == survivor);
  EndClosingContentsOf(&other);
  assert(destroyed == 9 && state.closing_contents.empty());
  Run(1000);
  assert(destroyed == 9);

  // A page that only listens for visibilitychange, in any live frame, was hidden when the app
  // took it out of its window: Chromium counts nothing, and its handler still gets to finish.
  closing = Open(10, &ordinary, false);
  closing->main_frame.subframes.push_back({true, true, {}});
  DestroyPage(10);
  assert(destroyed == 9 && state.closing_contents.size() == 1 && closing->close_page_calls == 1);
  closing->Answer();
  Run(0);
  assert(destroyed == 10 && state.closing_contents.empty());
  Run(1000);
  // A frame without a renderer runs nothing.
  closing = Open(11, &ordinary, false);
  closing->main_frame.live = false;
  closing->main_frame.visibility_handler = true;
  DestroyPage(11);
  assert(destroyed == 11 && state.closing_contents.empty() && base::tasks.empty());

  // The delegate is off before any contents go.
  assert(content::destroyed_with_delegate == 0);
  return 0;
}
'''
        run_policy(source)


if __name__ == "__main__":
    unittest.main()
