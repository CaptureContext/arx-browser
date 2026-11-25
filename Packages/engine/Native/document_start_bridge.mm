#include "chrome/browser/arx/document_start_bridge.h"

#include <cstring>
#include <string>
#include <utility>

#import <Foundation/Foundation.h>

#include "base/check.h"
#include "base/functional/callback_helpers.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "chrome/common/chrome_isolated_world_ids.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "content/public/browser/web_contents_user_data.h"
#include "url/gurl.h"

namespace arx {

namespace {
constexpr size_t kMaximumSourceBytes = 1024 * 1024;
}  // namespace

// A page's document-start script, kept with its contents, run in each frame's
// translation world as its document commits.
class DocumentStartScript final
    : public content::WebContentsObserver,
      public content::WebContentsUserData<DocumentStartScript> {
 public:
  ~DocumentStartScript() override = default;

  void SetSource(std::u16string source) { source_ = std::move(source); }

  void DidFinishNavigation(content::NavigationHandle* navigation) override {
    if (source_.empty() || !navigation->HasCommitted() ||
        navigation->IsSameDocument() || navigation->IsErrorPage())
      return;
    content::RenderFrameHost* frame = navigation->GetRenderFrameHost();
    if (!frame || !frame->IsRenderFrameLive()) return;
    const GURL& url = frame->GetLastCommittedURL();
    if (!url.SchemeIsHTTPOrHTTPS() && !url.IsAboutBlank() && !url.IsAboutSrcdoc()) return;
    frame->ExecuteJavaScriptInIsolatedWorld(source_, base::NullCallback(),
                                            ISOLATED_WORLD_ID_ARX_TRANSLATION);
  }

 private:
  explicit DocumentStartScript(content::WebContents* contents)
      : content::WebContentsObserver(contents),
        content::WebContentsUserData<DocumentStartScript>(*contents) {}

  friend class content::WebContentsUserData<DocumentStartScript>;
  WEB_CONTENTS_USER_DATA_KEY_DECL();

  std::u16string source_;
};

WEB_CONTENTS_USER_DATA_KEY_IMPL(DocumentStartScript);

}  // namespace arx

extern "C" __attribute__((visibility("default")))
bool ArxEngineSetPageDocumentStartScript(uint64_t page, const char* source) {
  CHECK([NSThread isMainThread]);
  content::WebContents* contents = arx::PageContents(page);
  if (!contents || contents->IsBeingDestroyed()) return false;
  const size_t length = source ? std::strlen(source) : 0;
  if (length > arx::kMaximumSourceBytes) return false;
  if (length == 0) {
    if (auto* script = arx::DocumentStartScript::FromWebContents(contents))
      script->SetSource(std::u16string());
    return true;
  }
  arx::DocumentStartScript::CreateForWebContents(contents);
  arx::DocumentStartScript::FromWebContents(contents)->SetSource(
      base::UTF8ToUTF16(std::string_view(source, length)));
  return true;
}
