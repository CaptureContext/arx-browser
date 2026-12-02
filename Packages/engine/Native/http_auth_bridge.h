#ifndef ARX_HTTP_AUTH_BRIDGE_H_
#define ARX_HTTP_AUTH_BRIDGE_H_

#include <cstddef>
#include <cstdint>

// ABI63 HTTP sign-in prompts (#8), exported outside the ABI table so engines
// built before them still load. Main thread, while the engine runs.
//
// A server's Basic or Digest challenge and a proxy's reach the app instead of
// Chrome's views dialog, one prompt at a time per page, named by a token. A
// page's further challenges wait behind the first and come up in turn. The
// app reads the prompt, draws its own sheet and answers it with credentials
// or a cancel. Without a handler Chrome's own dialog shows, as before; an
// unattended run still cancels every challenge before either.

// The page's current prompt changed: `token` is the prompt now up, or 0 when
// none is left (answered, the page navigated or closed, or another prompt for
// the same sign-in was answered). Posted.
typedef void (*ArxHttpAuthPromptHandler)(void* context, uint64_t page, uint64_t token);

extern "C" {
__attribute__((visibility("default")))
void ArxEngineSetHttpAuthPromptHandler(ArxHttpAuthPromptHandler handler, void* context);

// The page's current prompt as NUL-terminated JSON: {"token" (a string),
// "origin" (the server's or proxy's scheme://host[:port]), "host" (that host,
// as a person reads it), "realm" (the server's own text, unverified), "scheme"
// ("basic", "digest", or another, lowercased), "proxy", "secure" (false when
// the credentials would cross an unencrypted connection)}. Writes it when
// `capacity` is larger and returns its length either way; 0 when the page has
// no prompt.
__attribute__((visibility("default")))
size_t ArxEngineCopyHttpAuthPrompt(uint64_t page, char* buffer, size_t capacity);

// Answers the page's prompt `token`: signs in with `username` and `password`
// (UTF-8, either may be empty), or cancels when `username` is NULL, which
// shows the server's own 401 or 407 page. Other prompts for the same sign-in
// follow the answer, as in Chrome. False for a stale token.
__attribute__((visibility("default")))
bool ArxEngineAnswerHttpAuthPrompt(uint64_t page, uint64_t token, const char* username,
                                   const char* password);
}

#endif  // ARX_HTTP_AUTH_BRIDGE_H_
