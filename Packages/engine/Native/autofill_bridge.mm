#include "chrome/browser/arx/autofill_bridge.h"

#import <LocalAuthentication/LocalAuthentication.h>

#include <algorithm>

#include <cstring>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/callback_list.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/sys_string_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "base/values.h"
#include "base/i18n/rtl.h"
#include "chrome/browser/arx/sign_in_origin.h"
#include "chrome/browser/arx/sign_in_sources.h"
#include "components/password_manager/core/browser/password_manager_interface.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/autofill/chrome_autofill_client.h"
#include "components/autofill/content/browser/content_autofill_client.h"
#include "components/autofill/content/browser/content_autofill_driver.h"
#include "components/autofill/core/browser/foundations/autofill_manager.h"
#include "components/autofill/core/browser/foundations/scoped_autofill_managers_observation.h"
#include "components/autofill/core/common/aliases.h"
#include "components/autofill/core/common/autocomplete_parsing_util.h"
#include "components/autofill/core/common/autofill_prefs.h"
#include "components/autofill/core/common/form_data.h"
#include "components/prefs/pref_service.h"
#include "components/autofill/core/browser/filling/filling_product.h"
#include "components/autofill/core/browser/foundations/autofill_client.h"
#include "components/autofill/core/browser/suggestions/suggestion.h"
#include "components/autofill/core/browser/suggestions/suggestion_hiding_reason.h"
#include "components/autofill/core/browser/suggestions/suggestion_type.h"
#include "components/autofill/core/browser/ui/autofill_suggestion_delegate.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/password_manager/content/browser/content_password_manager_driver.h"
#include "components/password_manager/core/browser/passkey_credential.h"
#include "components/password_manager/core/browser/password_form.h"
#include "components/password_manager/core/browser/password_manager_client.h"
#include "components/password_manager/core/browser/webauthn_credentials_delegate.h"
#include "components/password_manager/core/browser/password_form_cache.h"
#include "components/password_manager/core/browser/password_manager.h"
#include "components/password_manager/core/common/password_manager_pref_names.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/focused_node_details.h"
#include "content/public/browser/global_routing_id.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/weak_document_ptr.h"
#include "content/public/browser/web_contents.h"
#include "content/public/browser/web_contents_observer.h"
#include "net/base/url_util.h"
#include "third_party/blink/public/common/input/web_input_event.h"
#include "ui/events/keycodes/keyboard_codes.h"
#include "ui/gfx/geometry/rect_f.h"
#include "url/origin.h"

namespace arx {
namespace {
using autofill::AutofillSuggestionDelegate;
using autofill::ChromeAutofillClient;
using autofill::FillingProduct;
using autofill::Suggestion;
using autofill::SuggestionHidingReason;
using autofill::SuggestionType;
using SessionId = autofill::AutofillClient::SuggestionUiSessionId;

constexpr size_t kMaximumItems = 64;
constexpr size_t kMaximumTextBytes = 256;
constexpr size_t kMaximumReasonBytes = 256;
// As Chrome's popup: a choice this soon after a list appears was meant for the
// page under it, and is ignored.
constexpr base::TimeDelta kIgnoreEarlyAccepts = base::Milliseconds(500);

std::optional<std::string> Reason(const char* text) {
  const size_t length = text ? strnlen(text, kMaximumReasonBytes + 1) : 0;
  if (!length || length > kMaximumReasonBytes) return std::nullopt;
  return std::string(text, length);
}

// What the app may show for a suggestion. Anything else is left out.
enum class Kind {
  kNone, kPassword, kPasskey, kAddress, kCard, kText, kListed, kUndo,
  kManagePasswords, kManageAddresses, kManageCards,
  // DEV-1487 (the Apple Passwords experiment): an account the app's sign-in
  // provider offered, or its row to pair. Chromium never sees these rows.
  kApplePassword,
  // DEV-1487: Chromium's "use a passkey from another device", which opens the
  // passkey sheet's phone step. Only a list grouped by source shows it.
  kPasskeyFromAnotherDevice,
};

Kind KindOf(SuggestionType type) {
  switch (type) {
    case SuggestionType::kPasswordEntry:
    case SuggestionType::kAccountStoragePasswordEntry:
      return Kind::kPassword;
    // DEV-558: a passkey for the page's conditional request (autocomplete
    // "webauthn"). Chromium's password manager selects it on accept, and
    // macOS asks for Touch ID or the password itself.
    case SuggestionType::kWebauthnCredential:
      return Kind::kPasskey;
    case SuggestionType::kWebauthnSignInWithAnotherDevice:
      return Kind::kPasskeyFromAnotherDevice;
    case SuggestionType::kAddressEntry:
    case SuggestionType::kAddressFieldByFieldFilling:
    case SuggestionType::kAddressEntryOnTyping:
      return Kind::kAddress;
    // Local cards only; server and virtual cards need Google Payments.
    case SuggestionType::kCreditCardEntry:
      return Kind::kCard;
    case SuggestionType::kAutocompleteEntry:
      return Kind::kText;
    // The page's own list (<datalist>), which the app names apart from what was typed before.
    case SuggestionType::kDatalistEntry:
      return Kind::kListed;
    case SuggestionType::kUndo:
      return Kind::kUndo;
    case SuggestionType::kAllSavedPasswordsEntry:
      return Kind::kManagePasswords;
    case SuggestionType::kManageAddress:
      return Kind::kManageAddresses;
    case SuggestionType::kManageCreditCard:
      return Kind::kManageCards;
    default:
      return Kind::kNone;
  }
}

// DEV-1487: a provider's row is tagged through its payload with its id.
constexpr char kProviderRowPrefix[] = "arx-sign-in-provider:";

std::optional<uint32_t> ProviderRow(const Suggestion& suggestion) {
  const auto* guid = std::get_if<Suggestion::Guid>(&suggestion.payload);
  if (!guid || !guid->value().starts_with(kProviderRowPrefix)) return std::nullopt;
  uint32_t id = 0;
  for (char c : guid->value().substr(sizeof(kProviderRowPrefix) - 1)) {
    if (c < '0' || c > '9' || id > (UINT32_MAX - 9) / 10) return std::nullopt;
    id = id * 10 + static_cast<uint32_t>(c - '0');
  }
  return id;
}

Kind KindOf(const Suggestion& suggestion) {
  if (ProviderRow(suggestion)) return Kind::kApplePassword;
  return KindOf(suggestion.type);
}

const char* KindName(Kind kind) {
  switch (kind) {
    case Kind::kPassword: return "password";
    case Kind::kPasskey: return "passkey";
    case Kind::kAddress: return "address";
    case Kind::kCard: return "card";
    case Kind::kText: return "text";
    case Kind::kListed: return "listed";
    case Kind::kUndo: return "undo";
    case Kind::kManagePasswords: return "managePasswords";
    case Kind::kManageAddresses: return "manageAddresses";
    case Kind::kManageCards: return "manageCards";
    case Kind::kApplePassword: return "applePassword";
    case Kind::kPasskeyFromAnotherDevice: return "passkeyFromAnotherDevice";
    case Kind::kNone: return "none";
  }
  return "none";
}

// DEV-1487: where a sign-in row comes from. A list grouped by source
// (kSourcesFirst) opens on one row per source; picking one shows its rows.
enum class Source { kNone = -1, kApplePasswords, kPasskeys, kSaved, kTyped, kListed };
constexpr int kSourceCount = 5;

Source SourceOf(Kind kind) {
  switch (kind) {
    case Kind::kApplePassword: return Source::kApplePasswords;
    case Kind::kPasskey: return Source::kPasskeys;
    case Kind::kPassword: return Source::kSaved;
    case Kind::kText: return Source::kTyped;
    case Kind::kListed: return Source::kListed;
    default: return Source::kNone;
  }
}

const char* SourceName(Source source) {
  switch (source) {
    case Source::kApplePasswords: return "applePasswords";
    case Source::kPasskeys: return "passkeys";
    case Source::kSaved: return "saved";
    case Source::kTyped: return "typed";
    case Source::kListed: return "listed";
    case Source::kNone: return "none";
  }
  return "none";
}

// Rows the engine adds to a grouped list, with indices past any native one: a
// source, and the row back to the sources.
constexpr int kSourceRowBase = 1 << 16;
constexpr int kBackRow = kSourceRowBase + 0xFF;
// The row that opens the Passwords app, last in a grouped list (Max's frame).
constexpr int kOpenPasswordsRow = kSourceRowBase + 0xFE;

bool IsSourceRow(int index) {
  return index >= kSourceRowBase && index < kSourceRowBase + kSourceCount;
}

// Why a list went away, for the app's diagnostics (DEV-1487).
const char* ReasonName(SuggestionHidingReason reason) {
  switch (reason) {
    case SuggestionHidingReason::kAcceptSuggestion: return "accepted";
    case SuggestionHidingReason::kEndEditing: return "endEditing";
    case SuggestionHidingReason::kFocusChanged: return "focusChanged";
    case SuggestionHidingReason::kContentAreaMoved: return "contentAreaMoved";
    case SuggestionHidingReason::kNoSuggestions: return "noSuggestions";
    case SuggestionHidingReason::kRendererEvent: return "rendererEvent";
    case SuggestionHidingReason::kTabGone: return "tabGone";
    case SuggestionHidingReason::kStaleData: return "staleData";
    case SuggestionHidingReason::kUserAborted: return "dismissed";
    case SuggestionHidingReason::kViewDestroyed: return "viewDestroyed";
    case SuggestionHidingReason::kFieldValueChanged: return "fieldValueChanged";
    default: return "other";
  }
}

// Opened in the app's Settings instead of Chrome's settings page.
const char* SettingsOf(Kind kind) {
  switch (kind) {
    case Kind::kManagePasswords: return "passwords";
    case Kind::kManageAddresses: return "addresses";
    case Kind::kManageCards: return "cards";
    default: return nullptr;
  }
}

const char* ProductName(FillingProduct product) {
  switch (product) {
    case FillingProduct::kPassword: return "password";
    case FillingProduct::kAddress: return "address";
    case FillingProduct::kCreditCard: return "card";
    default: return "other";
  }
}

std::string Bounded(const std::u16string& text) {
  std::string value = base::UTF16ToUTF8(text);
  if (value.size() <= kMaximumTextBytes) return value;
  size_t end = kMaximumTextBytes;
  while (end > 0 && (static_cast<unsigned char>(value[end]) & 0xC0) == 0x80) --end;
  return value.substr(0, end);
}

// Chrome labels a password suggestion with dots for its password; the app
// shows only the account and its site.
bool Masked(const std::u16string& text) {
  if (text.empty()) return false;
  for (char16_t c : text)
    if (c != u'•' && c != u'●' && c != u'*' && c != u' ') return false;
  return true;
}

bool NeedsAuthentication(Kind kind, ArxAutofillAuthentication mode) {
  switch (kind) {
    case Kind::kCard: return true;
    case Kind::kPassword: return mode != ARX_AUTOFILL_FILL_PASSWORDS_WITHOUT_ASKING;
    default: return false;
  }
}

struct Showing {
  SessionId id;
  // What the app knows this list by. A new list (shown or updated) gets a new
  // one, so a choice made from a list the page has since replaced is refused.
  uint64_t token = 0;
  // When the app was sent this list.
  base::TimeTicks shown_at;
  std::vector<Suggestion> suggestions;
  FillingProduct product = FillingProduct::kNone;
  base::WeakPtr<AutofillSuggestionDelegate> delegate;
  autofill::FormGlobalId form;
  autofill::FieldGlobalId field;
  gfx::RectF bounds;
  bool rtl = false;
  int selected = -1;
  // OnSuggestionsShown was delivered, so OnSuggestionsHidden must follow.
  bool shown = false;
  // DEV-1487: the sign-in provider's rows alone, for a field Chromium has
  // nothing for. No delegate hears of it.
  bool own = false;
  // DEV-1487: a sign-in list grouped by source, and the source it shows, or
  // kNone for the sources themselves.
  bool grouped = false;
  Source level = Source::kNone;
  // The sources whose rows a grouped list shows at its top, as results; the
  // rest are rows to open below them (Auto, kOtherSourcesBelow). None for
  // "Always ask" (kSourcesFirst).
  uint32_t inline_sources = 0;
  // DEV-1487: a grouped list ends with the row that opens the Passwords app,
  // unless the profile turned it off (kHidesOpenPasswords).
  bool open_passwords = true;
  // DEV-1487: the passkey from another device was left out: Chromium had no
  // security key or hybrid flow for the request (WithPasswordFooter).
  bool another_device_withheld = false;
  // Opened from Arx's key beside a field an extension owns (kKeyButton): it
  // stays below the field, over the extension's list, Chromium's "nothing of
  // mine" doesn't close it, and Chromium's newer suggestions open it again.
  bool from_key = false;
  content::WeakDocumentPtr document;
  content::GlobalRenderFrameHostId keys_frame;
  content::RenderWidgetHost::KeyPressEventCallback keys;
};

class Embedder;

// A fill waiting for the device owner.
struct Pending {
  uint64_t page = 0;
  // Suggestion has no default constructor.
  std::optional<Suggestion> suggestion;
  AutofillSuggestionDelegate::SuggestionMetadata metadata;
  autofill::FormGlobalId form;
  autofill::FieldGlobalId field;
  base::WeakPtr<AutofillSuggestionDelegate> delegate;
  content::WeakDocumentPtr document;
  content::WeakDocumentPtr main;
  LAContext* context = nil;
};

// DEV-1487 (the Apple Passwords experiment). The app's sign-in provider: set
// through ArxEngineSetSignInProvider, outside the ABI table, so an app that
// never sets it, and one on an engine built before it, behave as before.
using SignInProviderHandler = void (*)(void* context, uint64_t page, uint64_t request,
                                       const uint8_t* json, size_t size);

// DEV-1496, DEV-1494: field kinds beyond a sign-in's username and current
// password that a provider asks to hear about (ArxEngineSetSignInProviderKinds).
// None until it asks, so a provider that never does sees only sign-in fields.
constexpr uint32_t kAsksNewPassword = 1u << 0;
constexpr uint32_t kAsksOneTimeCode = 1u << 1;

enum class AskKind { kSignIn, kNewPassword, kOneTimeCode };

// The sign-in field a page's latest click asked about, and the provider's rows
// for it.
struct Ask {
  uint64_t request = 0;
  AskKind kind = AskKind::kSignIn;
  // The host of the field's frame, which a fill checks again.
  std::string site;
  autofill::FieldGlobalId field;
  // The form's own username and current password fields, as Chromium's
  // password manager parsed them: where a fill goes.
  autofill::FieldRendererId username;
  // A new-password ask's new password; a one-time-code ask's code field.
  autofill::FieldRendererId password;
  // A new-password ask's confirmation field, filled with the same password.
  autofill::FieldRendererId confirmation;
  // A new-password field's maxlength, when the page set one.
  std::optional<uint64_t> max_length;
  content::WeakDocumentPtr document;
  gfx::RectF bounds;
  bool rtl = false;
  std::vector<Suggestion> rows;
  // How many of `rows`, from the first, go at the very top of a list, above
  // the passkeys: the pairing row while Arx isn't paired (Max, DEV-1487).
  size_t first = 0;
  // An extension took over the profile's passwords and the route shows Arx's
  // key (kKeyButton): nothing shows on its own; the key opens the list.
  bool behind_extension = false;
  bool key_shown = false;
  // When the field last took focus or asked, and when Arx's key was last
  // pressed: a blur the page sends before either, within a moment, doesn't
  // take the key or its list away (DEV-1487).
  base::TimeTicks focused_at;
  base::TimeTicks pressed_at;
  // DEV-1487: until when Chromium is asked again for the field once the page
  // has focus back, as after the pairing sheet closes. Chromium's next ask
  // replaces this Ask, which ends it.
  base::TimeTicks refresh_until;
};

// DEV-1487: the suggestions Chromium had for a field an extension owns, kept
// for Arx's key to open later.
struct Parked {
  SessionId id;
  std::vector<Suggestion> suggestions;
  FillingProduct product = FillingProduct::kNone;
  base::WeakPtr<AutofillSuggestionDelegate> delegate;
  autofill::FormGlobalId form;
  autofill::FieldGlobalId field;
  gfx::RectF bounds;
  bool rtl = false;
  content::WeakDocumentPtr document;
  // DEV-1487: the page asked for a passkey, but Chromium had no phone,
  // tablet or security key to offer (WithPasswordFooter).
  bool another_device_withheld = false;
};

class PageWatch final : public content::WebContentsObserver,
                        public autofill::AutofillManager::Observer {
 public:
  PageWatch(content::WebContents* contents, uint64_t page);

  // AutofillManager::Observer: a field in any of the page's frames asked for
  // values, which a click or typing does.
  void OnBeforeAskForValuesToFill(autofill::AutofillManager& manager,
                                  autofill::FormGlobalId form,
                                  autofill::FieldGlobalId field,
                                  const autofill::FormData& form_data) override;
  // A field took focus, a click or the page's own (a password step's field
  // that the page focuses as it shows).
  void OnAfterFocusOnFormField(autofill::AutofillManager& manager,
                               autofill::FormGlobalId form,
                               autofill::FieldGlobalId field) override;

  void OnVisibilityChanged(content::Visibility visibility) override;
  void FrameSizeChanged(content::RenderFrameHost* frame, const gfx::Size&) override;
  void OnWebContentsLostFocus(content::RenderWidgetHost*) override;
  void OnWebContentsFocused(content::RenderWidgetHost*) override;
  void OnFocusChangedInPage(const content::FocusedNodeDetails&) override;
  void RenderFrameDeleted(content::RenderFrameHost* frame) override;
  void RenderFrameHostStateChanged(content::RenderFrameHost* frame,
                                   content::RenderFrameHost::LifecycleState old_state,
                                   content::RenderFrameHost::LifecycleState new_state) override;
  void DidFinishNavigation(content::NavigationHandle* navigation) override;
  void PrimaryPageChanged(content::Page&) override;
  void WebContentsDestroyed() override;

 private:
  const uint64_t page_;
  base::CallbackListSubscription zoom_;
  autofill::ScopedAutofillManagersObservation managers_{this};
};

// The frame the suggestions' field is in.
content::RenderFrameHost* FieldFrame(content::WebContents* contents,
                                     const autofill::FieldGlobalId& field) {
  content::RenderFrameHost* found = nullptr;
  contents->ForEachRenderFrameHost([&](content::RenderFrameHost* frame) {
    if (!found && autofill::LocalFrameToken(frame->GetFrameToken().value()) == field.frame_token)
      found = frame;
  });
  return found;
}

class Embedder final : public ChromeAutofillClient::EmbedderSuggestions {
 public:
  AutofillSuggestionsChanged changed = nullptr;
  ArxAutofillAuthentication authentication = ARX_AUTOFILL_ASK_DEVICE_OWNER;
  bool addresses = true;
  bool cards = true;
  std::map<uint64_t, base::WeakPtr<content::WebContents>> pages;
  std::map<uint64_t, std::unique_ptr<PageWatch>> watches;
  std::map<uint64_t, Showing> sessions;
  // The session the app was last told is shown, per page.
  std::map<uint64_t, uint64_t> told;
  std::string password_reason, card_reason;
  std::map<uint64_t, Pending> pending;
  uint64_t next_fill = 1;
  uint64_t next_token = 1;
  // DEV-1487.
  SignInProviderHandler provider = nullptr;
  void* provider_context = nullptr;
  // DEV-1496, DEV-1494: kAsksNewPassword, kAsksOneTimeCode.
  uint32_t provider_kinds = 0;
  std::map<uint64_t, Ask> asks;
  std::map<uint64_t, Parked> parked;
  uint64_t next_request = 1;
  // Lists of provider rows alone; far above the ids Chromium hands out.
  uint32_t next_own_session = 0x80000000u;
  // Suggestions()'s answer per page, kept for the span it returns.
  mutable std::map<uint64_t, std::vector<Suggestion>> chromium_suggestions;

