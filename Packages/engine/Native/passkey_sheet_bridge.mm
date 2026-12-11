#include "chrome/browser/arx/passkey_sheet_bridge.h"

#import <Foundation/Foundation.h>

#include <cstring>
#include <map>
#include <memory>
#include <sstream>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>
#include <vector>

#include "base/functional/bind.h"
#include "base/json/json_writer.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/no_destructor.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/values.h"
#include "chrome/browser/arx/engine_bridge.h"
#include "chrome/browser/arx/passkey_sheet_hooks.h"
#include "chrome/browser/arx/sign_in_sources.h"
#include "chrome/browser/ui/webauthn/authenticator_request_dialog_view_controller.h"  // nogncheck
#include "chrome/browser/ui/webauthn/authenticator_request_sheet_model.h"  // nogncheck
#include "chrome/browser/ui/webauthn/sheet_models.h"  // nogncheck
#include "chrome/browser/webauthn/authenticator_request_dialog_model.h"  // nogncheck
#include "content/public/browser/web_contents.h"
#include "device/fido/public/fido_transport_protocol.h"
#include "device/fido/public/fido_types.h"

namespace arx {
namespace {

using Model = AuthenticatorRequestDialogModel;
using Step = AuthenticatorRequestDialogModel::Step;
using Mechanism = AuthenticatorRequestDialogModel::Mechanism;

// At most this many routes and accounts reach the app.
constexpr size_t kMaximumItems = 64;

struct Handler {
  ArxPasskeySheetHandler function = nullptr;
  void* context = nullptr;
};

Handler& CurrentHandler() {
  // Trivially destructible, so a plain function-local static.
  static Handler handler;
  return handler;
}

void Notify(uint64_t page, uint64_t token, bool open) {
  const Handler handler = CurrentHandler();
  if (handler.function) handler.function(handler.context, page, token, open);
}

void PostNotify(uint64_t page, uint64_t token, bool open) {
  base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
      FROM_HERE, base::BindOnce(&Notify, page, token, open));
}

// A step Arx draws as text and buttons only (the GPM steps, which Helium never
// reaches, and Touch ID for Chrome's own profile authenticator).
class TextOnlySheetModel final : public AuthenticatorSheetModelBase {
 public:
  using AuthenticatorSheetModelBase::AuthenticatorSheetModelBase;

