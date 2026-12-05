#ifndef ARX_PROTOCOL_SESSION_H_
#define ARX_PROTOCOL_SESSION_H_

#include <map>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "base/containers/span.h"
#include "base/functional/callback.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/ref_counted.h"
#include "base/memory/scoped_refptr.h"
#include "base/strings/string_number_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/web_contents.h"
#include "url/gurl.h"

// Arx's own DevTools protocol sessions on a page (DEV-866, DEV-870): the
// virtual viewport's and its region captures', and a page recording's. Main
// thread only.

namespace arx::devtools {

// CRDP writes a reply's id first, {"id":N,...}, so a reply is routed without
// parsing a screenshot's megabytes here. Events carry "method" and no id.
inline std::optional<int> ReplyID(std::string_view message) {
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
  // Events start with "method"; they never carry an id.
  static constexpr std::string_view kEvent = "{\"method\":";
  if (message.substr(0, kEvent.size()) == kEvent) return std::nullopt;
  // Anything else is small: a reply some future writer orders otherwise.
  if (message.size() > 65536) return std::nullopt;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
  return value ? value->FindInt("id") : std::nullopt;
}

// Whether a small reply is a protocol error.
inline bool IsError(const std::string& message) {
  if (message.empty()) return true;
  std::optional<base::DictValue> value = base::JSONReader::ReadDict(message, base::JSON_PARSE_RFC);
  return !value || value->Find("error") != nullptr;
}

// One session. Replies are routed by id; a closed session answers every
// pending reply with "". Events go to the event handler, when there is one,
// parsed: their params can be large (a screencast frame), so a session that
// doesn't listen never parses them.
class ProtocolSession final : public base::RefCounted<ProtocolSession>,
                              public content::DevToolsAgentHostClient {
 public:
  using Reply = base::OnceCallback<void(std::string message)>;
  using Event = base::RepeatingCallback<void(const std::string& method, base::DictValue params)>;

  // The largest event parsed. A screencast frame is a JPEG of at most 3840 x
  // 3840 pixels, as base64.
  static constexpr size_t kMaximumEventBytes = 67108864;

  explicit ProtocolSession(content::WebContents* contents)
      : host_(content::DevToolsAgentHost::GetOrCreateFor(contents)) {}

  ProtocolSession(const ProtocolSession&) = delete;
  ProtocolSession& operator=(const ProtocolSession&) = delete;

  bool Attach() {
    attached_ = host_ && host_->AttachClient(this);
    return attached_;
  }

  bool attached() const { return attached_; }

  // Events after this call reach `handler`; a null handler stops them.
  void SetEventHandler(Event handler) { events_ = std::move(handler); }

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
    // A handler may drop the last other reference: never detach inside Chromium's dispatch.
    scoped_refptr<ProtocolSession> self(this);
    if (id) {
      auto found = replies_.find(*id);
      if (found != replies_.end()) {
        Reply reply = std::move(found->second);
        replies_.erase(found);
        std::move(reply).Run(std::move(text));
      }
    } else if (events_ && text.size() <= kMaximumEventBytes) {
      std::optional<base::DictValue> value = base::JSONReader::ReadDict(text, base::JSON_PARSE_RFC);
      const std::string* method = value ? value->FindString("method") : nullptr;
      base::DictValue* params = value ? value->FindDict("params") : nullptr;
      if (method && params) {
        Event handler = events_;
        handler.Run(*method, std::move(*params));
      }
    }
    base::SingleThreadTaskRunner::GetCurrentDefault()->ReleaseSoon(FROM_HERE, std::move(self));
  }

  void AgentHostClosed(content::DevToolsAgentHost*) override {
    attached_ = false;
    events_.Reset();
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
  Event events_;
};

}  // namespace arx::devtools

#endif  // ARX_PROTOCOL_SESSION_H_