  std::optional<uint64_t> PageOf(const content::WebContents* contents) const {
    for (const auto& [page, weak] : pages)
      if (weak.get() == contents) return page;
    return std::nullopt;
  }

  // ChromeAutofillClient::EmbedderSuggestions:
  bool Show(content::WebContents* contents, SessionId id,
            const autofill::AutofillClient::PopupOpenArgs& args,
            base::WeakPtr<AutofillSuggestionDelegate> delegate) override {
    const auto page = PageOf(contents);
    // Not an Arx page Arx attached clients to: leave it to Chrome.
    if (!page || !changed) return false;
    // A new query: a fill still waiting for the device owner was for another.
    CancelPending(*page);
    // DEV-1487: a sign-in field of a profile that chose Apple Passwords shows
    // only the provider's rows. Chromium's list stays out; the provider's own
    // list for the field stays, or comes with its answer.
    if (ProviderOnly(contents, FieldFrame(contents, args.field_id), args.field_id)) {
      auto own = sessions.find(*page);
      if (own != sessions.end() && own->second.own && own->second.field == args.field_id)
        return true;
      Retire(*page);
      TellHidden(*page, nullptr, "providerOnly");
      return true;
    }
    // DEV-1487: a list Arx's key opened for this field opens again with what
    // Chromium has now, as the person types.
    auto open = sessions.find(*page);
    const bool reopen = open != sessions.end() && open->second.from_key &&
                        open->second.field == args.field_id;
    // DEV-1487: Chromium often shows the same list again for one focus (the
    // click, the focus, the passkeys arriving). The person's place in it
    // stays when nothing they see changed (SameRows).
    std::optional<Showing> before;
    if (open != sessions.end() && !open->second.own && open->second.field == args.field_id &&
        open->second.selected != -1)
      before = open->second;
    Retire(*page);
    // Only for the field that has focus: suggestions for an iframe that lost
    // it on the way here are dropped.
    auto* frame = FieldFrame(contents, args.field_id);
    if (!frame || frame != contents->GetFocusedFrame() || !delegate ||
        Count(args.suggestions) == 0) {
      TellHidden(*page, nullptr, "notShown");
      return true;
    }
    // DEV-1487: Chromium's footer rows, which Helium leaves out.
    bool another_device_withheld = false;
    const std::vector<Suggestion> listed =
        SignIn(args.suggestions) ? WithPasswordFooter(frame, args.suggestions, another_device_withheld)
                                 : args.suggestions;
    // DEV-1489: an extension took over passwords in this profile (Apple's
    // iCloud Passwords turns the browser's own off once paired). It draws its
    // logins in the page, below the field, where Arx's panel would cover them,
    // so sign-in fields are left to it. Addresses and cards are unaffected.
    // DEV-1487: and anything else for a sign-in field the extension owns, such
    // as what was typed before: typing never shows Arx's list over the
    // extension's; only the key does (Max).
    auto owned_ask = asks.find(*page);
    const bool owned_field = owned_ask != asks.end() && owned_ask->second.behind_extension &&
                             owned_ask->second.field == args.field_id;
    if (PasswordsHandedToExtension(contents) && (SignIn(args.suggestions) || owned_field)) {
      // DEV-1487: kept for Arx's key, which opens them on request. A list the
      // key opened for this field takes them at once.
      auto ask = asks.find(*page);
      if (ask != asks.end() && ask->second.behind_extension && ask->second.field == args.field_id) {
        Parked& kept = parked[*page];
        kept.id = id;
        kept.suggestions = listed;
        kept.another_device_withheld = another_device_withheld;
        kept.product = delegate->GetMainFillingProduct();
        kept.delegate = delegate;
        kept.form = args.form_id;
        kept.field = args.field_id;
        kept.bounds = args.element_bounds;
        kept.rtl = args.text_direction == base::i18n::RIGHT_TO_LEFT;
        kept.document = frame->GetWeakDocumentPtr();
        if (reopen) {
          // After the current task, as a Show presents, and after the old
          // list's delegate hears it went.
          base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
              [](uint64_t page, uint64_t request) { Self().OpenFromKey(page, request); },
              *page, ask->second.request));
          return true;
        }
      }
      TellHidden(*page, nullptr, "extension");
      return true;
    }
    // DEV-1492: the rows this profile's Autofill choice offers. The session
    // keeps only those, so the arrow keys and Return reach nothing else.
    std::vector<Suggestion> offered = Merged(
        *page, args.field_id,
        Offered(contents, listed, SignInField(*page, contents, frame, args.field_id)));
    if (Count(offered) == 0) {
      TellHidden(*page, nullptr, "nothingOffered");
      return true;
    }
    Showing& session = sessions[*page];
    session.id = id;
    session.suggestions = std::move(offered);
    session.another_device_withheld = another_device_withheld;
    session.product = delegate->GetMainFillingProduct();
    session.delegate = delegate;
    session.form = args.form_id;
    session.field = args.field_id;
    session.bounds = args.element_bounds;
    session.rtl = args.text_direction == base::i18n::RIGHT_TO_LEFT;
    session.document = frame->GetWeakDocumentPtr();
    Group(session, contents, frame, args.field_id);
    if (before && before->grouped == session.grouped && SameRows(*before, session)) {
      session.level = before->level;
      session.selected = before->selected;
      if (!Visible(session, session.selected)) {
        session.level = Source::kNone;
        session.selected = -1;
      }
    }
    const autofill::FieldGlobalId expected = delegate->GetQueriedFieldId();
    // Like Chrome's popup, after the current task: the delegate finishes
    // asking first, and a newer query for another field wins.
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, SessionId id, autofill::FieldGlobalId expected) {
          Self().Present(page, id, expected);
        }, *page, id, expected));
    return true;
  }

  bool Update(content::WebContents* contents, const std::vector<Suggestion>& suggestions,
              FillingProduct product) override {
    const auto page = PageOf(contents);
    if (!page) return false;
    auto found = sessions.find(*page);
    if (found == sessions.end()) return false;
    // The provider's own list isn't Chromium's to update.
    if (found->second.own) return true;
    const bool sign_in_field = SignInField(
        *page, contents, found->second.document.AsRenderFrameHostIfValid(), found->second.field);
    std::vector<Suggestion> offered = Merged(
        *page, found->second.field,
        found->second.from_key ? KeyOffered(contents, suggestions)
                               : Offered(contents, suggestions, sign_in_field));
    if (product != found->second.product || Count(offered) == 0) {
      End(*page, SuggestionHidingReason::kStaleData, nullptr);
      return true;
    }
    found->second.suggestions = std::move(offered);
    found->second.selected = -1;
    if (found->second.shown) Notify(*page, /*fresh=*/true);
    return true;
  }

  void Hide(content::WebContents* contents, SuggestionHidingReason reason,
            std::optional<FillingProduct> product) override {
    const auto page = PageOf(contents);
    if (!page) return;
    auto found = sessions.find(*page);
    if (found != sessions.end() && product && *product != found->second.product) return;
    // DEV-1487: Chromium found nothing of its own for the field, which is when
    // the provider's rows show alone. Its answer often comes after theirs and
    // would close them at once. Another field asking or taking focus ends them
    // (EndOwnElsewhere), as do the page's focus and frame changes.
    if (found != sessions.end() && (found->second.own || found->second.from_key) &&
        reason == SuggestionHidingReason::kNoSuggestions)
      return;
    EndSoon(*page, reason);
  }

  std::optional<SessionId> Session(const content::WebContents* contents) const override {
    const auto page = PageOf(contents);
    if (!page) return std::nullopt;
    auto found = sessions.find(*page);
    // The provider's own list isn't one Chromium shows.
    if (found == sessions.end() || found->second.own) return std::nullopt;
    return found->second.id;
  }

  // What Chromium reads back of the shown list: its own rows, never the provider's (DEV-1487).
  base::span<const Suggestion> Suggestions(const content::WebContents* contents) const override {
    const auto page = PageOf(contents);
    auto found = page ? sessions.find(*page) : sessions.end();
    if (found == sessions.end()) return {};
    std::vector<Suggestion>& chromium = chromium_suggestions[*page];
    chromium = WithoutProviderRows(found->second.suggestions);
    return chromium;
  }

  // The app answers.
  bool Accept(uint64_t page, uint64_t id, uint32_t index) {
    auto found = sessions.find(page);
    if (found == sessions.end() || found->second.token != id) return false;
    auto& session = found->second;
    if (!Visible(session, static_cast<int>(index))) return false;
    // Too early: ignored, and the list stays.
    if (base::TimeTicks::Now() - session.shown_at < kIgnoreEarlyAccepts) return true;
    // DEV-1487: the row to open the Passwords app closes the list and asks
    // the app to open it.
    if (static_cast<int>(index) == kOpenPasswordsRow) {
      End(page, SuggestionHidingReason::kAcceptSuggestion, "passwordsApp");
      return true;
    }
    // DEV-1487: a source shows its rows, and back shows the sources again.
    // Nothing fills until a row of a source is picked.
    if (static_cast<int>(index) >= kSourceRowBase) {
      Navigate(page, static_cast<int>(index));
      return true;
    }
    const Suggestion& suggestion = session.suggestions[index];
    const Kind kind = KindOf(suggestion);
    // DEV-1487: the provider's row goes back to the app, never to Chromium.
    if (kind == Kind::kApplePassword) {
      const uint32_t row = *ProviderRow(suggestion);
      End(page, SuggestionHidingReason::kAcceptSuggestion, nullptr);
      Picked(page, row);
      return true;
    }
    if (const char* settings = SettingsOf(kind)) {
      End(page, SuggestionHidingReason::kAcceptSuggestion, settings);
      return true;
    }
    auto* main = MainFrame(page);
    if (!main || !session.document.AsRenderFrameHostIfValid() || !session.delegate) {
      End(page, SuggestionHidingReason::kStaleData, nullptr);
      return false;
    }

    Pending fill;
    fill.page = page;
    fill.suggestion = suggestion;
    fill.metadata.multi_index = {index};
    fill.form = session.form;
    fill.field = session.field;
    fill.delegate = session.delegate;
    fill.document = session.document;
    fill.main = main->GetWeakDocumentPtr();

    if (!NeedsAuthentication(kind, authentication)) {
      // Chrome's order: the delegate fills, then hides the suggestions.
      fill.delegate->DidAcceptSuggestion(*fill.suggestion, fill.metadata, fill.form, fill.field);
      End(page, SuggestionHidingReason::kAcceptSuggestion, nullptr);
      return true;
    }

    const std::string& reason = kind == Kind::kCard ? card_reason : password_reason;
    // As Chrome does before its own reauthentication: the suggestions go
    // first, and the fill waits for the device owner.
    End(page, SuggestionHidingReason::kAcceptSuggestion, nullptr);
    if (authentication == ARX_AUTOFILL_REFUSE_AUTHENTICATED_FILLS) return true;
    LAContext* context = [[LAContext alloc] init];
    NSError* error = nil;
    if (reason.empty() ||
        ![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error])
      return true;
    // One fill waits at a time; a newer choice replaces it.
    for (auto& [token, waiting] : pending) [waiting.context invalidate];
    pending.clear();
    const uint64_t token = next_fill++;
    fill.context = context;
    pending.emplace(token, std::move(fill));
    auto runner = base::SingleThreadTaskRunner::GetCurrentDefault();
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
            localizedReason:base::SysUTF8ToNSString(reason)
                      reply:^(BOOL success, NSError*) {
                        runner->PostTask(FROM_HERE, base::BindOnce(
                            [](uint64_t token, bool success) { Self().Authenticated(token, success); },
                            token, success == YES));
                      }];
    return true;
  }

  void Select(uint64_t page, uint64_t id, int32_t index) {
    auto found = sessions.find(page);
    if (found == sessions.end() || found->second.token != id) return;
    // The header back from a source is clicked, never highlighted (Max's frame).
    if (index < 0 || index == kBackRow || !Visible(found->second, index)) index = -1;
    found->second.selected = index;
  }

  void Dismiss(uint64_t page, uint64_t id) {
    auto found = sessions.find(page);
    if (found == sessions.end() || found->second.token != id) return;
    End(page, SuggestionHidingReason::kUserAborted, nullptr);
  }

  // The field's frame went away, left the active page or navigated: its
  // suggestions and any fill waiting for them go too.
  void FrameChanged(uint64_t page) {
    for (auto it = pending.begin(); it != pending.end();) {
      if (it->second.page == page && !it->second.document.AsRenderFrameHostIfValid()) {
        [it->second.context invalidate];
        it = pending.erase(it);
      } else {
        ++it;
      }
    }
    if (auto ask = asks.find(page); ask != asks.end()) {
      auto* frame = ask->second.document.AsRenderFrameHostIfValid();
      if (!frame || !frame->IsActive()) asks.erase(ask);
    }
    auto found = sessions.find(page);
    if (found == sessions.end()) return;
    auto* frame = found->second.document.AsRenderFrameHostIfValid();
    if (!frame || !frame->IsActive())
      End(page, SuggestionHidingReason::kViewDestroyed, nullptr);
  }

  // DEV-1487. A click or typing in a field of the page's focused frame that
  // Chromium's password manager parsed as a sign-in field (its username, a
  // username-only form's field, or its current password; never a new
  // password): the provider is asked for rows for the field's site. Its answer
  // comes later, as ArxEngineAnswerSignIn.
  void AskForSignIn(uint64_t page, autofill::AutofillManager& manager,
                    const autofill::FieldGlobalId& field_id, const autofill::FormData& form) {
    EndOwnElsewhere(page, field_id);
    HideKeyElsewhere(page, field_id);
    const autofill::FormFieldData* field = form.FindFieldByGlobalId(field_id);
    if (!field) return;
    std::optional<Ask> ask = SignInAsk(page, manager, field_id, field);
    if (!ask) return;
    ask->bounds = field->bounds();
    ask->rtl = field->text_direction() == base::i18n::RIGHT_TO_LEFT;
    // The same field asks again as the person types: its rows stay until the
    // provider answers.
    if (auto old = asks.find(page); old != asks.end() && old->second.field == field_id) {
      ask->rows = std::move(old->second.rows);
      ask->first = old->second.first;
    }
    ask->focused_at = base::TimeTicks::Now();
    const AskKind kind = ask->kind;
    const bool password = kind != AskKind::kSignIn || field_id.renderer_id == ask->password;
    const uint64_t request = ask->request;
    const std::string site = ask->site;
    const std::optional<uint64_t> max_length = ask->max_length;
    asks[page] = std::move(*ask);

    base::DictValue body;
    body.Set("type", "ask");
    body.Set("site", site);
    switch (kind) {
      case AskKind::kSignIn: body.Set("field", password ? "password" : "username"); break;
      case AskKind::kNewPassword: body.Set("field", "newPassword"); break;
      case AskKind::kOneTimeCode: body.Set("field", "oneTimeCode"); break;
    }
    if (max_length) body.Set("maxLength", static_cast<int>(*max_length));
    // What the person typed into an account field narrows the provider's rows.
    // Never a password field's, a new password's or a code's.
    if (!password) body.Set("typed", Bounded(field->value()));
    PostProvider(page, request, std::move(body));
    if (asks[page].behind_extension) ShowKey(page);
  }

  // DEV-1487: Arx's key for the page's field an extension owns, at the field.
  void ShowKey(uint64_t page) {
    auto found = asks.find(page);
    if (found == asks.end() || !found->second.behind_extension) return;
    Ask& ask = found->second;
    ask.key_shown = true;
    base::DictValue body;
    body.Set("type", "key");
    body.Set("state", "shown");
    body.Set("x", ask.bounds.x());
    body.Set("y", ask.bounds.y());
    body.Set("width", ask.bounds.width());
    body.Set("height", ask.bounds.height());
    body.Set("rtl", ask.rtl);
    PostProvider(page, ask.request, std::move(body));
  }

  // The field moved, lost focus or went: the key goes too. A list closing
  // doesn't take it; the field still has focus.
  void HideKey(uint64_t page, const char* reason) {
    auto found = asks.find(page);
    if (found == asks.end() || !found->second.key_shown) return;
    found->second.key_shown = false;
    base::DictValue body;
    body.Set("type", "key");
    body.Set("state", "hidden");
    body.Set("reason", reason);
    PostProvider(page, found->second.request, std::move(body));
  }

  // DEV-1487: the key's list would have no rows (no source has anything for
  // the field, and no Open Passwords row): it doesn't open, so no empty list
  // takes the field's keys.
  bool NothingToOffer(uint64_t page, uint64_t request) {
    sessions.erase(page);
    KeyNotOpened(page, request, "nothingToOffer");
    return false;
  }

  // Why a click on the key opened nothing, for the app's log: a reason name,
  // nothing from the page.
  void KeyNotOpened(uint64_t page, uint64_t request, const char* reason) {
    base::DictValue body;
    body.Set("type", "key");
    body.Set("state", "click");
    body.Set("reason", reason);
    PostProvider(page, request, std::move(body));
  }

  // DEV-1487: a blur or the renderer's own hide. The iCloud Passwords
  // extension's script blurs the field around its popup, and a click on Arx's
  // key can cost the page its focus for a moment (Max's log: "key: shown",
  // then "hidden (endEditing)" within 1-2 s, often before any click). These
  // take the key, and a list the key opened, only if the field hasn't taken
  // focus again and the key wasn't pressed within kSettle.
  static constexpr base::TimeDelta kSettle = base::Milliseconds(400);

  static bool Transient(SuggestionHidingReason reason) {
    return reason == SuggestionHidingReason::kEndEditing ||
           reason == SuggestionHidingReason::kFocusChanged ||
           reason == SuggestionHidingReason::kRendererEvent;
  }

  // Whether the page's field took focus or the key was pressed after `at`.
  bool SettledSince(uint64_t page, base::TimeTicks at) const {
    auto found = asks.find(page);
    return found != asks.end() &&
           (found->second.focused_at > at || found->second.pressed_at > at);
  }

  void HideKeySoon(uint64_t page, SuggestionHidingReason reason) {
    const base::TimeTicks at = base::TimeTicks::Now();
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, SuggestionHidingReason reason, base::TimeTicks at) {
          auto& self = Self();
          if (!self.SettledSince(page, at)) self.HideKey(page, ReasonName(reason));
        }, page, reason, at), kSettle);
  }

  // A list the key opened outlasts a transient hide the same way; any other
  // ends at once.
  void EndSoon(uint64_t page, SuggestionHidingReason reason) {
    auto found = sessions.find(page);
    if (found == sessions.end() || !found->second.from_key || !Transient(reason))
      return End(page, reason, nullptr);
    HideKeySoon(page, reason);
    const base::TimeTicks at = base::TimeTicks::Now();
    const SessionId id = found->second.id;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, SessionId id, SuggestionHidingReason reason, base::TimeTicks at) {
          auto& self = Self();
          auto session = self.sessions.find(page);
          if (session == self.sessions.end() || session->second.id != id) return;
          if (!self.SettledSince(page, at)) self.End(page, reason, nullptr);
        }, page, id, reason, at), kSettle);
  }

  // Another field took focus or was clicked.
  void HideKeyElsewhere(uint64_t page, const autofill::FieldGlobalId& field_id) {
    auto found = asks.find(page);
    if (found != asks.end() && found->second.field != field_id) HideKey(page, "otherField");
  }

  // The renderer's own hide comes with a scroll, among others; the next click
  // or key in the field shows the key again.
  static bool MovesTheField(SuggestionHidingReason reason) {
    switch (reason) {
      case SuggestionHidingReason::kContentAreaMoved:
      case SuggestionHidingReason::kTabGone:
      case SuggestionHidingReason::kViewDestroyed:
        return true;
      default:
        return false;
    }
  }

  // DEV-1487: the provider has more to offer for the request's field, as once
  // Arx is paired: Chromium asks again for the field, as a click does, so the
  // list comes back whole (Chromium's rows, passkeys included, with the
  // provider's), not the provider's rows alone. False when the request isn't
  // current or its document went.
  //
  // The pairing sheet has the focus when this comes, and the renderer shows
  // nothing for a field in a page without it (Max's log: no "ask" until a
  // real refocus). So it asks now if the page has focus, and again when the
  // page next takes focus, until Chromium asks for the field or a few
  // seconds pass. Each step posts a reason for the app's log.
  static constexpr base::TimeDelta kRefreshWindow = base::Seconds(5);

  bool RefreshSignIn(uint64_t page, uint64_t request) {
    auto found = asks.find(page);
    if (found == asks.end() || found->second.request != request) {
      Refreshed(page, request, found == asks.end() ? "noAsk" : "notCurrent");
      return false;
    }
    auto* frame = found->second.document.AsRenderFrameHostIfValid();
    if (!frame || !frame->IsActive()) {
      Refreshed(page, request, "noDocument");
      return false;
    }
    found->second.refresh_until = base::TimeTicks::Now() + kRefreshWindow;
    auto* view = frame->GetView();
    if (!view || !view->HasFocus()) {
      Refreshed(page, request, "waitsForFocus");
      return true;
    }
    return TriggerRefresh(page);
  }

  // Has the renderer ask for the kept field again, as a click does.
  bool TriggerRefresh(uint64_t page) {
    auto found = asks.find(page);
    if (found == asks.end()) return false;
    const uint64_t request = found->second.request;
    auto* frame = found->second.document.AsRenderFrameHostIfValid();
    if (!frame || !frame->IsActive()) {
      found->second.refresh_until = {};
      Refreshed(page, request, "noDocument");
      return false;
    }
    // The base class's public call; ContentAutofillDriver keeps its override private.
    autofill::AutofillDriver* driver = autofill::ContentAutofillDriver::GetForRenderFrameHost(frame);
    if (!driver) {
      found->second.refresh_until = {};
      Refreshed(page, request, "noDriver");
      return false;
    }
    driver->RendererShouldTriggerSuggestions(
        found->second.field, autofill::AutofillSuggestionTriggerSource::kFormControlElementClicked);
    Refreshed(page, request, "asked");
    return true;
  }

  // The page took focus: a refresh still waiting asks now, after the
  // renderer has the focus too.
  void PageFocused(uint64_t page) {
    auto found = asks.find(page);
    if (found == asks.end() || found->second.refresh_until < base::TimeTicks::Now()) return;
    const uint64_t request = found->second.request;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, uint64_t request) {
          auto& self = Self();
          auto ask = self.asks.find(page);
          if (ask == self.asks.end() || ask->second.request != request ||
              ask->second.refresh_until < base::TimeTicks::Now())
            return;
          self.TriggerRefresh(page);
        }, page, request), base::Milliseconds(50));
  }

  // How a refresh went, for the app's log: a reason name, nothing from the page.
  void Refreshed(uint64_t page, uint64_t request, const char* reason) {
    base::DictValue body;
    body.Set("type", "refresh");
    body.Set("reason", reason);
    PostProvider(page, request, std::move(body));
  }

  // DEV-1487: Arx's key was clicked. Its list opens below the field, over the
  // extension's: Chromium's suggestions it had for the field, with the
  // provider's rows, grouped as Auto's. False when the request isn't the
  // page's current one or its field's document went.
  //
  // The click can take focus from the page before it gets here (Max's log:
  // "list opened false", then "key: hidden"), so this works from what the
  // engine kept when the key showed, not the page's live focus: it gives the
  // page its focus back and opens the list for the field it kept.
  bool OpenFromKey(uint64_t page, uint64_t request) {
    auto found = asks.find(page);
    const char* missing = found == asks.end()                    ? "noAsk"
                          : found->second.request != request    ? "notCurrent"
                          : !found->second.behind_extension      ? "notBehindExtension"
                                                                 : nullptr;
    if (missing) {
      KeyNotOpened(page, request, missing);
      return false;
    }
    found->second.pressed_at = base::TimeTicks::Now();
    const Ask& ask = found->second;
    // The key toggles its list (Max): pressed while it's open, it closes.
    if (auto open = sessions.find(page); open != sessions.end() && open->second.from_key &&
                                         open->second.field == ask.field) {
      End(page, SuggestionHidingReason::kUserAborted, nullptr);
      return true;
    }
    auto page_found = pages.find(page);
    auto* contents = page_found == pages.end() ? nullptr : page_found->second.get();
    auto* frame = ask.document.AsRenderFrameHostIfValid();
    if (!contents || !frame || !frame->IsActive()) {
      KeyNotOpened(page, request, !contents ? "noPage" : "noDocument");
      return false;
    }
    if (contents->GetFocusedFrame() != frame) {
      // The page's own focus moved; its view's first responder is restored
      // here, the field keeps the page's focus within its frame.
      KeyNotOpened(page, request, "focusMoved");
      contents->Focus();
      if (auto* view = frame->GetView()) view->Focus();
    } else if (auto* view = frame->GetView(); view && !view->HasFocus()) {
      contents->Focus();
    }
    CancelPending(page);
    Retire(page);
    auto stored = parked.find(page);
    const bool chromium = stored != parked.end() && stored->second.field == ask.field &&
                          stored->second.delegate && stored->second.document.AsRenderFrameHostIfValid();
    const uint32_t route = arx::SignInRouteFor(contents->GetBrowserContext()).suggestions;
    Showing& session = sessions[page];
    session.grouped = true;
    session.inline_sources = InlineSources(route);
    session.level = Source::kNone;
    session.selected = -1;
    session.from_key = true;
    session.open_passwords = !(route & arx::kHidesOpenPasswords);
    session.field = ask.field;
    session.document = ask.document;
    session.product = FillingProduct::kPassword;
    if (chromium) {
      const Parked& kept = stored->second;
      session.id = kept.id;
      session.suggestions = Merged(page, ask.field, KeyOffered(contents, kept.suggestions));
      session.product = kept.product;
      session.delegate = kept.delegate;
      session.form = kept.form;
      session.bounds = kept.bounds;
      session.rtl = kept.rtl;
      session.document = kept.document;
      session.another_device_withheld = kept.another_device_withheld;
      if (Rows(session).empty()) return NothingToOffer(page, request);
      Present(page, kept.id, ask.field);
      return true;
    }
    session.id = SessionId::FromUnsafeValue(next_own_session++);
    session.suggestions = Merged(page, ask.field, {});
    if (Rows(session).empty()) return NothingToOffer(page, request);
    session.bounds = ask.bounds;
    session.rtl = ask.rtl;
    session.own = true;
    session.shown = true;
    session.keys_frame = frame->GetGlobalId();
    session.keys = base::BindRepeating(
        [](uint64_t page, uint32_t id, const input::NativeWebKeyboardEvent& event) {
          return Self().Key(page, id, event);
        }, page, session.id.value());
    frame->GetRenderWidgetHost()->AddKeyPressEventCallback(session.keys);
    Notify(page, /*fresh=*/true);
    return true;
  }

  // A sign-in form's password field took focus, the page's own focus
  // included: the provider may fill the account the person picked on the
  // flow's previous step, which it remembers, without a list or a click. It
  // answers no rows for this.
  void FocusedSignIn(uint64_t page, autofill::AutofillManager& manager,
                     const autofill::FieldGlobalId& field_id) {
    EndOwnElsewhere(page, field_id);
    HideKeyElsewhere(page, field_id);
    // The same field took focus again, as after a blur the extension's script
    // sends: its key stays, or shows again (DEV-1487).
    if (auto same = asks.find(page); same != asks.end() && same->second.field == field_id) {
      same->second.focused_at = base::TimeTicks::Now();
      PageFocused(page);
      if (same->second.behind_extension && !same->second.key_shown) ShowKey(page);
    }
    std::optional<Ask> ask = SignInAsk(page, manager, field_id, nullptr);
    if (!ask || ask->kind != AskKind::kSignIn || field_id.renderer_id != ask->password) return;
    // Behind an extension the provider fills nothing by itself.
    if (ask->behind_extension) return;
    const uint64_t request = ask->request;
    const std::string site = ask->site;
    asks[page] = std::move(*ask);

    base::DictValue body;
    body.Set("type", "focused");
    body.Set("site", site);
    PostProvider(page, request, std::move(body));
  }

  // The provider's rows for the page's current request. They join Chromium's
  // list for the same field, or show alone.
  void Answer(uint64_t page, uint64_t request, std::vector<Suggestion> rows, size_t first) {
    auto found = asks.find(page);
    if (found == asks.end() || found->second.request != request) return;
    Ask& ask = found->second;
    ask.rows = std::move(rows);
    ask.first = std::min(first, ask.rows.size());
    auto session = sessions.find(page);
    if (session != sessions.end()) {
      // Another field's list stays as it is.
      if (session->second.field != ask.field) return;
      session->second.suggestions = Merged(page, ask.field, std::move(session->second.suggestions));
      if (Count(session->second.suggestions) == 0) {
        End(page, SuggestionHidingReason::kStaleData, nullptr);
        return;
      }
      session->second.selected = -1;
      if (session->second.shown) Notify(page, /*fresh=*/true);
      return;
    }
    if (!ask.rows.empty() && !ask.behind_extension) ShowOwn(page);
  }

  // Fills an account through Chromium's password manager into the form's
  // username and password fields the request found, by their ids, while the
  // field's document is still the one asked about, on the same host, and its
  // frame has focus. An empty username or password leaves that field as it is.
  bool FillSignIn(uint64_t page, uint64_t request, const std::u16string& username,
                  const std::u16string& password) {
    auto found = asks.find(page);
    if (found == asks.end() || found->second.request != request) return false;
    const Ask& ask = found->second;
    auto page_found = pages.find(page);
    auto* contents = page_found == pages.end() ? nullptr : page_found->second.get();
    auto* frame = ask.document.AsRenderFrameHostIfValid();
    if (!contents || !frame || !frame->IsActive() || contents->GetFocusedFrame() != frame ||
        frame->GetLastCommittedOrigin().host() != ask.site)
      return false;
    auto* driver = password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(frame);
    if (!driver) return false;
    bool filled = false;
    if (!ask.username.is_null() && !username.empty()) {
      driver->FillField(ask.username, username,
                        autofill::FieldPropertiesFlags::kAutofilledOnUserTrigger, base::DoNothing());
      filled = true;
    }
    if (!ask.password.is_null() && !password.empty()) {
      driver->FillField(ask.password, password,
                        autofill::FieldPropertiesFlags::kAutofilledOnUserTrigger, base::DoNothing());
      filled = true;
    }
    // DEV-1496: a new password goes into its confirmation field too.
    if (ask.kind == AskKind::kNewPassword && !ask.confirmation.is_null() && !password.empty())
      driver->FillField(ask.confirmation, password,
                        autofill::FieldPropertiesFlags::kAutofilledOnUserTrigger, base::DoNothing());
    return filled;
  }

  // Drops a page's fill waiting for the device owner.
  void CancelPending(uint64_t page) {
    for (auto it = pending.begin(); it != pending.end();) {
      if (it->second.page == page) {
        [it->second.context invalidate];
        it = pending.erase(it);
      } else {
        ++it;
      }
    }
  }

  void Forget(uint64_t page) {
    End(page, SuggestionHidingReason::kTabGone, nullptr);
    CancelPending(page);
    HideKey(page, "tabGone");
    asks.erase(page);
    parked.erase(page);
    told.erase(page);
    chromium_suggestions.erase(page);
    watches.erase(page);
    pages.erase(page);
  }

  void Stop() {
    std::vector<uint64_t> shown;
    for (const auto& [page, session] : sessions) shown.push_back(page);
    for (uint64_t page : shown) End(page, SuggestionHidingReason::kViewDestroyed, nullptr);
    for (auto& [token, waiting] : pending) [waiting.context invalidate];
    pending.clear();
    asks.clear();
    parked.clear();
    told.clear();
    chromium_suggestions.clear();
    watches.clear();
    pages.clear();
    changed = nullptr;
  }

  // Ends a page's suggestions: no keys, the delegate told, the app told.
  void End(uint64_t page, SuggestionHidingReason reason, const char* settings) {
    if (Transient(reason)) {
      HideKeySoon(page, reason);
    } else if (MovesTheField(reason)) {
      HideKey(page, ReasonName(reason));
    }
    auto found = sessions.find(page);
    if (found == sessions.end()) return TellHidden(page, settings, ReasonName(reason));
    Showing session = std::move(found->second);
    sessions.erase(found);
    ReleaseKeys(session);
    if (session.shown) {
      if (session.delegate) {
        session.delegate->ClearPreviewedForm();
        session.delegate->OnSuggestionsHidden(reason);
      }
    }
    TellHidden(page, settings, ReasonName(reason));
  }

  // A newer Show replaces the page's session. The delegate hears of it after
  // the current task, as with Chrome's popup; the app only once the new one is
  // shown or fails to.
  void Retire(uint64_t page) {
    auto found = sessions.find(page);
    if (found == sessions.end()) return;
    Showing session = std::move(found->second);
    sessions.erase(found);
    ReleaseKeys(session);
    if (!session.shown || !session.delegate) return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
        [](base::WeakPtr<AutofillSuggestionDelegate> delegate) {
          if (!delegate) return;
          delegate->ClearPreviewedForm();
          delegate->OnSuggestionsHidden(SuggestionHidingReason::kStaleData);
        }, session.delegate));
  }

  void TellHidden(uint64_t page, const char* settings, const char* reason) {
    auto told_session = told.find(page);
    if (told_session == told.end()) return;
    const uint64_t id = told_session->second;
    told.erase(told_session);
    base::DictValue body;
    body.Set("state", "hidden");
    if (settings) body.Set("open", settings);
    body.Set("reason", reason);
    Post(page, id, std::move(body));
  }

  static Embedder& Self();

 private:
  static bool Selectable(const Suggestion& suggestion) {
    return KindOf(suggestion) != Kind::kNone && suggestion.IsAcceptable();
  }

  // The rows the app is sent, in order, by index: native suggestions, and in a
  // grouped list the rows for its sources and the row back (DEV-1487).
  // DEV-1487: the footer's order, in every list: the rows first (0), then the
  // passkey from another device (1), then Manage (2); Open Passwords last.
  static int ActionOrder(Kind kind) {
    switch (kind) {
      case Kind::kPasskeyFromAnotherDevice: return 1;
      case Kind::kManagePasswords: case Kind::kManageAddresses: case Kind::kManageCards: return 2;
      default: return 0;
    }
  }

  // DEV-1487: Chromium's footer for a sign-in list, which Helium's patch
  // leaves out (PasswordSuggestionGenerator::AppendOptionalFooterSection
  // returns at once): under Chromium's own conditions, the passkey from another
  // device when the page's passkey request can use a security key or a phone
  // (hybrid), and Manage Passwords when the list has a password or a passkey,
  // or that row. Both are Chromium's own suggestion types: Chromium's password
  // manager takes the first on accept (its security key and hybrid flow); Arx
  // opens its own list for the second. The app titles both. A request with no
  // such flow sets `withheld`, for the app's log.
  static std::vector<Suggestion> WithPasswordFooter(content::RenderFrameHost* frame,
                                                    std::vector<Suggestion> suggestions,
                                                    bool& withheld) {
    withheld = false;
    auto has = [&](SuggestionType type) {
      return std::any_of(suggestions.begin(), suggestions.end(),
                         [type](const Suggestion& s) { return s.type == type; });
    };
    const bool passkey_listed = has(SuggestionType::kWebauthnCredential);
    const bool fillable = passkey_listed || has(SuggestionType::kPasswordEntry) ||
                          has(SuggestionType::kAccountStoragePasswordEntry);
    auto* driver = frame ? password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(frame) : nullptr;
    auto* client = driver ? driver->client() : nullptr;
    auto* delegate = client ? client->GetWebAuthnCredentialsDelegateForDriver(driver) : nullptr;
    const bool passkey_request = delegate && delegate->GetPasskeys().has_value();
    const bool another_device = passkey_request && delegate->IsSecurityKeyOrHybridFlowAvailable();
    withheld = passkey_request && !another_device;
    if (!fillable && !another_device) return suggestions;
    if (another_device && !has(SuggestionType::kWebauthnSignInWithAnotherDevice)) {
      suggestions.emplace_back(u"Passkey from Another Device", u"", Suggestion::Icon::kDevice,
                               SuggestionType::kWebauthnSignInWithAnotherDevice);
    }
    if (!has(SuggestionType::kAllSavedPasswordsEntry)) {
      Suggestion manage(u"Manage Passwords", u"", Suggestion::Icon::kSettings,
                        SuggestionType::kAllSavedPasswordsEntry);
      manage.filtration_policy = Suggestion::FiltrationPolicy::kStatic;
      suggestions.push_back(std::move(manage));
    }
    return suggestions;
  }

  static std::vector<int> Rows(const Showing& session) {
    std::vector<int> rows;
    const auto& suggestions = session.suggestions;
    if (!session.grouped) {
      // DEV-1487: the rows in Chromium's order, then the footer in Max's:
      // the passkey from another device, then Manage.
      for (const int group : {0, 1, 2})
        for (size_t index = 0; index < suggestions.size() && rows.size() < kMaximumItems; ++index)
          if (Selectable(suggestions[index]) && ActionOrder(KindOf(suggestions[index])) == group)
            rows.push_back(static_cast<int>(index));
      return rows;
    }
    if (session.level != Source::kNone) {
      rows.push_back(kBackRow);
      for (size_t index = 0; index < suggestions.size() && rows.size() < kMaximumItems; ++index)
        if (Selectable(suggestions[index]) && SourceOf(KindOf(suggestions[index])) == session.level)
          rows.push_back(static_cast<int>(index));
      return rows;
    }
    // The inline sources' rows first, as results. With none of them, a list
    // that has some (Auto) shows every source's rows as it would ungrouped.
    uint32_t inline_sources = session.inline_sources;
    if (inline_sources) {
      const bool any = std::any_of(suggestions.begin(), suggestions.end(), [&](const Suggestion& s) {
        const Source source = SourceOf(KindOf(s));
        return Selectable(s) && source != Source::kNone &&
               (inline_sources & (1u << static_cast<int>(source)));
      });
      if (!any) inline_sources = ~0u;
    }
    auto is_inline = [inline_sources](Source source) {
      return source != Source::kNone && (inline_sources & (1u << static_cast<int>(source)));
    };
    for (size_t index = 0; index < suggestions.size() && rows.size() < kMaximumItems; ++index)
      if (Selectable(suggestions[index]) && is_inline(SourceOf(KindOf(suggestions[index]))))
        rows.push_back(static_cast<int>(index));
    // Then the other sources, one row each, in the order their first rows
    // come; then the rows that belong to none (passkey from another device,
    // Undo, Manage).
    bool listed[kSourceCount] = {};
    for (const auto& suggestion : suggestions) {
      if (!Selectable(suggestion) || rows.size() >= kMaximumItems) continue;
      const Source source = SourceOf(KindOf(suggestion));
      if (source == Source::kNone || is_inline(source) || listed[static_cast<int>(source)]) continue;
      listed[static_cast<int>(source)] = true;
      rows.push_back(kSourceRowBase + static_cast<int>(source));
    }
    // Undo, then below the list's line the actions in Max's order: the
    // passkey from another device, Manage, then the row to open the Passwords
    // app, which is the engine's own.
    for (const int group : {0, 1, 2})
      for (size_t index = 0; index < suggestions.size() && rows.size() < kMaximumItems; ++index) {
        const Kind kind = KindOf(suggestions[index]);
        if (Selectable(suggestions[index]) && SourceOf(kind) == Source::kNone && ActionOrder(kind) == group)
          rows.push_back(static_cast<int>(index));
      }
    if (session.open_passwords && rows.size() < kMaximumItems) rows.push_back(kOpenPasswordsRow);
    return rows;
  }

  // DEV-1487: whether two lists show the same rows, by type and title, in
  // the same places, at the level the person was on.
  static bool SameRows(const Showing& before, Showing after) {
    after.level = before.level;
    const auto rows = Rows(before);
    if (rows != Rows(after) || before.open_passwords != after.open_passwords) return false;
    for (const int row : rows) {
      if (row < 0 || row >= static_cast<int>(before.suggestions.size())) continue;
      const Suggestion& a = before.suggestions[row];
      const Suggestion& b = after.suggestions[row];
      if (a.type != b.type || a.main_text.value != b.main_text.value) return false;
    }
    return true;
  }

  static bool Visible(const Showing& session, int index) {
    const auto rows = Rows(session);
    return std::find(rows.begin(), rows.end(), index) != rows.end();
  }

  static size_t CountOf(const Showing& session, Source source) {
    return std::count_if(session.suggestions.begin(), session.suggestions.end(),
        [source](const Suggestion& s) { return Selectable(s) && SourceOf(KindOf(s)) == source; });
  }

  // Into a source's rows, or back to the sources with the one left selected.
  void Navigate(uint64_t page, int row) {
    auto found = sessions.find(page);
    if (found == sessions.end() || !found->second.grouped) return;
    auto& session = found->second;
    if (row == kBackRow) {
      const Source left = session.level;
      session.level = Source::kNone;
      session.selected = kSourceRowBase + static_cast<int>(left);
    } else {
      session.level = static_cast<Source>(row - kSourceRowBase);
      const auto rows = Rows(session);
      // The first row of the source, past the row back.
      session.selected = rows.size() > 1 ? rows[1] : -1;
    }
    Notify(page);
  }

  // `chrome.privacy.services.passwordSavingEnabled` set to false by an
  // extension: that extension handles the profile's passwords.
  static bool PasswordsHandedToExtension(content::WebContents* contents) {
    const PrefService* prefs =
        Profile::FromBrowserContext(contents->GetBrowserContext())->GetPrefs();
    const PrefService::Preference* service =
        prefs ? prefs->FindPreference(password_manager::prefs::kCredentialsEnableService)
              : nullptr;
    return service && service->IsExtensionControlled() && !service->GetValue()->GetBool();
  }

  // Saved passwords or passkeys for a sign-in field.
  static bool SignIn(const std::vector<Suggestion>& suggestions) {
    for (const auto& suggestion : suggestions) {
      const Kind kind = KindOf(suggestion);
      if (kind == Kind::kPassword || kind == Kind::kPasskey) return true;
    }
    return false;
  }

  // A sign-in list as the profile's route offers it (DEV-1492): saved
  // passwords (with their "manage" row) and passkeys only where the Autofill
  // choice includes them, and saved passwords below the rest when it asks.
  // Other lists pass unchanged.
  // DEV-1487: what the key's list keeps. A route that leaves the field to the
  // extension ("iCloud Passwords") keeps all of Chromium's rows behind the
  // key, as Auto offers them; others keep what they offer.
  static std::vector<Suggestion> KeyOffered(content::WebContents* contents,
                                            const std::vector<Suggestion>& suggestions) {
    const uint32_t route = arx::SignInRouteFor(contents->GetBrowserContext()).suggestions;
    // A route with an order of its own names its sources exactly (DEV-1487):
    // the key's list keeps only those, as the field would.
    return arx::HasOrder(route) || (route & (arx::kOffersPasswords | arx::kOffersPasskeys))
               ? Offered(contents, suggestions, /*sign_in_field=*/true)
               : suggestions;
  }

  // DEV-1487: the store of a passkey row, from Chromium's own record of the
  // credential (its PasskeyCredential's source), found by the credential id
  // the row carries: "applePasswords" for iCloud Keychain, "profile" for the
  // profile's own authenticator, "other" for the rest; null when the record
  // isn't there.
  static const char* PasskeyStore(const Showing& session, const Suggestion& suggestion) {
    const auto* guid = std::get_if<Suggestion::Guid>(&suggestion.payload);
    auto* frame = session.document.AsRenderFrameHostIfValid();
    if (!guid || !frame) return nullptr;
    auto* driver = password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(frame);
    auto* client = driver ? driver->client() : nullptr;
    auto* delegate = client ? client->GetWebAuthnCredentialsDelegateForDriver(driver) : nullptr;
    if (!delegate) return nullptr;
    auto passkeys = delegate->GetPasskeys();
    if (!passkeys.has_value() || !*passkeys) return nullptr;
    std::string id;
    if (!base::Base64Decode(guid->value(), &id)) return nullptr;
    for (const auto& passkey : **passkeys) {
      const auto& credential = passkey.credential_id();
      if (credential.size() != id.size() || !std::equal(credential.begin(), credential.end(), id.begin(),
                                                        [](uint8_t a, char b) { return a == static_cast<uint8_t>(b); }))
        continue;
      switch (passkey.source()) {
        case password_manager::PasskeyCredential::Source::kICloudKeychain: return "applePasswords";
        case password_manager::PasskeyCredential::Source::kTouchId: return "profile";
        default: return "other";
      }
    }
    return nullptr;
  }

  // DEV-1487: whether `field` takes a sign-in: one the app's provider asked
  // about, or one Chromium's password manager parsed as a username or
  // password field.
  bool SignInField(uint64_t page, content::WebContents* contents,
                   content::RenderFrameHost* frame, const autofill::FieldGlobalId& field) const {
    auto ask = asks.find(page);
    if (ask != asks.end() && ask->second.field == field) return true;
    return frame && SignInFields(contents, frame, field.renderer_id).has_value();
  }

  // DEV-1487: the source a row belongs to, for the route's order.
  static arx::SignInSource RouteSourceOf(Kind kind) {
    switch (kind) {
      case Kind::kPasskey: return arx::SignInSource::kPasskeys;
      case Kind::kPassword: return arx::SignInSource::kSaved;
      case Kind::kText: return arx::SignInSource::kTyped;
      case Kind::kListed: return arx::SignInSource::kListed;
      default: return arx::SignInSource::kNone;
    }
  }

  // DEV-1487: a sign-in field's rows without the sources the route turned
  // off, typed-before rows up to its limit, and the sources in its order.
  // Rows of no source (footers, a passkey from another device) keep their
  // place after them.
  static std::vector<Suggestion> Ordered(uint32_t offers, const std::vector<Suggestion>& suggestions) {
    const int limit = arx::TypedLimit(offers);
    std::vector<std::pair<int, Suggestion>> sourced;
    std::vector<Suggestion> rest;
    int typed = 0;
    for (const auto& suggestion : suggestions) {
      const Kind kind = KindOf(suggestion);
      if (kind == Kind::kText) {
        if (offers & arx::kHidesTyped) continue;
        if (limit >= 0 && typed >= limit) continue;
        ++typed;
      }
      if (kind == Kind::kListed && (offers & arx::kHidesListed)) continue;
      const arx::SignInSource source = RouteSourceOf(kind);
      if (source == arx::SignInSource::kNone) {
        rest.push_back(suggestion);
        continue;
      }
      sourced.emplace_back(arx::SourceRank(offers, source), suggestion);
    }
    std::stable_sort(sourced.begin(), sourced.end(),
                     [](const auto& a, const auto& b) { return a.first < b.first; });
    std::vector<Suggestion> ordered;
    ordered.reserve(sourced.size() + rest.size());
    for (auto& [rank, suggestion] : sourced) ordered.push_back(std::move(suggestion));
    // A separator never leads what's left.
    size_t start = 0;
    while (start < rest.size() && !Selectable(rest[start]) && ordered.empty()) ++start;
    ordered.insert(ordered.end(), rest.begin() + start, rest.end());
    return ordered;
  }

  static std::vector<Suggestion> Offered(content::WebContents* contents,
                                         const std::vector<Suggestion>& suggestions,
                                         bool sign_in_field) {
    if (!SignIn(suggestions) && !sign_in_field) return suggestions;
    const uint32_t offers = arx::SignInRouteFor(contents->GetBrowserContext()).suggestions;
    std::vector<Suggestion> kept;
    std::vector<Suggestion> passwords;
    for (const auto& suggestion : Ordered(offers, suggestions)) {
      const Kind kind = KindOf(suggestion);
      const bool password = kind == Kind::kPassword || kind == Kind::kManagePasswords;
      if (password && !(offers & arx::kOffersPasswords)) continue;
      if (kind == Kind::kPasskey && !(offers & arx::kOffersPasskeys)) continue;
      if (kind == Kind::kPasskeyFromAnotherDevice && (offers & arx::kHidesAnotherDevice)) continue;
      if (kind == Kind::kManagePasswords && (offers & arx::kHidesManagePasswords)) continue;
      // An order of the route's own places saved passwords already.
      if (kind == Kind::kPassword && (offers & arx::kPasswordsLast) && !arx::HasOrder(offers)) {
        passwords.push_back(suggestion);
        continue;
      }
      kept.push_back(suggestion);
    }
    if (passwords.empty()) return kept;
    // Below everything else, above the footer that manages them.
    size_t at = kept.size();
    for (size_t i = 0; i < kept.size(); ++i) {
      if (KindOf(kept[i]) == Kind::kManagePasswords) {
        at = i;
        while (at > 0 && !Selectable(kept[at - 1])) --at;
        break;
      }
    }
    kept.insert(kept.begin() + at, passwords.begin(), passwords.end());
    return kept;
  }

  static size_t Count(const std::vector<Suggestion>& suggestions) {
    size_t count = 0;
    for (const auto& suggestion : suggestions)
      if (Selectable(suggestion)) ++count;
    return count;
  }

  // DEV-1487. The field's username and current password, when Chromium's
  // password manager parsed `field` as one of them in `frame`.
  static std::optional<std::pair<autofill::FieldRendererId, autofill::FieldRendererId>>
  SignInFields(content::WebContents*, content::RenderFrameHost* frame,
               autofill::FieldRendererId field) {
    auto* driver = password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(frame);
    auto* manager = driver ? driver->GetPasswordManager() : nullptr;
    auto* cache = manager ? manager->GetPasswordFormCache() : nullptr;
    if (!cache) return std::nullopt;
    const password_manager::PasswordForm* form = cache->GetPasswordForm(driver, field);
    if (!form) return std::nullopt;
    if (field == form->new_password_element_renderer_id ||
        field == form->confirmation_password_element_renderer_id)
      return std::nullopt;
    if (field == form->username_element_renderer_id ||
        field == form->password_element_renderer_id)
      return std::pair(form->username_element_renderer_id, form->password_element_renderer_id);
    return std::nullopt;
  }

  // DEV-1496, DEV-1494: whether `field` is a new-password or confirmation field
  // of a form Chromium's password manager parsed, or a one-time-code field
  // (autocomplete="one-time-code"), of a kind the provider asked about. Fills
  // in the ask's kind and where a fill goes.
  bool ExtraKind(content::WebContents*, content::RenderFrameHost* frame,
                 autofill::FieldRendererId field, const autofill::FormFieldData* data,
                 Ask& ask) const {
    if (provider_kinds & kAsksNewPassword) {
      auto* driver = password_manager::ContentPasswordManagerDriver::GetForRenderFrameHost(frame);
      auto* manager = driver ? driver->GetPasswordManager() : nullptr;
      auto* cache = manager ? manager->GetPasswordFormCache() : nullptr;
      const password_manager::PasswordForm* form = cache ? cache->GetPasswordForm(driver, field) : nullptr;
      if (form && !form->new_password_element_renderer_id.is_null() &&
          (field == form->new_password_element_renderer_id ||
           field == form->confirmation_password_element_renderer_id)) {
        ask.kind = AskKind::kNewPassword;
        ask.username = form->username_element_renderer_id;
        ask.password = form->new_password_element_renderer_id;
        ask.confirmation = form->confirmation_password_element_renderer_id;
        // Chromium's default for an input without maxlength is far above any password.
        constexpr uint64_t kMaximumMeaningfulLength = 4096;
        if (data && data->max_length() > 0 && data->max_length() < kMaximumMeaningfulLength)
          ask.max_length = data->max_length();
        return true;
      }
    }
    if ((provider_kinds & kAsksOneTimeCode) && data && data->parsed_autocomplete() &&
        data->parsed_autocomplete()->field_type == autofill::HtmlFieldType::kOneTimeCode) {
      ask.kind = AskKind::kOneTimeCode;
      ask.password = field;
      return true;
    }
    return false;
  }

  // A new ask for a sign-in field of the page's focused frame, when the
  // provider may be asked about it.
  std::optional<Ask> SignInAsk(uint64_t page, autofill::AutofillManager& manager,
                               const autofill::FieldGlobalId& field_id,
                               const autofill::FormFieldData* field_data) {
    if (!provider) return std::nullopt;
    auto page_found = pages.find(page);
    auto* contents = page_found == pages.end() ? nullptr : page_found->second.get();
    if (!contents || contents->GetBrowserContext()->IsOffTheRecord()) return std::nullopt;
    auto* frame = static_cast<autofill::ContentAutofillDriver&>(manager.driver()).render_frame_host();
    if (!frame || frame != contents->GetFocusedFrame()) return std::nullopt;
    // DEV-1489: an extension that took over the profile's passwords draws its
    // own list below the field; Arx's would cover it. With the key (DEV-1487),
    // the provider is still asked, and the key opens Arx's list on request.
    const bool behind = PasswordsHandedToExtension(contents);
    const uint32_t route = arx::SignInRouteFor(contents->GetBrowserContext()).suggestions;
    if (behind && !(route & arx::kKeyButton)) return std::nullopt;
    // A route that shows nothing of Arx's but its key (the "iCloud Passwords"
    // choice) asks only behind the extension.
    if (!behind && !(route & (arx::kOffersPasswords | arx::kOffersPasskeys | arx::kProviderOnly)))
      return std::nullopt;
    const url::Origin& origin = frame->GetLastCommittedOrigin();
    // DEV-1530: https, or a local development server on loopback over http.
    if (!arx::AsksSignInProviders(origin.scheme(), origin.host(), net::IsLocalhost(origin.GetURL())))
      return std::nullopt;
    Ask ask;
    if (auto roles = SignInFields(contents, frame, field_id.renderer_id)) {
      ask.username = roles->first;
      ask.password = roles->second;
    } else if (!behind && ExtraKind(contents, frame, field_id.renderer_id, field_data, ask)) {
      // DEV-1496, DEV-1494: a new password or a code, for a provider that asked.
    } else {
      return std::nullopt;
    }
    ask.request = next_request++;
    ask.site = origin.host();
    ask.field = field_id;
    ask.document = frame->GetWeakDocumentPtr();
    ask.behind_extension = behind;
    return ask;
  }

  // DEV-1487: whether `field` is a sign-in field of a profile whose route
  // shows only the provider's rows there.
  static bool ProviderOnly(content::WebContents* contents, content::RenderFrameHost* frame,
                           const autofill::FieldGlobalId& field) {
    if (!frame ||
        !(arx::SignInRouteFor(contents->GetBrowserContext()).suggestions & arx::kProviderOnly))
      return false;
    return SignInFields(contents, frame, field.renderer_id).has_value();
  }

  // DEV-1487: how a sign-in field's list is grouped by source. "Always ask"
  // (kSourcesFirst) opens on the sources; Auto (kOtherSourcesBelow) shows
  // passkeys and Apple Passwords as results and the other sources below them.
  static void Group(Showing& session, content::WebContents* contents,
                    content::RenderFrameHost* frame, const autofill::FieldGlobalId& field) {
    session.grouped = false;
    session.inline_sources = 0;
    session.level = Source::kNone;
    session.selected = -1;
    const uint32_t route = arx::SignInRouteFor(contents->GetBrowserContext()).suggestions;
    if (!frame || !(route & (arx::kSourcesFirst | arx::kOtherSourcesBelow)) ||
        !SignInFields(contents, frame, field.renderer_id).has_value())
      return;
    session.grouped = true;
    session.open_passwords = !(route & arx::kHidesOpenPasswords);
    session.inline_sources = InlineSources(route);
  }

  // DEV-1487: the sources a grouped list shows at its top, as results: none
  // when the profile asks which source first (kSourcesFirst), so the list
  // starts with the sources and nothing fills until one is chosen; else the
  // passkeys and Apple Passwords. A field's list and the key's both use it:
  // the key's list once ignored the route and always showed them (Max: "always
  // ask option is ignored when extension is enabled").
  static uint32_t InlineSources(uint32_t route) {
    if (route & arx::kSourcesFirst) return 0;
    return (1u << static_cast<int>(Source::kPasskeys)) |
           (1u << static_cast<int>(Source::kApplePasswords));
  }

  static std::vector<Suggestion> WithoutProviderRows(std::vector<Suggestion> suggestions) {
    std::erase_if(suggestions, [](const Suggestion& s) { return ProviderRow(s).has_value(); });
    return suggestions;
  }

  // A list with the provider's current rows for `field`, right below the
  // passkeys at its top: above Chromium's saved passwords, its text typed
  // before and every other row of its own (Max, DEV-1487). A passkey stays
  // first, as Chromium and Safari list it: it's the sign-in the page asked for.
  // Rows the provider marked first (the pairing row) go above the passkeys.
  std::vector<Suggestion> Merged(uint64_t page, const autofill::FieldGlobalId& field,
                                 std::vector<Suggestion> suggestions) const {
    suggestions = WithoutProviderRows(std::move(suggestions));
    auto found = asks.find(page);
    if (found == asks.end() || found->second.field != field || found->second.rows.empty())
      return suggestions;
    const auto& all = found->second.rows;
    const size_t first = std::min(found->second.first, all.size());
    suggestions.insert(suggestions.begin(), all.begin(), all.begin() + first);
    size_t at = first;
    auto contents = pages.find(page);
    const uint32_t offers = contents == pages.end() || !contents->second
                                ? 0
                                : arx::SignInRouteFor(contents->second->GetBrowserContext()).suggestions;
    if (arx::HasOrder(offers)) {
      // DEV-1487: where Apple Passwords is in the route's order, among the
      // sources' rows.
      const int rank = arx::SourceRank(offers, arx::SignInSource::kApplePasswords);
      while (at < suggestions.size()) {
        const arx::SignInSource source = RouteSourceOf(KindOf(suggestions[at]));
        if (source == arx::SignInSource::kNone || arx::SourceRank(offers, source) > rank) break;
        ++at;
      }
    } else {
      while (at < suggestions.size() && KindOf(suggestions[at]) == Kind::kPasskey) ++at;
    }
    suggestions.insert(suggestions.begin() + at, all.begin() + first, all.end());
    return suggestions;
  }

  // The provider's rows alone, for a field Chromium has nothing for. Native
  // keeps the keys as for Chromium's lists; no delegate hears of it.
  void ShowOwn(uint64_t page) {
    auto found = asks.find(page);
    auto page_found = pages.find(page);
    auto* contents = page_found == pages.end() ? nullptr : page_found->second.get();
    auto* frame = found == asks.end() ? nullptr : found->second.document.AsRenderFrameHostIfValid();
    if (!contents || !frame || contents->GetFocusedFrame() != frame) return;
    const Ask& ask = found->second;
    const SessionId id = SessionId::FromUnsafeValue(next_own_session++);
    Showing& session = sessions[page];
    session.id = id;
    session.suggestions = ask.rows;
    session.product = FillingProduct::kPassword;
    session.field = ask.field;
    session.bounds = ask.bounds;
    session.rtl = ask.rtl;
    session.document = ask.document;
    session.shown = true;
    session.own = true;
    Group(session, contents, frame, ask.field);
    session.keys_frame = frame->GetGlobalId();
    session.keys = base::BindRepeating(
        [](uint64_t page, uint32_t id, const input::NativeWebKeyboardEvent& event) {
          return Self().Key(page, id, event);
        }, page, id.value());
    frame->GetRenderWidgetHost()->AddKeyPressEventCallback(session.keys);
    Notify(page, /*fresh=*/true);
  }

  // The provider's rows alone go once another field asks or takes focus: the
  // hide Chromium sends then is one they ignore.
  void EndOwnElsewhere(uint64_t page, const autofill::FieldGlobalId& field) {
    auto found = sessions.find(page);
    if (found != sessions.end() && found->second.own && found->second.field != field)
      End(page, SuggestionHidingReason::kFocusChanged, nullptr);
  }

  void Picked(uint64_t page, uint32_t row) {
    auto found = asks.find(page);
    if (found == asks.end()) return;
    base::DictValue body;
    body.Set("type", "picked");
    body.Set("row", static_cast<int>(row));
    PostProvider(page, found->second.request, std::move(body));
  }

  // After the current task, never inside Chromium's own handling.
  void PostProvider(uint64_t page, uint64_t request, base::DictValue body) {
    std::string json;
    if (!base::JSONWriter::Write(base::Value(std::move(body)), &json)) return;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, uint64_t request, std::string json) {
          auto& self = Self();
          if (self.provider)
            self.provider(self.provider_context, page, request,
                          reinterpret_cast<const uint8_t*>(json.data()), json.size());
        }, page, request, std::move(json)));
  }

  content::RenderFrameHost* MainFrame(uint64_t page) {
    auto found = pages.find(page);
    auto* contents = found == pages.end() ? nullptr : found->second.get();
    return contents ? contents->GetPrimaryMainFrame() : nullptr;
  }

  void Present(uint64_t page, SessionId id, autofill::FieldGlobalId expected) {
    auto found = sessions.find(page);
    if (found == sessions.end() || found->second.id != id || found->second.shown) return;
    auto& session = found->second;
    auto* frame = session.document.AsRenderFrameHostIfValid();
    auto page_found = pages.find(page);
    auto* contents = page_found == pages.end() ? nullptr : page_found->second.get();
    // A list Arx's key opened was for the field the engine kept; the click
    // may have taken the page's focus for a moment (DEV-1487).
    const bool focused = session.from_key || (contents && contents->GetFocusedFrame() == frame);
    if (!session.delegate || !frame || !contents || !focused ||
        (expected && session.delegate->GetQueriedFieldId() != expected)) {
      sessions.erase(found);
      TellHidden(page, nullptr, "notFocused");
      return;
    }
    session.shown = true;
    session.keys_frame = frame->GetGlobalId();
    session.keys = base::BindRepeating(
        [](uint64_t page, uint32_t id, const input::NativeWebKeyboardEvent& event) {
          return Self().Key(page, id, event);
        }, page, id.value());
    frame->GetRenderWidgetHost()->AddKeyPressEventCallback(session.keys);
    session.delegate->OnSuggestionsShown(WithoutProviderRows(session.suggestions), {});
    // The delegate may have hidden them while it was told.
    if (sessions.contains(page) && sessions.at(page).id == id) Notify(page, /*fresh=*/true);
  }

  // Arrows move the selection, Return fills the selected suggestion, Escape
  // closes. Everything else, and anything with a modifier, reaches the page.
  bool Key(uint64_t page, uint32_t id, const input::NativeWebKeyboardEvent& event) {
    auto found = sessions.find(page);
    if (found == sessions.end() || found->second.id.value() != id) return false;
    if (event.GetType() != blink::WebInputEvent::Type::kRawKeyDown) return false;
    constexpr int kModifiers = blink::WebInputEvent::kShiftKey | blink::WebInputEvent::kControlKey |
        blink::WebInputEvent::kAltKey | blink::WebInputEvent::kMetaKey;
    if (event.GetModifiers() & kModifiers) return false;
    auto& session = found->second;
    switch (event.windows_key_code) {
      case ui::VKEY_DOWN:
      case ui::VKEY_UP: {
        // Up and Down skip the header back from a source: Left and Escape go back.
        auto rows = Rows(session);
        std::erase(rows, kBackRow);
        if (rows.empty()) return true;
        const int count = static_cast<int>(rows.size());
        const int step = event.windows_key_code == ui::VKEY_DOWN ? 1 : -1;
        const auto at = std::find(rows.begin(), rows.end(), session.selected);
        const int position = at == rows.end()
            ? (step > 0 ? 0 : count - 1)
            : (static_cast<int>(at - rows.begin()) + step + count) % count;
        session.selected = rows[position];
        Notify(page);
        return true;
      }
      // DEV-1487, a list grouped by source: Right opens the highlighted source,
      // and Left goes back from inside one. Otherwise they move the caret.
      case ui::VKEY_RIGHT:
        if (!session.grouped || !IsSourceRow(session.selected)) return false;
        Navigate(page, session.selected);
        return true;
      case ui::VKEY_LEFT:
        // Inside a source the list takes Left; elsewhere it moves the caret.
        if (!session.grouped || session.level == Source::kNone) return false;
        Navigate(page, kBackRow);
        return true;
      case ui::VKEY_RETURN: {
        if (session.selected < 0) return false;
        // Never inside Chromium's key handling.
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
            [](uint64_t page, uint64_t token, int index) {
              Self().Accept(page, token, static_cast<uint32_t>(index));
            }, page, session.token, session.selected));
        return true;
      }
      case ui::VKEY_ESCAPE:
        // Inside a source, Escape goes back to the sources first.
        if (session.grouped && session.level != Source::kNone) {
          Navigate(page, kBackRow);
          return true;
        }
        base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
            [](uint64_t page, uint64_t token) { Self().Dismiss(page, token); }, page,
            session.token));
        return true;
      default:
        return false;
    }
  }

  static void ReleaseKeys(Showing& session) {
    if (!session.keys) return;
    if (auto* frame = content::RenderFrameHost::FromID(session.keys_frame))
      frame->GetRenderWidgetHost()->RemoveKeyPressEventCallback(session.keys);
    session.keys.Reset();
  }

  void Authenticated(uint64_t token, bool success) {
    auto found = pending.find(token);
    if (found == pending.end()) return;
    Pending fill = std::move(found->second);
    pending.erase(found);
    fill.context = nil;
    auto* main = MainFrame(fill.page);
    // A navigation, another document or a closed page while asking: nothing fills.
    // Chrome's password delegate fills its latest queried field, whatever IDs
    // it is given: a page that moved the query meanwhile gets nothing.
    if (!success || !fill.delegate || !main || fill.main.AsRenderFrameHostIfValid() != main ||
        !fill.document.AsRenderFrameHostIfValid() ||
        fill.delegate->GetQueriedFieldId() != fill.field)
      return;
    fill.delegate->DidAcceptSuggestion(*fill.suggestion, fill.metadata, fill.form, fill.field);
  }

  // fresh: a new list, under a new token; otherwise only the selection moved.
  void Notify(uint64_t page, bool fresh = false) {
    auto found = sessions.find(page);
    if (found == sessions.end()) return;
    auto& session = found->second;
    if (fresh || !session.token) {
      session.token = next_token++;
      session.shown_at = base::TimeTicks::Now();
    }
    // A source whose rows went with an update shows the sources again.
    if (session.grouped && session.level != Source::kNone && CountOf(session, session.level) == 0)
      session.level = Source::kNone;
    if (session.selected >= 0 && !Visible(session, session.selected)) session.selected = -1;
    base::ListValue items;
    for (const int row : Rows(session)) {
      if (row == kOpenPasswordsRow) {
        base::DictValue item;
        item.Set("index", row);
        item.Set("kind", "openPasswords");
        item.Set("title", "");
        items.Append(std::move(item));
        continue;
      }
      if (row >= kSourceRowBase) {
        const Source source = row == kBackRow ? session.level : static_cast<Source>(row - kSourceRowBase);
        base::DictValue item;
        item.Set("index", row);
        item.Set("kind", row == kBackRow ? "back" : "source");
        item.Set("title", "");
        item.Set("source", SourceName(source));
        item.Set("count", static_cast<int>(CountOf(session, source)));
        items.Append(std::move(item));
        continue;
      }
      const size_t index = static_cast<size_t>(row);
      const Suggestion& suggestion = session.suggestions[index];
      const Kind kind = KindOf(suggestion);
      base::DictValue item;
      item.Set("index", static_cast<int>(index));
      item.Set("kind", KindName(kind));
      item.Set("title", Bounded(suggestion.main_text.value));
      // A password from another subdomain names its site here, not in its
      // labels, which hold only the masked password.
      if (kind == Kind::kPassword && !suggestion.additional_label.empty() &&
          !Masked(suggestion.additional_label)) {
        item.Set("subtitle", Bounded(suggestion.additional_label));
      }
      for (const auto& row : suggestion.labels) {
        if (item.Find("subtitle")) break;
        if (row.empty() || row[0].value.empty() || (kind == Kind::kPassword && Masked(row[0].value)))
          continue;
        item.Set("subtitle", Bounded(row[0].value));
      }
      // DEV-1487: where a passkey is kept, so the app draws its store's
      // icon: Apple Passwords (iCloud Keychain) or the profile's own.
      if (kind == Kind::kPasskey) {
        if (const char* store = PasskeyStore(session, suggestion)) item.Set("store", store);
      }
      items.Append(std::move(item));
    }
    base::DictValue body;
    body.Set("state", "shown");
    body.Set("product", ProductName(session.product));
    body.Set("x", session.bounds.x());
    body.Set("y", session.bounds.y());
    body.Set("width", session.bounds.width());
    body.Set("height", session.bounds.height());
    body.Set("rtl", session.rtl);
    body.Set("selected", session.selected);
    body.Set("grouped", session.grouped);
    if (session.another_device_withheld) body.Set("withheld", "anotherDevice");
    // DEV-1487: a list from Arx's key stays below its field, over the
    // extension's, wherever the field is.
    body.Set("below", session.from_key);
    body.Set("items", std::move(items));
    told[page] = session.token;
    Post(page, session.token, std::move(body));
  }

  void Post(uint64_t page, uint64_t id, base::DictValue body) {
    std::string json;
    base::JSONWriter::Write(base::Value(std::move(body)), &json);
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
        [](uint64_t page, uint64_t id, std::string json) {
          auto changed = Self().changed;
          if (!changed) return;
          changed(page, id, reinterpret_cast<const uint8_t*>(json.data()), json.size());
        }, page, id, std::move(json)));
  }
};

