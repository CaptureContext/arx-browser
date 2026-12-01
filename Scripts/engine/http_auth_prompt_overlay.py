"""Show HTTP sign-in prompts in Arx's own sheet (ABI63, #8).

Every attended HTTP authentication prompt reaches `LoginHandler::ShowLoginPrompt`:
a page's own 401 or 407 once `LoginTabHelper` has committed the blank page
under it, and a subresource's challenge through `HttpAuthCoordinator`. Chrome
then builds its views dialog, which Arx pages showed in Chromium's style.

This overlay asks an embedder hook first. The hook is declared in the
dependency-free `chrome/browser/arx/http_auth_hooks.h`; its setter is defined
here, next to its call site. `http_auth_bridge.mm` takes prompts for Arx pages,
hands them to the app and answers through Chrome's own `SetAuth` and
`CancelAuth`; every other prompt keeps Chrome's dialog. `CloseContents` and the
destructor tell the bridge when a prompt it took is answered or goes away.

Extensions (`webRequest.onAuthRequired`), enterprise proxy handling and an
unattended run's cancellation (`http_auth_overlay`, `unattended_prompts_overlay`)
all run before a `LoginHandler` exists, so they're unchanged.

Anchored on upstream lines only. If an anchor changes, the build stops.
"""
from .overlay import replace_once

HEADER = "chrome/browser/ui/login/login_handler.h"
SOURCE = "chrome/browser/ui/login/login_handler.cc"

HOOKS = '#include "chrome/browser/arx/http_auth_hooks.h"  // nogncheck\n'

CLOSED = '''  // Arx (ABI63): the embedder's prompt for this handler closes with it.
  if (arx_prompt_shown_ && g_arx_http_auth_prompt_closed) {
    arx_prompt_shown_ = false;
    g_arx_http_auth_prompt_closed(this);
  }
'''


def patches():
    yield HEADER, '''  content::LoginDelegate::LoginAuthRequiredCallback auth_required_callback_;

  base::WeakPtrFactory<LoginHandler> weak_factory_{this};
''', '''  content::LoginDelegate::LoginAuthRequiredCallback auth_required_callback_;

  // Arx (ABI63): the embedder shows this handler's prompt instead of a view.
  bool arx_prompt_shown_ = false;

  base::WeakPtrFactory<LoginHandler> weak_factory_{this};
'''
    yield SOURCE, '#include "chrome/browser/ui/login/login_handler.h"\n', (
        '#include "chrome/browser/ui/login/login_handler.h"\n\n' + HOOKS)
    yield SOURCE, '''// ----------------------------------------------------------------------------
// LoginHandler

''', '''namespace {
arx::HttpAuthPrompt g_arx_http_auth_prompt = nullptr;
arx::HttpAuthPromptClosed g_arx_http_auth_prompt_closed = nullptr;
}  // namespace

void arx::SetHttpAuthPrompt(HttpAuthPrompt show, HttpAuthPromptClosed closed) {
  g_arx_http_auth_prompt = show;
  g_arx_http_auth_prompt_closed = closed;
}

// ----------------------------------------------------------------------------
// LoginHandler

'''
    yield SOURCE, '''LoginHandler::~LoginHandler() {
''', '''LoginHandler::~LoginHandler() {
''' + CLOSED
    yield SOURCE, '''void LoginHandler::CloseContents() {
  CloseDialog();
}
''', '''void LoginHandler::CloseContents() {
''' + CLOSED + '''  CloseDialog();
}
'''
    yield SOURCE, '''void LoginHandler::ShowLoginPrompt(const GURL& request_url) {
  CHECK_CURRENTLY_ON(BrowserThread::UI, base::NotFatalUntil::M162);
''', '''void LoginHandler::ShowLoginPrompt(const GURL& request_url) {
  CHECK_CURRENTLY_ON(BrowserThread::UI, base::NotFatalUntil::M162);

  // Arx (ABI63): an Arx page's sign-in shows in the embedder's own sheet,
  // which answers through SetAuth or CancelAuth.
  if (g_arx_http_auth_prompt && g_arx_http_auth_prompt(this, request_url)) {
    arx_prompt_shown_ = true;
    return;
  }
'''


def apply(source):
    for relative, before, after in patches():
        replace_once(source / relative, before, after)