 private:
  std::u16string GetStepTitle() const override { return std::u16string(); }
  std::u16string GetStepDescription() const override { return std::u16string(); }
};

// Chrome's sheet model for the model's current step: the same titles, texts,
// errors and buttons as Chrome's dialog (sheet_view_factory.cc), without views.
std::unique_ptr<AuthenticatorRequestSheetModel> SheetModelFor(Model* model) {
  using Pin = AuthenticatorClientPinEntrySheetModel;
  switch (model->step()) {
    case Step::kMechanismSelection:
      if (model->request_type == device::FidoRequestType::kGetAssertion)
        return std::make_unique<AuthenticatorMultiSourcePickerSheetModel>(model);
      return std::make_unique<AuthenticatorMechanismSelectorSheetModel>(model);
    case Step::kUsbInsertAndActivate:
      return std::make_unique<AuthenticatorInsertAndActivateUsbSheetModel>(model);
    case Step::kErrorNoAvailableTransports:
      return std::make_unique<AuthenticatorNoAvailableTransportsErrorModel>(model);
    case Step::kErrorNoPasskeys:
      return std::make_unique<AuthenticatorNoPasskeysErrorModel>(model);
    case Step::kErrorGpmDisabled:
      return std::make_unique<AuthenticatorGpmDisabledErrorModel>(model);
    case Step::kTimedOut:
      return std::make_unique<AuthenticatorTimeoutErrorModel>(model);
    case Step::kKeyNotRegistered:
      return std::make_unique<AuthenticatorNotRegisteredErrorModel>(model);
    case Step::kKeyAlreadyRegistered:
      return std::make_unique<AuthenticatorAlreadyRegisteredErrorModel>(model);
    case Step::kMissingCapability:
      return AuthenticatorGenericErrorSheetModel::ForMissingCapability(model);
    case Step::kStorageFull:
      return AuthenticatorGenericErrorSheetModel::ForStorageFull(model);
    case Step::kErrorInternalUnrecognized:
      return std::make_unique<AuthenticatorInternalUnrecognizedErrorSheetModel>(model);
    case Step::kBlePowerOnAutomatic:
      return std::make_unique<AuthenticatorBlePowerOnAutomaticSheetModel>(model);
    case Step::kBlePowerOnManual:
      return std::make_unique<AuthenticatorBlePowerOnManualSheetModel>(model);
    case Step::kBlePermissionMac:
      return std::make_unique<AuthenticatorBlePermissionMacSheetModel>(model);
    case Step::kOffTheRecordInterstitial:
      return std::make_unique<AuthenticatorOffTheRecordInterstitialSheetModel>(model);
    case Step::kCableV2QRCode:
      return std::make_unique<AuthenticatorHybridAndSecurityKeySheetModel>(model);
    case Step::kCableV2Connecting:
      return std::make_unique<AuthenticatorConnectingSheetModel>(model);
    case Step::kCableV2Connected:
      return std::make_unique<AuthenticatorConnectedSheetModel>(model);
    case Step::kCableV2Error:
      return std::make_unique<AuthenticatorCableErrorSheetModel>(model);
    case Step::kClientPinChange:
      return std::make_unique<Pin>(model, Pin::Mode::kPinChange, model->pin_error);
    case Step::kClientPinEntry:
      return std::make_unique<Pin>(model, Pin::Mode::kPinEntry, model->pin_error);
    case Step::kClientPinSetup:
      return std::make_unique<Pin>(model, Pin::Mode::kPinSetup, model->pin_error);
    case Step::kClientPinTapAgain:
      return std::make_unique<AuthenticatorClientPinTapAgainSheetModel>(model);
    case Step::kClientPinErrorSoftBlock:
      return AuthenticatorGenericErrorSheetModel::ForClientPinErrorSoftBlock(model);
    case Step::kClientPinErrorHardBlock:
      return AuthenticatorGenericErrorSheetModel::ForClientPinErrorHardBlock(model);
    case Step::kClientPinErrorAuthenticatorRemoved:
      return AuthenticatorGenericErrorSheetModel::ForClientPinErrorAuthenticatorRemoved(model);
    case Step::kInlineBioEnrollment:
      return std::make_unique<AuthenticatorBioEnrollmentSheetModel>(model);
    case Step::kRetryInternalUserVerification:
      return std::make_unique<AuthenticatorRetryUvSheetModel>(model);
    case Step::kResidentCredentialConfirmation:
      // Chrome names this model a "View".
      return std::make_unique<AuthenticatorResidentCredentialConfirmationSheetView>(model);
    case Step::kSelectAccount:
      return std::make_unique<AuthenticatorSelectAccountSheetModel>(
          model, AuthenticatorSelectAccountSheetModel::kPostUserVerification);
    case Step::kPreSelectAccount:
      return std::make_unique<AuthenticatorSelectAccountSheetModel>(
          model, AuthenticatorSelectAccountSheetModel::kPreUserVerification);
    case Step::kSelectPriorityMechanism:
      return std::make_unique<AuthenticatorPriorityMechanismSheetModel>(model);
    case Step::kChromeProfileCreatePasskey:
      return std::make_unique<AuthenticatorChromeProfileCreatePasskeySheetModel>(model);
    default:
      return std::make_unique<TextOnlySheetModel>(model);
  }
}

// What the app draws for the step: a list of routes, one route to confirm, a
// list of accounts, the phone's QR code, a PIN, or text with buttons.
const char* StepKind(Step step) {
  switch (step) {
    case Step::kMechanismSelection: return "mechanisms";
    case Step::kSelectPriorityMechanism: return "priority";
    case Step::kSelectAccount:
    case Step::kPreSelectAccount: return "accounts";
    case Step::kCableV2QRCode: return "phone";
    case Step::kClientPinChange:
    case Step::kClientPinEntry:
    case Step::kClientPinSetup: return "pin";
    default: return "message";
  }
}

const char* SourceKind(device::AuthenticatorType source) {
  switch (source) {
    case device::AuthenticatorType::kICloudKeychain: return "applePasswords";
    case device::AuthenticatorType::kPhone: return "phone";
    case device::AuthenticatorType::kTouchID: return "thisDevice";
    default: return "other";
  }
}

const char* TransportKind(device::FidoTransportProtocol transport) {
  switch (transport) {
    case device::FidoTransportProtocol::kUsbHumanInterfaceDevice:
    case device::FidoTransportProtocol::kNearFieldCommunication:
    case device::FidoTransportProtocol::kBluetoothLowEnergy:
    case device::FidoTransportProtocol::kSmartCard: return "securityKey";
    case device::FidoTransportProtocol::kHybrid: return "phone";
    case device::FidoTransportProtocol::kInternal: return "thisDevice";
    default: return "other";
  }
}

// The kind of route a mechanism is, for the app's icon and the setting.
const char* MechanismKind(const Mechanism& mechanism) {
  return std::visit(
      [](const auto& type) -> const char* {
        using Type = std::decay_t<decltype(type)>;
        if constexpr (std::is_same_v<Type, Mechanism::Credential>) {
          return SourceKind(type->source);
        } else if constexpr (std::is_same_v<Type, Mechanism::Password>) {
          return "password";
        } else if constexpr (std::is_same_v<Type, Mechanism::Transport>) {
          return TransportKind(type.value());
        } else if constexpr (std::is_same_v<Type, Mechanism::Hybrid>) {
          return "phone";
        } else if constexpr (std::is_same_v<Type, Mechanism::ICloudKeychain>) {
          return "applePasswords";
        } else {
          return "other";
        }
      },
      mechanism.type);
}

void ForgetSheet(uint64_t page, uint64_t token);

// One page's passkey sheet: Chrome's view controller for the request, owned by
// its AuthenticatorRequestDialogModel from the first step with a dialog until
// a step without one. It draws nothing; it tells the app what to draw.
class PasskeySheet final : public AuthenticatorRequestDialogViewController,
                           public AuthenticatorRequestDialogModel::Observer {
 public:
  PasskeySheet(uint64_t page, uint64_t token, Model* model)
      : page_(page), token_(token), model_(model) {
    model_->observers.AddObserver(this);
    Rebuild();
  }

  ~PasskeySheet() override {
    sheet_.reset();
    if (model_) model_->observers.RemoveObserver(this);
    ForgetSheet(page_, token_);
  }

  uint64_t token() const { return token_; }
  uint64_t revision() const { return revision_; }
  Model* model() const { return model_; }
  AuthenticatorRequestSheetModel* sheet() const { return sheet_.get(); }

  // AuthenticatorRequestDialogModel::Observer:
  void OnStepTransition() override {
    // A step without a sheet resets this controller right after.
    if (!model_ || model_->should_dialog_be_closed()) return;
    Rebuild();
  }
  void OnSheetModelChanged() override { Changed(); }
  void OnButtonsStateChanged() override { Changed(); }
  void OnBluetoothPoweredStateChanged() override { Changed(); }
  void OnModelDestroyed(AuthenticatorRequestDialogModel* model) override {
    if (model == model_) model_ = nullptr;
  }

  base::WeakPtr<PasskeySheet> GetWeakPtr() { return weak_factory_.GetWeakPtr(); }

 private:
  void Rebuild() {
    sheet_.reset();
    sheet_ = SheetModelFor(model_);
    Changed();
  }
  void Changed() {
    ++revision_;
    PostNotify(page_, token_, true);
  }

  const uint64_t page_;
  const uint64_t token_;
  raw_ptr<Model> model_;  // Owns this controller.
  std::unique_ptr<AuthenticatorRequestSheetModel> sheet_;
  uint64_t revision_ = 0;
  base::WeakPtrFactory<PasskeySheet> weak_factory_{this};
};

struct State {
  std::map<uint64_t, raw_ptr<PasskeySheet>> sheets;
  uint64_t next_token = 1;
};

State& Sheets() {
  static base::NoDestructor<State> state;
  return *state;
}

void ForgetSheet(uint64_t page, uint64_t token) {
  auto& sheets = Sheets().sheets;
  auto found = sheets.find(page);
  if (found == sheets.end() || found->second->token() != token) return;
  sheets.erase(found);
  PostNotify(page, token, false);
}

PasskeySheet* Current(uint64_t page, uint64_t token) {
  auto& sheets = Sheets().sheets;
  auto found = sheets.find(page);
  if (found == sheets.end() || found->second->token() != token) return nullptr;
  return found->second.get();
}

// AuthenticatorRequestDialogViewController::Create, before Chrome builds its
// views dialog. Without a handler (an app that doesn't draw passkey sheets)
// Chrome's dialog shows as before.
std::unique_ptr<AuthenticatorRequestDialogViewController> MakeSheet(
    content::WebContents* contents, AuthenticatorRequestDialogModel* model) {
  if (!CurrentHandler().function || !contents || !model) return nullptr;
  const uint64_t page = PageIdentifier(contents);
  if (!page) return nullptr;
  auto& state = Sheets();
  // One request per page: Chrome's request scheduler allows no second one.
  if (state.sheets.contains(page)) return nullptr;
  const uint64_t token = state.next_token++;
  auto sheet = std::make_unique<PasskeySheet>(page, token, model);
  state.sheets[page] = sheet.get();
  return sheet;
}

size_t Copy(const std::string& json, char* buffer, size_t capacity) {
  if (buffer && capacity > json.size()) {
    std::memcpy(buffer, json.data(), json.size());
    buffer[json.size()] = '\0';
  }
  return json.size();
}

std::string Label(bool visible, const std::u16string& label) {
  return visible ? base::UTF16ToUTF8(label) : std::string();
}

base::DictValue Describe(const PasskeySheet& passkey) {
  Model* model = passkey.model();
  AuthenticatorRequestSheetModel* sheet = passkey.sheet();
  base::DictValue body;
  // Tokens and revisions as strings: JSON numbers lose 64-bit precision.
  body.Set("token", base::NumberToString(passkey.token()));
  body.Set("revision", base::NumberToString(passkey.revision()));
  body.Set("step", StepKind(model->step()));
  std::ostringstream stage;
  stage << model->step();
  body.Set("stage", stage.str());
  body.Set("site", model->relying_party_id);
  body.Set("create", model->request_type == device::FidoRequestType::kMakeCredential);
  body.Set("title", base::UTF16ToUTF8(sheet->GetStepTitle()));
  body.Set("description", base::UTF16ToUTF8(sheet->GetStepDescription()));
  base::ListValue details;
  for (const auto& detail : sheet->GetAdditionalDescriptions())
    if (!detail.empty()) details.Append(base::UTF16ToUTF8(detail));
  body.Set("details", std::move(details));
  body.Set("error", base::UTF16ToUTF8(sheet->GetError()));
  body.Set("hint", base::UTF16ToUTF8(sheet->GetHint()));
  body.Set("busy", sheet->IsActivityIndicatorVisible() || model->ui_disabled_);

  using Accept = AuthenticatorRequestSheetModel::AcceptButtonState;
  const Accept accept = sheet->GetAcceptButtonState();
  body.Set("accept", Label(accept != Accept::kNotVisible, sheet->GetAcceptButtonLabel()));
  body.Set("acceptEnabled", accept == Accept::kEnabled && !model->ui_disabled_);
  body.Set("cancel", Label(sheet->IsCancelButtonVisible(), sheet->GetCancelButtonLabel()));
  body.Set("back", Label(sheet->IsOtherMechanismButtonVisible(),
                         sheet->GetOtherMechanismButtonLabel()));

  base::ListValue mechanisms;
  for (size_t index = 0; index < model->mechanisms.size() && index < kMaximumItems; ++index) {
    const Mechanism& mechanism = model->mechanisms[index];
    base::DictValue item;
    item.Set("name", base::UTF16ToUTF8(mechanism.display_name.empty() ? mechanism.name
                                                                      : mechanism.display_name));
    // A passkey's account names it; its description says where it's kept.
    std::u16string detail = mechanism.description;
    if (!mechanism.display_name.empty() && mechanism.display_name != mechanism.name)
      detail = mechanism.name + (detail.empty() ? u"" : u" · " + detail);
    item.Set("detail", base::UTF16ToUTF8(detail));
    item.Set("kind", MechanismKind(mechanism));
    mechanisms.Append(std::move(item));
  }
  body.Set("mechanisms", std::move(mechanisms));
  body.Set("priority", model->priority_mechanism_index
                           ? static_cast<int>(*model->priority_mechanism_index)
                           : -1);

  base::ListValue accounts;
  for (size_t index = 0; index < model->creds.size() && index < kMaximumItems; ++index) {
    const auto& user = model->creds[index].user;
    base::DictValue item;
    item.Set("name", user.name.value_or(std::string()));
    item.Set("displayName", user.display_name.value_or(std::string()));
    accounts.Append(std::move(item));
  }
  body.Set("accounts", std::move(accounts));
  body.Set("qr", model->step() == Step::kCableV2QRCode
                     ? model->cable_qr_string.value_or(std::string())
                     : std::string());
  // Chromium folds the security key into the phone's way and then takes one only
  // while the QR code is up (DEV-1504); Chrome's own sheet says so under the code.
  body.Set("securityKey", model->step() == Step::kCableV2QRCode &&
                              model->show_security_key_on_qr_sheet);

  if (std::strcmp(StepKind(model->step()), "pin") == 0) {
    base::DictValue pin;
    pin.Set("mode", model->step() == Step::kClientPinEntry   ? "entry"
                    : model->step() == Step::kClientPinSetup ? "setup"
                                                             : "change");
    pin.Set("minimumLength", static_cast<int>(model->min_pin_length));
    pin.Set("attempts", model->pin_attempts.value_or(-1));
    body.Set("pin", std::move(pin));
  } else {
    body.Set("pin", base::Value());
  }
  return body;
}

}  // namespace
}  // namespace arx