Embedder& Embedder::Self() {
  static base::NoDestructor<Embedder> embedder;
  return *embedder;
}

PageWatch::PageWatch(content::WebContents* contents, uint64_t page)
    : content::WebContentsObserver(contents), page_(page) {
  // DEV-1487: every frame's AutofillManager, those already there included.
  if (auto* client = autofill::ContentAutofillClient::FromWebContents(contents)) {
    managers_.Observe(client, autofill::ScopedAutofillManagersObservation::
                                  InitializationPolicy::kObservePreexistingManagers);
  }
  // A zoom moves the field under the suggestions.
  if (auto* zoom = content::HostZoomMap::GetForWebContents(contents)) {
    zoom_ = zoom->AddZoomLevelChangedCallback(base::BindRepeating(
        [](uint64_t page, const content::HostZoomMap::ZoomLevelChange&) {
          Embedder::Self().End(page, SuggestionHidingReason::kContentAreaMoved, nullptr);
        }, page));
  }
}

void PageWatch::OnBeforeAskForValuesToFill(autofill::AutofillManager& manager,
                                           autofill::FormGlobalId,
                                           autofill::FieldGlobalId field,
                                           const autofill::FormData& form_data) {
  Embedder::Self().AskForSignIn(page_, manager, field, form_data);
}

