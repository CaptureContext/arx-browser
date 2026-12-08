// Copyright 2024 The Chromium Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Excerpt of the Helium source the passkey sheet overlay edits (DEV-1488).

#include "chrome/browser/webauthn/authenticator_request_dialog_controller.h"


void AuthenticatorRequestDialogController::StartFlow(
    TransportAvailabilityInfo transport_availability,
    PasswordCredentials passwords) {
  DCHECK(!started_);
  DCHECK_EQ(model_->step(), Step::kNotStarted);
  DCHECK_EQ(
      transport_availability.attestation_conveyance_preference.has_value(),
      transport_availability.request_type == FidoRequestType::kMakeCredential);

  started_ = true;
  transport_availability_ = std::move(transport_availability);
  passwords_ = std::move(passwords);
  // All recognised credentials that are "Chrome implemented" are from the
  // same source, i.e. a platform never has two Chrome implemented platform
  // authenticators.
  std::optional<AuthenticatorType> chrome_implemented_type;
  for (const auto& cred : transport_availability_.recognized_credentials) {
    if (IsChromeImplemented(cred.source)) {
      if (chrome_implemented_type.has_value()) {
        CHECK_EQ(*chrome_implemented_type, cred.source);
      } else {
        chrome_implemented_type = cred.source;
      }
    }
  }

  SortRecognizedCredentials();

#if BUILDFLAG(IS_MAC)
  RecordMacOsStartedHistogram();
#endif

  PopulateMechanisms();
  model_->priority_mechanism_index = IndexOfPriorityMechanism();

  switch (ui_presentation()) {
    case UIPresentation::kModal:
    case UIPresentation::kModalImmediate:
      StartGuidedFlowForMostLikelyTransportOrShowMechanismSelection();
      break;
    case UIPresentation::kAutofill:
    case UIPresentation::kAmbient:
      StartAutofillRequest();
      break;
    case UIPresentation::kPasskeyUpgrade:
      StartPasskeyUpgradeRequest();
      break;
    case UIPresentation::kDisabled:
      NOTREACHED();
  }
}

void AuthenticatorRequestDialogController::TransitionToModalWebAuthnRequest() {
  FIDO_LOG(EVENT) << "TransitionToModalWebAuthnRequest from step: "
                  << model_->step();

  // Dispatch requests to any plugged in authenticators.
  for (auto& authenticator : ephemeral_state_.saved_authenticators_) {
    if (authenticator.transport != device::FidoTransportProtocol::kInternal) {
      DispatchRequestAsync(&authenticator);
    }
  }
  StartGuidedFlowForMostLikelyTransportOrShowMechanismSelection();
}

void AuthenticatorRequestDialogController::
    StartGuidedFlowForMostLikelyTransportOrShowMechanismSelection() {
  const bool enclave_will_do_uv = webauthn::GpmWillDoUserVerification(
      transport_availability_.user_verification_requirement,
      transport_availability_.platform_has_biometrics);
  constexpr bool kIsMac = BUILDFLAG(IS_MAC);

  if (pending_step_) {
    SetCurrentStep(*pending_step_);
    pending_step_.reset();
  } else if (model_->mechanisms.empty()) {
    if (transport_availability_.request_type ==
            device::FidoRequestType::kMakeCredential &&
        model_->gpm_create_available_but_disabled_by_policy) {
      SetCurrentStep(Step::kErrorGpmDisabled);
    } else if (transport_availability_.transport_list_did_include_internal) {
      SetCurrentStep(Step::kErrorNoPasskeys);
    } else {
      SetCurrentStep(Step::kErrorNoAvailableTransports);
    }
  } else if (model_->priority_mechanism_index) {
    Mechanism& mechanism =
        model_->mechanisms[*model_->priority_mechanism_index];
    const Mechanism::Credential* cred =
        std::get_if<Mechanism::Credential>(&mechanism.type);

    // If the authenticator will show its own confirmation then we don't want to
    // duplicate it.
    const bool authenticator_shows_own_confirmation =
        cred && (cred->value().source == AuthenticatorType::kICloudKeychain ||
                 cred->value().source == AuthenticatorType::kWinNative ||
                 // The enclave Touch ID prompts shows the credential details.
                 (cred->value().source == AuthenticatorType::kEnclave &&
                  enclave_will_do_uv && kIsMac &&
                  transport_availability_.platform_has_biometrics));

    if (cred != nullptr &&
        // Credentials on phones should never be triggered automatically.
        (cred->value().source == AuthenticatorType::kPhone ||
         // In the case of an empty allow list, the user should be able to see
         // the account that they're signing in with. So either
         // `kSelectPriorityMechanism` is used or else the authenticator shows

void AuthenticatorRequestDialogController::OnUserConsentDenied() {
  if (IsPassiveRequest(ui_presentation())) {
    // Do not show a page-modal retry error sheet if the user cancelled out of
    // their platform authenticator during a conditional or ambient UI request.
    // Instead, retry silently.
    CancelAuthenticatorRequest();
    return;
  }

  if (ephemeral_state_.dispatched_platform_authenticator_type_ ==
      AuthenticatorType::kICloudKeychain) {
    webauthn::user_actions::RecordICloudCancelled();
    // If we dispatched automatically to Apple Passwords and the
    // user clicked cancel, give them the option to try something else.
    bool did_trigger_automatically =
        ephemeral_state_.did_invoke_platform_despite_no_priority_mechanism_;
    if (!did_trigger_automatically &&
        model_->priority_mechanism_index.has_value()) {
      const auto& priority_type =
          model_->mechanisms[*model_->priority_mechanism_index].type;
      if (std::holds_alternative<Mechanism::Credential>(priority_type)) {
        const Mechanism::CredentialInfo* cred_info =
            &std::get<Mechanism::Credential>(priority_type).value();
        if (cred_info->source == AuthenticatorType::kICloudKeychain) {
          did_trigger_automatically = true;
        }
      } else if (std::holds_alternative<Mechanism::ICloudKeychain>(
                     priority_type)) {
        did_trigger_automatically = true;
      }
    }

    if (did_trigger_automatically && model_->mechanisms.size() > 1) {
      StartOver();
    } else {
      // Otherwise, respect the "Cancel" button in macOS UI as if it were our
      // own.
      CancelAuthenticatorRequest();
    }
    return;
  }
  if (ephemeral_state_.dispatched_platform_authenticator_type_ ==
      AuthenticatorType::kTouchID) {
    webauthn::user_actions::RecordChromeProfileCancelled();
    if (ui_presentation() == UIPresentation::kModalImmediate) {
      // On immediate mode there's no need to show the error sheet where the
      // user can retry. Instead fail early and let the relying party handle the
      // error.
      CancelAuthenticatorRequest();
      return;
    }
  }
  SetCurrentStep(Step::kErrorInternalUnrecognized);
}
