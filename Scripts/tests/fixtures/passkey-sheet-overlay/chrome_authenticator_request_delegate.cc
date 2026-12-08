// Copyright 2018 The Chromium Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

// Excerpt of the Helium-patched source the passkey sheet overlay edits (DEV-1488).

#include "chrome/browser/webauthn/chrome_authenticator_request_delegate.h"

#include "base/check.h"
#include "base/check_op.h"
#include "base/compiler_specific.h"

void ChromeAuthenticatorRequestDelegate::ConfigureICloudKeychain(
    RequestSource request_source,
    const std::string& rp_id) {
  const PrefService* prefs = profile()->GetPrefs();
  const bool is_icloud_keychain_configured =
      IsICloudKeychainConfiguredForPasskeys();
  const bool is_active_profile_authenticator_user =
      IsActiveProfileAuthenticatorUser(prefs);
  dialog_controller_->set_allow_icloud_keychain(
      request_source == RequestSource::kWebAuthentication);
  dialog_controller_->set_is_icloud_keychain_configured(
      is_icloud_keychain_configured);
  dialog_controller_->set_should_create_in_icloud_keychain(
      ShouldCreateInICloudKeychain(
          request_source, is_active_profile_authenticator_user,
          is_icloud_keychain_configured, rp_id == "9oo91e.qjz9zk",
          GetICloudKeychainPref(prefs)));
}