void PageWatch::OnAfterFocusOnFormField(autofill::AutofillManager& manager,
                                        autofill::FormGlobalId,
                                        autofill::FieldGlobalId field) {
  Embedder::Self().FocusedSignIn(page_, manager, field);
}

void PageWatch::FrameSizeChanged(content::RenderFrameHost* frame, const gfx::Size&) {
  if (frame && frame->IsInPrimaryMainFrame())
    Embedder::Self().End(page_, SuggestionHidingReason::kContentAreaMoved, nullptr);
}

void PageWatch::OnVisibilityChanged(content::Visibility visibility) {
  if (visibility == content::Visibility::HIDDEN)
    Embedder::Self().End(page_, SuggestionHidingReason::kTabGone, nullptr);
}

// Focus left the page, for the command bar or another pane: as Chrome's popup.
void PageWatch::OnWebContentsLostFocus(content::RenderWidgetHost*) {
  Embedder::Self().EndSoon(page_, SuggestionHidingReason::kFocusChanged);
}

// DEV-1487: the page has focus back, as after the pairing sheet: a refresh
// waiting for it asks Chromium again.
void PageWatch::OnWebContentsFocused(content::RenderWidgetHost*) {
  Embedder::Self().PageFocused(page_);
}

// The page moved focus to another element (not a window losing focus to the
// Touch ID prompt): a fill waiting for the device owner would land elsewhere.
void PageWatch::OnFocusChangedInPage(const content::FocusedNodeDetails&) {
  Embedder::Self().CancelPending(page_);
}

