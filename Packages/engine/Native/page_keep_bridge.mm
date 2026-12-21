#include "chrome/browser/arx/page_keep_bridge.h"

#import <Foundation/Foundation.h>

#include <memory>

#include "base/check.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "components/performance_manager/public/freezing/freezing.h"
#include "content/public/browser/arx_hidden_frame.h"
#include "content/public/browser/page.h"
#include "content/public/browser/render_view_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"

namespace arx {
namespace {

// What one page keeps while it's hidden. Lives as long as the contents, and
// holds nothing for a page the app keeps nothing for.
class PageKeeper final : public content::WebContentsObserver,
                         public content::WebContentsUserData<PageKeeper> {
 public:
  ~PageKeeper() override = default;

  void Set(bool running, bool drawn) {
    if (running != (lease_ != nullptr)) {
      lease_.reset();
      if (running) TakeLease();
    }
    if (drawn_ != drawn) {
      drawn_ = drawn;
      content::ArxSetKeepsHiddenFrame(web_contents(), drawn);
    }
  }

  // content::WebContentsObserver
  void PrimaryPageChanged(content::Page& page) override {
    // The lease is on the page node, which a prerendered page brings its own of.
    // The new one is taken first, so the page is never without.
    if (lease_) TakeLease();
  }

  void RenderViewHostChanged(content::RenderViewHost* old_host,
                             content::RenderViewHost* new_host) override {
    // A navigation to another site brings a new view, which keeps nothing yet.
    if (drawn_) content::ArxSetKeepsHiddenFrame(web_contents(), true);
  }

 private:
  friend class content::WebContentsUserData<PageKeeper>;
  WEB_CONTENTS_USER_DATA_KEY_DECL();

  explicit PageKeeper(content::WebContents* contents)
      : content::WebContentsObserver(contents),
        content::WebContentsUserData<PageKeeper>(*contents) {}

  // Reuses media_bridge.mm's resource-only exemption, which counts its holders.
  void TakeLease() {
    lease_ = std::make_unique<performance_manager::freezing::ScopedMediaRunnableLease>(
        web_contents());
  }

  std::unique_ptr<performance_manager::freezing::ScopedMediaRunnableLease> lease_;
  bool drawn_ = false;
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(PageKeeper);

}  // namespace
}  // namespace arx

extern "C" __attribute__((visibility("default")))
bool ArxEngineSetPageKept(uint64_t page, bool running, bool drawn) {
  CHECK([NSThread isMainThread]);
  content::WebContents* contents = arx::PageContents(page);
  if (!contents || contents->IsBeingDestroyed()) return false;
  if (!running && !drawn && !arx::PageKeeper::FromWebContents(contents)) return true;
  arx::PageKeeper::CreateForWebContents(contents);
  arx::PageKeeper::FromWebContents(contents)->Set(running, drawn);
  return true;
}

extern "C" __attribute__((visibility("default")))
bool ArxEnginePageHoldsFrame(uint64_t page) {
  CHECK([NSThread isMainThread]);
  return content::ArxHoldsHiddenFrame(arx::PageContents(page));
}

extern "C" __attribute__((visibility("default")))
bool ArxEnginePageHasPainted(uint64_t page) {
  CHECK([NSThread isMainThread]);
  content::WebContents* contents = arx::PageContents(page);
  return contents && !contents->IsBeingDestroyed() && !contents->WasDiscarded() &&
      contents->CompletedFirstVisuallyNonEmptyPaint();
}