extern "C" __attribute__((visibility("default")))
void ArxEngineSetPasskeySheetHandler(ArxPasskeySheetHandler handler, void* context) {
  CHECK([NSThread isMainThread]);
  arx::CurrentHandler() = {handler, context};
  arx::SetPasskeySheetFactory(&arx::MakeSheet);
  if (handler) return;
  // Nobody draws the open sheets any more: cancel their requests, which ends
  // each sheet through its model.
  std::vector<base::WeakPtr<arx::PasskeySheet>> open;
  for (auto& [page, sheet] : arx::Sheets().sheets) open.push_back(sheet->GetWeakPtr());
  for (auto& sheet : open)
    if (sheet && sheet->model()) sheet->model()->CancelAuthenticatorRequest();
}

extern "C" __attribute__((visibility("default")))
size_t ArxEngineCopyPasskeySheet(uint64_t page, char* buffer, size_t capacity) {
  CHECK([NSThread isMainThread]);
  auto& sheets = arx::Sheets().sheets;
  auto found = sheets.find(page);
  if (found == sheets.end() || !found->second->model() || !found->second->sheet()) return 0;
  std::string json;
  base::JSONWriter::Write(base::Value(arx::Describe(*found->second)), &json);
  return arx::Copy(json, buffer, capacity);
}