// Checked after the current task: a deleted frame's document pointer is
// invalid only once Chromium finishes deleting it.
void PageWatch::RenderFrameDeleted(content::RenderFrameHost*) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(FROM_HERE, base::BindOnce(
      [](uint64_t page) { Embedder::Self().FrameChanged(page); }, page_));
}

void PageWatch::RenderFrameHostStateChanged(content::RenderFrameHost*,
                                            content::RenderFrameHost::LifecycleState,
                                            content::RenderFrameHost::LifecycleState) {
  Embedder::Self().FrameChanged(page_);
}

void PageWatch::DidFinishNavigation(content::NavigationHandle* navigation) {
  if (navigation->HasCommitted() && !navigation->IsSameDocument())
    Embedder::Self().FrameChanged(page_);
}

void PageWatch::PrimaryPageChanged(content::Page&) {
  Embedder::Self().CancelPending(page_);
  Embedder::Self().asks.erase(page_);
  Embedder::Self().End(page_, SuggestionHidingReason::kStaleData, nullptr);
}

void PageWatch::WebContentsDestroyed() {
  Embedder::Self().End(page_, SuggestionHidingReason::kTabGone, nullptr);
}
}  // namespace

void StartAutofill(AutofillSuggestionsChanged changed) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  Embedder::Self().changed = changed;
  ChromeAutofillClient::SetEmbedderSuggestions(&Embedder::Self());
}

