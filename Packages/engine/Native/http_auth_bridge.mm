#include "chrome/browser/arx/http_auth_bridge.h"

#import <Foundation/Foundation.h>

#include <algorithm>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <vector>

#include "base/check.h"
#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "chrome/browser/arx/http_auth_hooks.h"
#include "chrome/browser/ui/login/login_handler.h"
#include "components/url_formatter/elide_url.h"
#include "content/public/browser/web_contents.h"
#include "net/base/auth.h"
#include "services/network/public/cpp/is_potentially_trustworthy.h"
#include "url/gurl.h"
#include "url/origin.h"

namespace arx {
namespace {

// A page that keeps asking (a script fetching many protected resources) has its
// further challenges cancelled past this many waiting prompts.
constexpr size_t kMaximumWaitingPrompts = 16;

// Strings longer than this are cut: a realm is the server's own text.
constexpr size_t kMaximumRealmBytes = 256;

struct Handler {
  ArxHttpAuthPromptHandler function = nullptr;
  void* context = nullptr;
};

Handler& CurrentHandler() {
  // Trivially destructible, so a plain function-local static.
  static Handler handler;
  return handler;
}

void Notify(uint64_t page, uint64_t token) {
  const Handler handler = CurrentHandler();
  if (handler.function) handler.function(handler.context, page, token);
}

void PostNotify(uint64_t page, uint64_t token) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&Notify, page, token));
}

// One waiting prompt. `handler` is Chrome's; it tells Closed() before it's
// freed, which drops this record, so the pointer is never left dangling.
struct Prompt {
  uint64_t token;
  raw_ptr<LoginHandler> handler;
  GURL request_url;
};

struct State {
  // Each page's prompts in the order they came; the first is the one shown.
  std::map<uint64_t, std::vector<Prompt>> pages;
  // Prompts taken past kMaximumWaitingPrompts, about to be cancelled.
  std::set<LoginHandler*> cancelling;
  uint64_t next_token = 1;
};

State& Prompts() {
  static base::NoDestructor<State> state;
  return *state;
}

uint64_t FrontToken(uint64_t page) {
  auto& pages = Prompts().pages;
  auto found = pages.find(page);
  return found == pages.end() || found->second.empty() ? 0 : found->second.front().token;
}

void CancelWaiting(LoginHandler* handler) {
  // Still alive only while listed: Closed() unlists it before it's freed.
  if (Prompts().cancelling.erase(handler)) handler->CancelAuth(/*notify_others=*/false);
}

// Chrome's LoginHandler::ShowLoginPrompt, before its views dialog.
bool Show(LoginHandler* handler, const GURL& request_url) {
  if (!handler || !CurrentHandler().function) return false;
  content::WebContents* contents = handler->web_contents();
  const uint64_t page = contents ? PageIdentifier(contents) : 0;
  // DevTools, extension pages and anything else that isn't an Arx page keep Chrome's dialog.
  if (!page) return false;

  State& state = Prompts();
  auto& prompts = state.pages[page];
  if (prompts.size() >= kMaximumWaitingPrompts) {
    // Taken, then cancelled on a posted task: Chrome's caller isn't ready for
    // a synchronous answer. Closed() drops it from `cancelling` if it goes
    // first, so the task never touches a freed handler.
    state.cancelling.insert(handler);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
        FROM_HERE, base::BindOnce(&CancelWaiting, base::Unretained(handler)));
    return true;
  }
  const uint64_t token = Prompts().next_token++;
  prompts.push_back({token, handler, request_url});
  if (prompts.size() == 1) PostNotify(page, token);
  return true;
}

// The handler was answered or is going away.
void Closed(LoginHandler* handler) {
  if (Prompts().cancelling.erase(handler)) return;
  auto& pages = Prompts().pages;
  for (auto entry = pages.begin(); entry != pages.end(); ++entry) {
    auto& prompts = entry->second;
    auto found = std::find_if(prompts.begin(), prompts.end(),
                              [handler](const Prompt& prompt) { return prompt.handler == handler; });
    if (found == prompts.end()) continue;
    const uint64_t page = entry->first;
    const bool was_front = found == prompts.begin();
    prompts.erase(found);
    if (prompts.empty()) pages.erase(entry);
    if (was_front) PostNotify(page, FrontToken(page));
    return;
  }
}

