#ifndef ARX_HTTP_AUTH_HOOKS_H_
#define ARX_HTTP_AUTH_HOOKS_H_

// ABI63. Dependency-free so Chrome's login_handler.cc can include it; the
// setter is defined next to its call site by http_auth_prompt_overlay.py.
class GURL;
class LoginHandler;

namespace arx {
// Called on the UI thread by LoginHandler::ShowLoginPrompt, before Chrome
// builds its views dialog, for every HTTP sign-in prompt a person would see:
// a server's Basic or Digest challenge (a page's own 401 after it committed,
// or a subresource's) and a proxy's (407). Extensions, enterprise proxy
// handling and an unattended run's cancellation have already had their turn.
// Returning true shows the embedder's prompt instead: it answers later with
// `handler->SetAuth` or `handler->CancelAuth`, and `closed` runs once the
// handler is answered or goes away, before `handler` is freed. False leaves
// the prompt to Chrome.
using HttpAuthPrompt = bool (*)(LoginHandler* handler, const GURL& request_url);
using HttpAuthPromptClosed = void (*)(LoginHandler* handler);
void SetHttpAuthPrompt(HttpAuthPrompt show, HttpAuthPromptClosed closed);
}  // namespace arx

#endif  // ARX_HTTP_AUTH_HOOKS_H_