void StopAutofill() {
  ChromeAutofillClient::SetEmbedderSuggestions(nullptr);
  Embedder::Self().Stop();
}

void AttachAutofillPage(content::WebContents* contents, uint64_t page) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  if (!contents || contents->GetBrowserContext()->IsOffTheRecord()) return;
  auto& embedder = Embedder::Self();
  embedder.pages[page] = contents->GetWeakPtr();
  embedder.watches[page] = std::make_unique<PageWatch>(contents, page);
}

void ForgetAutofillPage(uint64_t page) {
  Embedder::Self().Forget(page);
}

bool AcceptAutofillSuggestion(uint64_t page, uint64_t session, uint32_t index) {
  DCHECK_CURRENTLY_ON(content::BrowserThread::UI);
  return Embedder::Self().Accept(page, session, index);
}

void SelectAutofillSuggestion(uint64_t page, uint64_t session, int32_t index) {
  Embedder::Self().Select(page, session, index);
}

void DismissAutofillSuggestions(uint64_t page, uint64_t session) {
  Embedder::Self().Dismiss(page, session);
}

void ApplyAutofillProducts(PrefService* prefs) {
  if (!prefs) return;
  const auto& embedder = Embedder::Self();
  auto set = [prefs](const char* name, bool value) {
    if (prefs->GetBoolean(name) != value) prefs->SetBoolean(name, value);
  };
  set(autofill::prefs::kAutofillProfileEnabled, embedder.addresses);
  set(autofill::prefs::kAutofillCreditCardEnabled, embedder.cards);
  set(autofill::prefs::kAutofillPaymentMethodsMandatoryReauth, false);
}