Prompt* Current(uint64_t page, uint64_t token) {
  auto& pages = Prompts().pages;
  auto found = pages.find(page);
  if (found == pages.end() || found->second.empty() || found->second.front().token != token) {
    return nullptr;
  }
  return &found->second.front();
}

size_t Copy(const std::string& json, char* buffer, size_t capacity) {
  if (buffer && capacity > json.size()) {
    std::memcpy(buffer, json.data(), json.size());
    buffer[json.size()] = '\0';
  }
  return json.size();
}

std::string Truncated(const std::string& text, size_t bytes) {
  if (text.size() <= bytes) return text;
  std::string cut;
  base::TruncateUTF8ToByteSize(text, bytes, &cut);
  return cut;
}

}  // namespace
}  // namespace arx

extern "C" __attribute__((visibility("default")))
void ArxEngineSetHttpAuthPromptHandler(ArxHttpAuthPromptHandler handler, void* context) {
  CHECK([NSThread isMainThread]);
  arx::CurrentHandler() = {handler, context};
  arx::SetHttpAuthPrompt(&arx::Show, &arx::Closed);
  if (handler) return;
  // Without a handler nobody answers what the app was showing: cancel it, so
  // each page shows its server's 401 or 407 page instead of waiting.
  std::vector<LoginHandler*> waiting;
  for (const auto& [page, prompts] : arx::Prompts().pages) {
    for (const arx::Prompt& prompt : prompts) waiting.push_back(prompt.handler);
  }
  for (LoginHandler* handler : waiting) {
    // Cancelling one may close others for the same sign-in, which leaves the
    // list through Closed(); cancel only those still listed.
    bool listed = false;
    for (const auto& [page, prompts] : arx::Prompts().pages) {
      for (const arx::Prompt& prompt : prompts) listed |= prompt.handler == handler;
    }
    if (listed) handler->CancelAuth(/*notify_others=*/false);
  }
}

extern "C" __attribute__((visibility("default")))
size_t ArxEngineCopyHttpAuthPrompt(uint64_t page, char* buffer, size_t capacity) {
  CHECK([NSThread isMainThread]);
  const uint64_t token = arx::FrontToken(page);
  arx::Prompt* prompt = token ? arx::Current(page, token) : nullptr;
  if (!prompt) return 0;
  const net::AuthChallengeInfo& challenge = prompt->handler->auth_info();

  // Who asks: the proxy for a 407, else the server the request went to, which
  // Chrome has already checked is the challenger.
  const GURL authority = challenge.is_proxy ? challenge.challenger.GetURL()
                                            : prompt->request_url.DeprecatedGetOriginAsURL();
  const url::Origin origin = url::Origin::Create(authority);

  base::DictValue body;
  // A token as a string: JSON numbers lose 64-bit precision.
  body.Set("token", base::NumberToString(token));
  body.Set("origin", origin.Serialize());
  body.Set("host", base::UTF16ToUTF8(url_formatter::FormatOriginForSecurityDisplay(
                       origin, url_formatter::SchemeDisplay::OMIT_HTTP_AND_HTTPS)));
  body.Set("realm", arx::Truncated(challenge.realm, arx::kMaximumRealmBytes));
  body.Set("scheme", base::ToLowerASCII(challenge.scheme));
  body.Set("proxy", challenge.is_proxy);
  body.Set("secure", network::IsUrlPotentiallyTrustworthy(authority));
  std::string json;
  base::JSONWriter::Write(base::Value(std::move(body)), &json);
  return arx::Copy(json, buffer, capacity);
}

extern "C" __attribute__((visibility("default")))
bool ArxEngineAnswerHttpAuthPrompt(uint64_t page, uint64_t token, const char* username,
                                   const char* password) {
  CHECK([NSThread isMainThread]);
  arx::Prompt* prompt = arx::Current(page, token);
  if (!prompt) return false;
  LoginHandler* handler = prompt->handler;
  // Either answer closes the handler, which removes the prompt through
  // Closed() and brings up the page's next one. Nothing here is touched after.
  if (!username) {
    // As Chrome's Cancel: other prompts for this sign-in close too.
    handler->CancelAuth(/*notify_others=*/true);
    return true;
  }
  const std::u16string user = base::UTF8ToUTF16(username);
  const std::u16string secret = base::UTF8ToUTF16(password ? password : "");
  handler->SetAuth(user, secret);
  return true;
}