extern "C" __attribute__((visibility("default")))
bool ArxEnginePasskeySheetAct(uint64_t page, uint64_t token, uint64_t revision, int32_t action,
                              uint32_t index, const char* pin, const char* confirmation) {
  CHECK([NSThread isMainThread]);
  arx::PasskeySheet* sheet = arx::Current(page, token);
  if (!sheet || !sheet->model() || !sheet->sheet()) return false;
  AuthenticatorRequestDialogModel* model = sheet->model();
  AuthenticatorRequestSheetModel* step = sheet->sheet();
  if (action == kArxPasskeySheetCancel) {
    // May reset this controller; touch nothing after it.
    step->OnCancel();
    return true;
  }
  // Anything else answers the step the person saw.
  if (sheet->revision() != revision) return false;
  using Step = AuthenticatorRequestDialogModel::Step;
  using Accept = AuthenticatorRequestSheetModel::AcceptButtonState;
  switch (action) {
    case kArxPasskeySheetAccept:
      if (step->GetAcceptButtonState() != Accept::kEnabled || model->ui_disabled_) return false;
      step->OnAccept();
      return true;
    case kArxPasskeySheetBack:
      if (!step->IsOtherMechanismButtonVisible()) return false;
      step->OnBack();
      return true;
    case kArxPasskeySheetChooseMechanism: {
      if (model->step() != Step::kMechanismSelection || index >= model->mechanisms.size())
        return false;
      // Runs the route: it may reset this controller.
      const base::RepeatingClosure callback = model->mechanisms[index].callback;
      callback.Run();
      return true;
    }
    case kArxPasskeySheetChooseAccount:
      if (index >= model->creds.size()) return false;
      if (model->step() == Step::kPreSelectAccount) {
        model->OnAccountPreselectedIndex(index);
      } else if (model->step() == Step::kSelectAccount) {
        model->OnAccountSelected(index);
      } else {
        return false;
      }
      return true;
    case kArxPasskeySheetEnterPin: {
      if (!pin) return false;
      const Step current = model->step();
      if (current != Step::kClientPinEntry && current != Step::kClientPinSetup &&
          current != Step::kClientPinChange)
        return false;
      auto* entry = static_cast<AuthenticatorClientPinEntrySheetModel*>(step);
      entry->SetPinCode(base::UTF8ToUTF16(pin));
      if (current != Step::kClientPinEntry)
        entry->SetPinConfirmation(base::UTF8ToUTF16(confirmation ? confirmation : pin));
      if (step->GetAcceptButtonState() != Accept::kEnabled) return false;
      step->OnAccept();
      return true;
    }
    default:
      return false;
  }
}

extern "C" __attribute__((visibility("default")))
void ArxEngineSetPasskeySource(int32_t source) {
  CHECK([NSThread isMainThread]);
  // The default route's; ArxEngineSetSignInRoute (sign_in_sources.mm) also sets
  // each profile's (DEV-1492).
  arx::SetDefaultPasskeySource(source);
}