void SetAutofillProducts(bool addresses, bool cards) {
  auto& embedder = Embedder::Self();
  embedder.addresses = addresses;
  embedder.cards = cards;
  for (const auto& [page, weak] : embedder.pages) {
    auto* contents = weak.get();
    if (!contents || contents->GetBrowserContext()->IsOffTheRecord()) continue;
    ApplyAutofillProducts(Profile::FromBrowserContext(contents->GetBrowserContext())->GetPrefs());
  }
}

void SetAutofillAuthentication(ArxAutofillAuthentication mode, const char* password_reason,
                               const char* card_reason) {
  auto& embedder = Embedder::Self();
  // Without a reason a fill that needs the device owner is refused.
  embedder.password_reason = Reason(password_reason).value_or(std::string());
  embedder.card_reason = Reason(card_reason).value_or(std::string());
  switch (mode) {
    case ARX_AUTOFILL_ASK_DEVICE_OWNER:
    case ARX_AUTOFILL_FILL_PASSWORDS_WITHOUT_ASKING:
    case ARX_AUTOFILL_REFUSE_AUTHENTICATED_FILLS:
      Embedder::Self().authentication = mode;
      return;
  }
  Embedder::Self().authentication = ARX_AUTOFILL_ASK_DEVICE_OWNER;
}
}  // namespace arx

// DEV-1487 (the Apple Passwords experiment): outside the ABI table, so the app
// looks them up and runs on engines built before them, where its provider is
// never asked. Main thread.

// The app's sign-in provider; NULL stops. The handler gets JSON after the
// engine's own task, under a request number: {"type":"ask","site","field":
// "username"|"password","typed"?} for a sign-in field the person clicked or
// typed in, {"type":"focused","site"} when a sign-in form's password field
// took focus (no rows are shown for it; the provider may only fill), and
// {"type":"picked","row"} for a provider row they chose.
extern "C" __attribute__((visibility("default")))
void ArxEngineSetSignInProvider(arx::SignInProviderHandler handler, void* context) {
  CHECK([NSThread isMainThread]);
  auto& embedder = arx::Embedder::Self();
  embedder.provider = handler;
  embedder.provider_context = handler ? context : nullptr;
  embedder.asks.clear();
}

// DEV-1496, DEV-1494: the field kinds beyond a sign-in's the provider asks to
// hear about, as bits: 1 a new password (and its confirmation) of a form
// Chromium's password manager parsed, 2 a field marked
// autocomplete="one-time-code". Their asks say "field":"newPassword" (with
// "maxLength" when the page set one) or "oneTimeCode", never what the field
// holds. 0, as before the call, asks about sign-in fields only. Apple
// Passwords experiment builds set it; nothing else does.
extern "C" __attribute__((visibility("default")))
void ArxEngineSetSignInProviderKinds(uint32_t kinds) {
  CHECK([NSThread isMainThread]);
  auto& embedder = arx::Embedder::Self();
  embedder.provider_kinds = kinds & (arx::kAsksNewPassword | arx::kAsksOneTimeCode);
  embedder.asks.clear();
}

// The provider's rows for a request, as a JSON array of {"id","title",
// "subtitle"?,"first"?}: account names, or one row to pair. Rows with "first"
// true, leading the array, go at the very top of a list, above the passkeys. Again for the same request
// replaces them; an empty array takes them away. False for a request that's
// no longer current or malformed rows.
extern "C" __attribute__((visibility("default")))
bool ArxEngineAnswerSignIn(uint64_t page, uint64_t request, const uint8_t* json, size_t size) {
  CHECK([NSThread isMainThread]);
  constexpr size_t kMaximumAnswerBytes = 64 * 1024;
  if ((!json && size) || size > kMaximumAnswerBytes) return false;
  auto& embedder = arx::Embedder::Self();
  auto ask = embedder.asks.find(page);
  if (ask == embedder.asks.end() || ask->second.request != request) return false;
  auto parsed = base::JSONReader::Read(
      std::string_view(reinterpret_cast<const char*>(json), size), base::JSON_PARSE_RFC);
  if (!parsed || !parsed->is_list()) return false;
  std::vector<autofill::Suggestion> rows;
  // Rows marked "first" lead the answer and go at the very top of a list.
  size_t first = 0;
  for (const auto& item : parsed->GetList()) {
    if (rows.size() >= arx::kMaximumItems) break;
    const auto* dict = item.GetIfDict();
    const auto id = dict ? dict->FindInt("id") : std::nullopt;
    const std::string* title = dict ? dict->FindString("title") : nullptr;
    if (!id || *id < 0 || !title || title->empty()) return false;
    // An acceptable type: Chromium's kTitle never is (Suggestion::IsAcceptable), and the engine
    // counts and sends only acceptable rows, so the app never got these. Chromium never sees
    // them either way: Suggestions() leaves them out, and Accept hands them to the app.
    autofill::Suggestion row(base::UTF8ToUTF16(*title), autofill::SuggestionType::kAutocompleteEntry);
    row.acceptability = autofill::Suggestion::Acceptability::kSelectableAndAcceptable;
    row.payload = autofill::Suggestion::Guid(std::string(arx::kProviderRowPrefix) +
                                             base::NumberToString(*id));
    if (const std::string* subtitle = dict->FindString("subtitle"); subtitle && !subtitle->empty())
      row.labels = {{autofill::Suggestion::Text(base::UTF8ToUTF16(*subtitle))}};
    if (dict->FindBool("first").value_or(false) && first == rows.size()) ++first;
    rows.push_back(std::move(row));
  }
  embedder.Answer(page, request, std::move(rows), first);
  return true;
}

// Fills an account for a request through Chromium's password manager, into
// the form's username and password fields; an empty one is left alone. For a
// new-password request the password goes into the new password and its
// confirmation; for a one-time-code request, `password` is the code and goes
// into the code field. The
// password is copied once, for that fill, and the copy cleared. False when
// the request is no longer current, or the field's document, host or focus
// moved on.
// DEV-1487: Arx's key for the request's field was clicked; its list opens
// below the field, over the extension's. False when the request isn't the
// page's current one or the field lost focus.
extern "C" __attribute__((visibility("default")))
bool ArxEngineOpenSignInList(uint64_t page, uint64_t request) {
  CHECK([NSThread isMainThread]);
  return arx::Embedder::Self().OpenFromKey(page, request);
}

// DEV-1487: Chromium asks again for the request's field, so the list comes
// back whole once the provider has more for it (after pairing). False when
// the request isn't current.
extern "C" __attribute__((visibility("default")))
bool ArxEngineRefreshSignIn(uint64_t page, uint64_t request) {
  CHECK([NSThread isMainThread]);
  return arx::Embedder::Self().RefreshSignIn(page, request);
}

extern "C" __attribute__((visibility("default")))
bool ArxEngineFillSignIn(uint64_t page, uint64_t request, const uint8_t* username,
                         size_t username_size, const uint8_t* password, size_t password_size) {
  CHECK([NSThread isMainThread]);
  constexpr size_t kMaximumCredentialBytes = 4096;
  if ((!username && username_size) || (!password && password_size) ||
      username_size > kMaximumCredentialBytes ||
      password_size > kMaximumCredentialBytes)
    return false;
  std::u16string account = username_size ? base::UTF8ToUTF16(std::string_view(
                                               reinterpret_cast<const char*>(username), username_size))
                                         : std::u16string();
  std::u16string secret = password_size ? base::UTF8ToUTF16(std::string_view(
                                              reinterpret_cast<const char*>(password), password_size))
                                        : std::u16string();
  const bool filled = arx::Embedder::Self().FillSignIn(page, request, account, secret);
  std::fill(secret.begin(), secret.end(), u'\0');
  return filled;
}
