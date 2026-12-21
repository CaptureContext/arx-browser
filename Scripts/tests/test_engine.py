"""Protect source-update and product identity boundaries without fetching Chromium."""

from pathlib import Path
import tempfile
import unittest

from Scripts.engine.overlay import PACKAGE, apply, apply_media_activation, replace_once
from Scripts.tests.test_close_overlay import prepare as prepare_close_overlay
from Scripts.tests.test_media_freeze import FIXTURES as media_freeze_fixtures
from Scripts.tests.test_gesture_ownership import prepare as prepare_gesture_overlay
from Scripts.engine.inspection_overlay import patches as inspection_patches
from Scripts.tests.test_erasure_overlay import prepare as prepare_erasure_overlay
from Scripts.engine.document_capture_prototype import patches as document_patches

from Scripts.engine.extension_install_overlay import patches as extension_install_patches
from Scripts.engine.extension_inventory_overlay import patches as extension_inventory_patches
from Scripts.engine.background_pages_overlay import patches as background_pages_patches
from Scripts.engine.extension_navigation_overlay import patches as extension_navigation_patches
from Scripts.engine.extension_tabs_overlay import patches as extension_tabs_patches
from Scripts.engine.http_auth_overlay import patches as http_auth_patches
from Scripts.engine.http_auth_prompt_overlay import patches as http_auth_prompt_patches
from Scripts.engine.extension_windows_overlay import patches as extension_windows_patches
from Scripts.engine.unattended_prompts_overlay import patches as unattended_prompts_patches
from Scripts.engine.bangs_overlay import patches as bangs_patches
from Scripts.engine.passkey_window_overlay import patches as passkey_window_patches
from Scripts.engine.passkey_sheet_overlay import patches as passkey_sheet_patches
from Scripts.engine.services_overlay import patches as services_patches
from Scripts.engine.developer_world_overlay import patches as developer_world_patches
from Scripts.engine.password_manager_overlay import patches as password_manager_patches
from Scripts.engine.autofill_suggestions_overlay import patches as autofill_suggestions_patches
from Scripts.engine.force_click_overlay import DELEGATE as force_click_delegate, patches as force_click_patches
from Scripts.engine.pip_overlay import patches as pip_patches
from Scripts.engine.page_consent_overlay import patches as consent_patches
from Scripts.engine.link_navigation_overlay import patches as link_navigation_patches
from Scripts.engine.external_link_overlay import patches as external_link_patches
from Scripts.engine.webstore_install_overlay import patches as webstore_install_patches
from Scripts.engine.startup_metrics_overlay import patches as startup_metrics_patches
from Scripts.engine.session_cookies_overlay import patches as session_cookies_patches
from Scripts.engine.component_updates_overlay import patches as component_updates_patches
from Scripts.engine.safe_storage_overlay import patches as safe_storage_patches
from Scripts.engine.badge_overlay import patches as badge_patches
from Scripts.engine.notification_overlay import patches as notification_patches
from Scripts.engine.cast_overlay import patches as cast_patches
from Scripts.engine.overlay import EXTRA_EXPORTS
from Scripts.tests.test_audio_volume_overlay import append_anchors as append_audio_volume_anchors
from Scripts.engine.dark_pages_overlay import patches as dark_pages_patches
from Scripts.engine.page_tones_overlay import patches as page_tones_patches
from Scripts.engine.native_messaging_overlay import patches as native_messaging_patches
from Scripts.engine.extension_uninstall_overlay import patches as extension_uninstall_patches
from Scripts.engine.content_blocking_overlay import patches as content_blocking_patches
from Scripts.engine.content_blocking_overlay import LIST_INPUT as CONTENT_BLOCKING_LIST_INPUT
from Scripts.engine.content_blocking_overlay import UPSTREAM_USES as CONTENT_BLOCKING_UPSTREAM_USES
from Scripts.engine.private_extension_routing_overlay import patches as private_extension_routing_patches
from Scripts.engine.protected_media_overlay import patches as protected_media_patches
from Scripts.engine.widevine_answer_overlay import patches as widevine_answer_patches
from Scripts.engine import browser_scheme_link_overlay, page_media_overlay
from Scripts.engine.device_chooser_overlay import patches as device_chooser_patches
from Scripts.engine.live_connection_overlay import patches as live_connection_patches
from Scripts.engine.bfcache_media_session_overlay import patches as bfcache_media_session_patches
from Scripts.engine.file_stream_guard_overlay import patches as file_stream_guard_patches
from Scripts.engine.hidden_frame_overlay import patches as hidden_frame_patches
from Scripts.engine.occluded_frame_overlay import patches as occluded_frame_patches
from Scripts.engine.translucent_backgrounds_overlay import patches as translucent_backgrounds_patches
from Scripts.engine.popup_blocker_overlay import patches as popup_blocker_patches
from Scripts.engine.user_data_dir_key_overlay import patches as user_data_dir_key_patches
from Scripts.engine.extension_window_create_overlay import patches as extension_window_create_patches
from Scripts.engine.extension_tab_create_overlay import patches as extension_tab_create_patches
from Scripts.engine.extension_action_open_popup_overlay import patches as extension_action_open_popup_patches


class EngineOverlayTests(unittest.TestCase):
    def test_changed_upstream_anchor_fails_without_replacing_unrelated_text(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "source.cc"
            path.write_text("new upstream implementation")
            with self.assertRaises(ValueError):
                replace_once(path, "old implementation", "replacement")
            self.assertEqual(path.read_text(), "new upstream implementation")

    def test_ambiguous_anchor_fails(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "source.cc"
            path.write_text("anchor anchor")
            with self.assertRaises(ValueError):
                replace_once(path, "anchor", "replacement")

    def test_page_badges_link_outside_the_file_and_end_with_their_document(self):
        native = (PACKAGE / "Native/engine_bridge.mm").read_text()
        # badge_manager.cc calls the arx::PageBadgeChanged engine_bridge.h declares.
        anonymous_end = native.index("}  // namespace\n")
        self.assertGreater(native.index("void PageBadgeChanged(content::WebContents*"), anonymous_end)
        navigation = native[native.index("void DidFinishNavigation(content::NavigationHandle* navigation) override {\n    ClearEscape();"):]
        new_document = navigation[navigation.index("!navigation->IsSameDocument()"):navigation.index("error_ = navigation->GetNetErrorCode();")]
        self.assertIn("PageBadgeChanged(web_contents(), false, 0, false);", new_document)

    def test_the_sign_in_providers_own_list_outlives_chromiums_empty_answer(self):
        # DEV-1487: on a field Chromium has nothing for, the provider's rows show alone, and
        # Chromium's "no suggestions" hide for the same click often comes after them. The pairing
        # row never stayed on screen while Hide ended every list.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        show_own = native[native.index("  void ShowOwn(uint64_t page) {"):native.index("  void EndOwnElsewhere(")]
        self.assertIn("session.own = true;", show_own)
        hide = native[native.index("  void Hide(content::WebContents* contents, SuggestionHidingReason reason,"):native.index("  std::optional<SessionId> Session(")]
        spared = hide.index("reason == SuggestionHidingReason::kNoSuggestions")
        self.assertIn("found->second.own", hide[:spared + 60])
        self.assertLess(spared, hide.index("EndSoon(*page, reason);"))
        # Spared only for its own field: another field asking or taking focus ends it.
        for name in ("void AskForSignIn(", "void FocusedSignIn("):
            body = native[native.index(name):]
            self.assertLess(body.index("EndOwnElsewhere(page, field_id);"), body.index("SignInAsk(page, manager, field_id,"))
        elsewhere = native[native.index("  void EndOwnElsewhere("):native.index("  void Picked(")]
        self.assertIn("found->second.own && found->second.field != field", elsewhere)
        # Every hidden names why, for the app's diagnostics.
        tell = native[native.index("  void TellHidden(uint64_t page, const char* settings, const char* reason) {"):]
        self.assertIn('body.Set("reason", reason);', tell[:tell.index("static Embedder& Self();")])

    def test_arx_key_owns_its_list_where_the_extension_owns_the_field(self):
        # DEV-1487, Max: where iCloud Passwords owns a sign-in field, Arx's list shows only from
        # Arx's key, which toggles it; typing never shows it over the extension's popup; and the
        # page's blur around the extension's popup, or the key's own press, doesn't take the key
        # or its list away unless the field stays unfocused past the settle.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        show = native[native.index("  bool Show(content::WebContents* contents, SessionId id,"):native.index("  bool Update(content::WebContents* contents")]
        self.assertIn("SignIn(args.suggestions) || owned_field", show)
        open_key = native[native.index("  bool OpenFromKey(uint64_t page, uint64_t request) {"):]
        open_key = open_key[:open_key.index("\n  }\n")]
        self.assertIn("pressed_at = base::TimeTicks::Now();", open_key)
        self.assertLess(open_key.index("End(page, SuggestionHidingReason::kUserAborted, nullptr);"), open_key.index("CancelPending(page);"))
        end = native[native.index("  void End(uint64_t page, SuggestionHidingReason reason, const char* settings) {"):]
        self.assertLess(end.index("if (Transient(reason)) {"), end.index("HideKey(page, ReasonName(reason));"))
        soon = native[native.index("  void HideKeySoon("):native.index("  // Another field took focus or was clicked.")]
        self.assertIn("if (!self.SettledSince(page, at)) self.HideKey(page, ReasonName(reason));", soon)
        self.assertIn("if (!self.SettledSince(page, at)) self.End(page, reason, nullptr);", soon)
        self.assertIn("kSettle);", soon)
        lost = native[native.index("void PageWatch::OnWebContentsLostFocus("):]
        self.assertIn("EndSoon(page_, SuggestionHidingReason::kFocusChanged);", lost[:200])

    def test_the_sign_in_providers_rows_are_acceptable_and_kept_from_chromium(self):
        # DEV-1487: the engine sends the app only acceptable rows, and Chromium's kTitle never is,
        # so the provider's rows never reached the list, alone or merged into Chromium's.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        answer = native[native.index("bool ArxEngineAnswerSignIn("):native.index("bool ArxEngineFillSignIn(")]
        self.assertNotIn("SuggestionType::kTitle", answer)
        self.assertIn("SuggestionType::kAutocompleteEntry", answer)
        self.assertIn("Suggestion::Acceptability::kSelectableAndAcceptable", answer)
        # Chromium reads back only its own rows.
        suggestions = native[native.index("  base::span<const Suggestion> Suggestions(const content::WebContents* contents) const override {"):]
        suggestions = suggestions[:suggestions.index("\n  }\n")]
        self.assertIn("WithoutProviderRows(found->second.suggestions)", suggestions)
        self.assertNotIn("return found->second.suggestions;", suggestions)

    def test_a_sign_in_list_grouped_by_source_opens_on_its_sources_and_drills_in(self):
        # DEV-1487, "Always ask": the route's kSourcesFirst groups a sign-in field's list by
        # source. It opens on one row per source; a source shows its rows behind a row back, and
        # nothing fills until one of those is picked.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        header = (PACKAGE / "Native/sign_in_sources.h").read_text()
        self.assertIn("kSourcesFirst = 1u << 4,", header)
        self.assertIn("arx::kSourcesFirst", native)
        rows = native[native.index("static std::vector<int> Rows(const Showing& session)"):native.index("static bool Visible(")]
        self.assertIn("rows.push_back(kBackRow);", rows)
        self.assertIn("rows.push_back(kSourceRowBase + static_cast<int>(source));", rows)
        accept = native[native.index("  bool Accept(uint64_t page"):native.index("  void Select(uint64_t page")]
        # A source or back row navigates before anything can fill.
        self.assertLess(accept.index("Navigate(page, static_cast<int>(index));"),
                        accept.index("const Suggestion& suggestion = session.suggestions[index];"))
        key = native[native.index("  bool Key(uint64_t page"):native.index("  void Notify(uint64_t page")]
        for code in ("case ui::VKEY_RIGHT:", "case ui::VKEY_LEFT:", "Navigate(page, kBackRow);"):
            self.assertIn(code, key)
        # The header back from a source is no stop for Up and Down and never highlighted; Left
        # goes back from inside a source whatever is highlighted.
        self.assertIn("std::erase(rows, kBackRow);", key)
        left = key[key.index("case ui::VKEY_LEFT:"):key.index("case ui::VKEY_ESCAPE:")]
        self.assertIn("if (!session.grouped || session.level == Source::kNone) return false;", left)
        select = native[native.index("  void Select(uint64_t page"):native.index("  void Dismiss(uint64_t page")]
        self.assertIn("index == kBackRow", select)
        # Escape goes back from a source before it closes the list.
        escape = key[key.index("case ui::VKEY_ESCAPE:"):]
        self.assertLess(escape.index("Navigate(page, kBackRow);"), escape.index("Dismiss(page, token)"))
        notify = native[native.index("  void Notify(uint64_t page"):native.index("  void Post(uint64_t page")]
        self.assertIn('item.Set("kind", row == kBackRow ? "back" : "source");', notify)

    def test_auto_shows_passkeys_and_apple_passwords_as_results_and_the_other_sources_below(self):
        # DEV-1487, Auto in experiment builds (kOtherSourcesBelow): passkeys and the provider's rows
        # are results; saved passwords and typed text are sources to open below them, unless there
        # are no results; the passkey from another device shows only in a grouped list.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        header = (PACKAGE / "Native/sign_in_sources.h").read_text()
        self.assertIn("kOtherSourcesBelow = 1u << 5,", header)
        self.assertIn("case SuggestionType::kWebauthnSignInWithAnotherDevice:\n      return Kind::kPasskeyFromAnotherDevice;", native)
        group = native[native.index("  static void Group(Showing& session"):native.index("  static std::vector<Suggestion> WithoutProviderRows(")]
        self.assertIn("(1u << static_cast<int>(Source::kPasskeys))", group)
        self.assertIn("(1u << static_cast<int>(Source::kApplePasswords))", group)
        rows = native[native.index("static std::vector<int> Rows(const Showing& session)"):native.index("static bool Visible(")]
        ungrouped = rows[:rows.index("if (session.level != Source::kNone)")]
        # Flat lists show the passkey from another device too, after the rows (DEV-1487, Max).
        self.assertIn("ActionOrder(KindOf(suggestions[index])) == group", ungrouped)
        self.assertIn("if (!any) inline_sources = ~0u;", rows)
        # Max's action rows close a grouped list: the passkey from another device, Manage, then the
        # engine's own row to open the Passwords app, which goes to the app.
        self.assertIn("rows.push_back(kOpenPasswordsRow);", rows)
        accept = native[native.index("  bool Accept(uint64_t page"):native.index("  void Select(uint64_t page")]
        self.assertIn('End(page, SuggestionHidingReason::kAcceptSuggestion, "passwordsApp");', accept)
        self.assertLess(accept.index("kOpenPasswordsRow"), accept.index("Navigate(page, static_cast<int>(index));"))
        self.assertLess(rows.index("is_inline(SourceOf(KindOf(suggestions[index])))"),
                        rows.index("rows.push_back(kSourceRowBase + static_cast<int>(source));"))

    def test_every_exported_autofill_function_is_in_the_engines_export_list(self):
        # DEV-1487: ArxEngineOpenSignInList and ArxEngineRefreshSignIn were defined but left out of
        # the export list, so dlsym found neither: the key's click and the refresh after pairing
        # returned false in the app without reaching the engine.
        import re
        from Scripts.engine import overlay
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        exported = re.findall(r'__attribute__\(\(visibility\("default"\)\)\)\s*\n\s*\w+\s+(ArxEngine\w+)\(', native)
        self.assertIn("ArxEngineOpenSignInList", exported)
        for name in exported:
            self.assertIn("_" + name, overlay.EXTRA_EXPORTS, name)

    def test_new_password_and_code_fields_reach_only_a_provider_that_asked(self):
        # DEV-1496, DEV-1494: new-password and one-time-code fields are asked about only after the
        # app sets their kinds (Apple Passwords experiment builds); until then, and in every normal
        # build, the provider hears of sign-in fields alone, as before.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        self.assertIn("uint32_t provider_kinds = 0;", native)
        extra = native[native.index("  bool ExtraKind("):native.index("  std::optional<Ask> SignInAsk(")]
        self.assertIn("if (provider_kinds & kAsksNewPassword) {", extra)
        self.assertIn("if ((provider_kinds & kAsksOneTimeCode) && data && data->parsed_autocomplete() &&", extra)
        self.assertIn("autofill::HtmlFieldType::kOneTimeCode", extra)
        ask = native[native.index("  std::optional<Ask> SignInAsk("):native.index("  // DEV-1487: whether `field` is a sign-in field of a profile whose route")]
        # A sign-in field first; another kind only where no extension owns the profile's passwords.
        self.assertLess(ask.index("SignInFields(contents, frame, field_id.renderer_id)"), ask.index("ExtraKind("))
        self.assertIn("} else if (!behind && ExtraKind(", ask)
        # A focused new password or code field never fills a picked account's password.
        self.assertIn("ask->kind != AskKind::kSignIn || field_id.renderer_id != ask->password", native)
        # The ask names the kind and never sends what a new password or code field holds.
        self.assertIn('body.Set("field", "newPassword");', native)
        self.assertIn('body.Set("field", "oneTimeCode");', native)
        self.assertIn("const bool password = kind != AskKind::kSignIn || field_id.renderer_id == ask->password;", native)
        # A new password fills its confirmation too.
        self.assertIn("ask.kind == AskKind::kNewPassword && !ask.confirmation.is_null()", native)
        kinds = native[native.index("void ArxEngineSetSignInProviderKinds(uint32_t kinds) {"):]
        self.assertIn("kinds & (arx::kAsksNewPassword | arx::kAsksOneTimeCode)", kinds[:400])

    def test_a_refresh_after_pairing_waits_for_the_page_to_have_focus(self):
        # DEV-1487: the pairing sheet has the focus when the refresh comes, and the renderer shows
        # nothing for a field in an unfocused page, so it asks again when the page takes focus.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        refresh = native[native.index("  bool RefreshSignIn(uint64_t page, uint64_t request) {"):native.index("  // How a refresh went, for the app's log")]
        self.assertIn('Refreshed(page, request, "waitsForFocus");', refresh)
        self.assertIn('Refreshed(page, request, "asked");', refresh)
        self.assertIn("found->second.refresh_until = base::TimeTicks::Now() + kRefreshWindow;", refresh)
        self.assertIn("Embedder::Self().PageFocused(page_);", native)
        self.assertIn("void OnWebContentsFocused(content::RenderWidgetHost*) override;", native)

    def test_sign_in_lists_get_chromiums_footer_back(self):
        # DEV-1487: Helium's patch drops Chromium's password footer; the bridge adds its two rows
        # under Chromium's own conditions, before the route filters and parks them.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        footer = native[native.index("  static std::vector<Suggestion> WithPasswordFooter("):]
        footer = footer[:footer.index("\n  static std::vector<int> Rows(")]
        # Another device: a passkey request whose security key or hybrid flow is available.
        self.assertIn("const bool passkey_request = delegate && delegate->GetPasskeys().has_value();", footer)
        self.assertIn("passkey_request && delegate->IsSecurityKeyOrHybridFlowAvailable();", footer)
        self.assertIn("withheld = passkey_request && !another_device;", footer)
        # Nothing to fill and no other device: no footer, as Chromium's.
        self.assertIn("if (!fillable && !another_device) return suggestions;", footer)
        self.assertIn("SuggestionType::kWebauthnSignInWithAnotherDevice", footer)
        self.assertIn("SuggestionType::kAllSavedPasswordsEntry", footer)
        # Never twice, should Chromium send them itself.
        self.assertIn("!has(SuggestionType::kWebauthnSignInWithAnotherDevice)", footer)
        self.assertIn("!has(SuggestionType::kAllSavedPasswordsEntry)", footer)
        show = native[native.index("  bool Show(content::WebContents* contents, SessionId id,"):]
        show = show[:show.index("\n  }\n")]
        self.assertIn("SignIn(args.suggestions) ? WithPasswordFooter(frame, args.suggestions, another_device_withheld)", show)
        # The key's parked rows and the shown list both take them.
        self.assertIn("kept.suggestions = listed;", show)
        self.assertIn("Offered(contents, listed, SignInField(", show)
        self.assertEqual(show.count("args.suggestions"), 5)
        # The route keeps its say: bit 28 hides another device, Manage goes with saved passwords.
        self.assertIn("if (kind == Kind::kPasskeyFromAnotherDevice && (offers & arx::kHidesAnotherDevice)) continue;", native)
        self.assertIn("const bool password = kind == Kind::kPassword || kind == Kind::kManagePasswords;", native)
        # Flat and grouped lists end in the same order: another device, then Manage.
        self.assertEqual(native.count("ActionOrder(KindOf(suggestions[index])) == group"), 1)
        self.assertEqual(native.count("ActionOrder(kind) == group"), 1)
        self.assertIn('if (session.another_device_withheld) body.Set("withheld", "anotherDevice");', native)
        self.assertIn("session.another_device_withheld = kept.another_device_withheld;", native)

    def test_a_repeated_show_keeps_the_persons_place(self):
        # DEV-1487: Chromium shows the same list again for one focus; a highlighted row and the
        # source the person opened stay when the rows they see are unchanged.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        show = native[native.index("  bool Show(content::WebContents* contents, SessionId id,"):]
        show = show[:show.index("\n  }\n")]
        kept = show.index("before = open->second;")
        self.assertIn("Retire(*page);", show[kept:kept + 120])
        self.assertIn("!open->second.own && open->second.field == args.field_id &&", show)
        carried = show.index("if (before && before->grouped == session.grouped && SameRows(*before, session)) {")
        self.assertLess(show.index("Group(session, contents, frame, args.field_id);"), carried)
        self.assertLess(carried, show.index("Self().Present(page, id, expected);"))
        self.assertIn("session.selected = before->selected;", show)
        self.assertIn("session.level = before->level;", show)
        self.assertIn("if (!Visible(session, session.selected)) {", show)
        same = native[native.index("  static bool SameRows("):]
        same = same[:same.index("\n  }\n")]
        # Compared at the level the person was on, by row type and title.
        self.assertIn("after.level = before.level;", same)
        self.assertIn("if (rows != Rows(after) || before.open_passwords != after.open_passwords) return false;", same)
        self.assertIn("a.type != b.type || a.main_text.value != b.main_text.value", same)

    def test_the_key_opens_no_empty_list(self):
        # DEV-1487: with nothing for the field (normal builds have no Open Passwords row), a press
        # on the key opens no list, which would take the field's keys while showing nothing.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        self.assertEqual(native.count("if (Rows(session).empty()) return NothingToOffer(page, request);"), 2)
        helper = native[native.index("  bool NothingToOffer("):]
        helper = helper[:helper.index("\n  }\n")]
        self.assertIn("sessions.erase(page);", helper)
        self.assertIn('KeyNotOpened(page, request, "nothingToOffer");', helper)

    def test_the_keys_list_asks_which_source_first_as_a_fields_does(self):
        # DEV-1487, Max: with an extension owning the field, Arx's key opened its list with the
        # passkeys and Apple Passwords inline even when the profile asks which source first. The
        # key's list and a field's take their inline sources from the route through one function.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        rule = native[native.index("  static uint32_t InlineSources(uint32_t route) {"):]
        rule = rule[:rule.index("\n  }\n") + 4]
        self.assertIn("if (route & arx::kSourcesFirst) return 0;", rule)
        self.assertEqual(native.count("session.inline_sources = InlineSources(route);"), 2)
        key_at = native.index("    session.from_key = true;")
        key = native[key_at - 600:key_at]
        self.assertIn("session.inline_sources = InlineSources(route);", key)
        self.assertIn("arx::SignInRouteFor(contents->GetBrowserContext()).suggestions", key)
        # No other place sets inline sources by hand.
        self.assertEqual(native.count("session.inline_sources = ("), 0)

    def test_the_lists_footer_rows_follow_the_route(self):
        # DEV-1487: the Open Passwords row and the passkey from another device are switches on the
        # Passwords and Passkeys page; the engine leaves them out, so the arrow keys never reach a
        # row the app doesn't draw.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        header = (PACKAGE / "Native/sign_in_sources.h").read_text()
        self.assertIn("kHidesOpenPasswords = 1u << 27,", header)
        self.assertIn("kHidesAnotherDevice = 1u << 28,", header)
        self.assertIn("kHidesManagePasswords = 1u << 29,", header)
        self.assertIn("if (kind == Kind::kManagePasswords && (offers & arx::kHidesManagePasswords)) continue;", native)
        self.assertIn("if (session.open_passwords && rows.size() < kMaximumItems) rows.push_back(kOpenPasswordsRow);", native)
        self.assertEqual(native.count("session.open_passwords = !(route & arx::kHidesOpenPasswords);"), 2)
        self.assertIn("if (kind == Kind::kPasskeyFromAnotherDevice && (offers & arx::kHidesAnotherDevice)) continue;", native)

    def test_a_passkey_row_names_its_store_from_chromiums_record(self):
        # DEV-1487: a passkey row says where the credential is kept, from its PasskeyCredential's
        # source found by the row's credential id, not from its label text.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        store = native[native.index("  static const char* PasskeyStore("):native.index("  // DEV-1487: whether `field` takes a sign-in")]
        self.assertIn("client->GetWebAuthnCredentialsDelegateForDriver(driver)", store)
        self.assertIn("base::Base64Decode(guid->value(), &id)", store)
        self.assertIn('Source::kICloudKeychain: return "applePasswords";', store)
        self.assertIn('Source::kTouchId: return "profile";', store)
        self.assertIn('item.Set("store", store);', native)

    def test_sign_in_fields_follow_the_routes_sources_order_and_typed_limit(self):
        # DEV-1487, Max's settings page: each source can be off, typed-before rows show up to a
        # limit, and the sources show in the person's order, Apple Passwords' rows included.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        header = (PACKAGE / "Native/sign_in_sources.h").read_text()
        self.assertIn("kHidesTyped = 1u << 7,", header)
        self.assertIn("kHidesListed = 1u << 8,", header)
        self.assertIn("switch ((suggestions >> 9) & 0x7u) {", header)
        # The app's codes: 1 none, 2 one, 3 three, 4 five, 5 two, 6 four; anything else all.
        for code, rows in [(1, 0), (2, 1), (3, 3), (4, 5), (5, 2), (6, 4)]:
            self.assertIn(f"case {code}: return {rows};", header)
        self.assertIn("const uint32_t id = (suggestions >> (12 + 3 * slot)) & 0x7u;", header)
        ordered = native[native.index("  static std::vector<Suggestion> Ordered("):native.index("  static std::vector<Suggestion> Offered(")]
        self.assertIn("if (offers & arx::kHidesTyped) continue;", ordered)
        self.assertIn("if (limit >= 0 && typed >= limit) continue;", ordered)
        self.assertIn("if (kind == Kind::kListed && (offers & arx::kHidesListed)) continue;", ordered)
        self.assertIn("std::stable_sort(sourced.begin(), sourced.end(),", ordered)
        offered = native[native.index("  static std::vector<Suggestion> Offered("):native.index("  static size_t Count(")]
        # Typed text alone in a sign-in field follows the route too, not only lists with passwords.
        self.assertIn("if (!SignIn(suggestions) && !sign_in_field) return suggestions;", offered)
        self.assertIn("for (const auto& suggestion : Ordered(offers, suggestions)) {", offered)
        self.assertIn("!arx::HasOrder(offers)", offered)
        # The key's list and the grouped lists take the same filtered, ordered rows: the sources
        # are listed in the order their first rows come.
        key = native[native.index("  static std::vector<Suggestion> KeyOffered("):native.index("  // DEV-1487: whether `field` takes a sign-in")]
        self.assertIn("arx::HasOrder(route) ||", key)
        merged = native[native.index("  std::vector<Suggestion> Merged(uint64_t page,"):native.index("  void ShowOwn(uint64_t page) {")]
        self.assertIn("arx::SourceRank(offers, arx::SignInSource::kApplePasswords)", merged)
        update = native[native.index("  bool Update(content::WebContents* contents,"):native.index("  bool Update(content::WebContents* contents,") + 1200]
        self.assertIn("Offered(contents, suggestions, sign_in_field)", update)

    def test_apple_passwords_sign_in_fields_show_only_the_providers_rows_and_auto_puts_them_first(self):
        # DEV-1487, Max's decision: with Apple Passwords chosen, a sign-in field shows only the
        # provider's rows; with Auto, they come right below the passkeys, above Chromium's own rows
        # (its saved passwords and text typed before, which go to the bottom).
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        header = (PACKAGE / "Native/sign_in_sources.h").read_text()
        self.assertIn("kProviderOnly = 1u << 3,", header)
        show = native[native.index("  bool Show(content::WebContents* contents, SessionId id,"):native.index("  bool Update(content::WebContents* contents,")]
        hidden = show.index("if (ProviderOnly(contents, FieldFrame(contents, args.field_id), args.field_id)) {")
        self.assertLess(hidden, show.index("Offered(contents, listed, SignInField(*page, contents, frame, args.field_id))"))
        self.assertIn('TellHidden(*page, nullptr, "providerOnly");', show[hidden:])
        provider_only = native[native.index("  static bool ProviderOnly("):native.index("  static std::vector<Suggestion> WithoutProviderRows(")]
        self.assertIn("arx::kProviderOnly", provider_only)
        self.assertIn("SignInFields(contents, frame, field.renderer_id).has_value()", provider_only)
        merged = native[native.index("  std::vector<Suggestion> Merged(uint64_t page,"):native.index("  void ShowOwn(uint64_t page) {")]
        self.assertIn("while (at < suggestions.size() && KindOf(suggestions[at]) == Kind::kPasskey) ++at;", merged)
        # Rows the provider marks first (the pairing row, Auto included) go above the passkeys.
        self.assertLess(merged.index("suggestions.insert(suggestions.begin(), all.begin(), all.begin() + first);"),
                        merged.index("KindOf(suggestions[at]) == Kind::kPasskey"))
        answer = native[native.index("bool ArxEngineAnswerSignIn("):native.index("bool ArxEngineFillSignIn(")]
        self.assertIn('dict->FindBool("first").value_or(false) && first == rows.size()', answer)
        self.assertNotIn("Kind::kManagePasswords", merged)
        # The provider's own list is never Chromium's to update or report.
        update = native[native.index("  bool Update(content::WebContents* contents,"):native.index("  void Hide(content::WebContents* contents,")]
        self.assertIn("if (found->second.own) return true;", update)
        session = native[native.index("  std::optional<SessionId> Session(const content::WebContents* contents) const override {"):]
        self.assertIn("found->second.own) return std::nullopt;", session[:session.index("\n  }\n")])

    def test_overlay_is_repeatable_and_separates_helium_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            files = {
                "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h": '#include "base/memory/raw_ptr.h"\n  // Called to notify that the initiator web contents should be focused.\n  void FocusInitiator();\n private:\n',
                "chrome/browser/picture_in_picture/picture_in_picture_window_manager.cc": '    case UiBehavior::kCloseWindowAndFocusOpener:\n      pip_window_controller_->CloseAndFocusInitiator();\n      break;\nvoid PictureInPictureWindowManager::FocusInitiator() {\n  if (pip_window_controller_)\n    pip_window_controller_->FocusInitiator();\n}\n',
                "chrome/browser/chrome_browser_main.cc": '#include "chrome/browser/chrome_browser_main.h"\n  return main_parts;\n',
                "chrome/browser/devtools/chrome_devtools_manager_delegate.cc": '#include "chrome/browser/devtools/chrome_devtools_manager_delegate.h"\n\nstd::string ChromeDevToolsManagerDelegate::GetTargetType(\n    content::WebContents* web_contents) {\n  return DevToolsAgentHost::kTypeOther;\n}\n',
                "chrome/browser/app_controller_mac.mm": '#import "chrome/browser/app_controller_mac.h"\n- (void)setLastProfile:(Profile*)profile {\n}\n- (NSMenu*)applicationDockMenu:(NSApplication*)sender {\n}\n- (BOOL)shouldQuitWithInProgressDownloads {\n}\n',
                "chrome/browser/BUILD.gn": '\nsource_set("core") {\n  sources = []\n}\n',
                "chrome/app/framework.exports": "_ChromeMain\n",
                "chrome/browser/ui/views/profiles/profile_picker_view.cc": "void ProfilePicker::Show(Params&& params) {\n}\n",
                "components/download/public/common/download_item_impl.h": "  bool AllDataSaved() const override;\n",
                "chrome/browser/chrome_content_browser_client.cc": '#include "chrome/browser/chrome_content_browser_client.h"\n  const BlockedWindowParams blocked_params(\n',
                "chrome/browser/ui/blocked_content/chrome_popup_navigation_delegate.cc": '#include "build/build_config.h"\n#if BUILDFLAG(IS_ANDROID)\n  TabModelList::HandlePopupNavigation(&params_);\n#else\n  ::Navigate(&params_);\n#endif\n',
                "chrome/browser/ui/blocked_content/BUILD.gn": 'source_set("impl") {\n  deps = []\n}\n',

                "chrome/app/theme/chromium/BRANDING": "MAC_BUNDLE_ID=net.imput.helium\nMAC_TEAM_ID=S4Q33XPHB4\n",
                "components/os_crypt/common/keychain_password_mac.mm": 'const char kDefaultServiceName[] = "Helium Storage Key";\nconst char kDefaultAccountName[] = "Helium";\n',
                "chrome/browser/media/chrome_media_session_client.cc": '  return Profile::FromBrowserContext(browser_context)\n      ->IsPrimaryOTRProfileWithRegularParent();\n',
                "chrome/common/chrome_paths_mac.mm": 'product_dir_name = "net.imput.helium";\n',
            }
            files.update({"components/performance_manager/" + name: text
                          for name, text in media_freeze_fixtures.items()})
            for filename, text in files.items():
                path = root / filename
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            prepare_close_overlay(root)
            (root / "content/public/browser/context_menu_params.h").write_text(
                'struct ContextMenuParams : UntrustworthyContextMenuParams {\n  bool is_subframe = false;\n};\n'
            )
            with (root / "content/browser/renderer_host/render_frame_host_impl.cc").open("a") as stream:
                stream.write('  gfx::PointF transformed_point_f;\n  if (transform_succeeded) {\n    validated_params.y = root_point.y();\n  }\n')
            prepare_erasure_overlay(root)
            for relative, old, _ in [*inspection_patches(), *document_patches()]:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            public_build = root / "content/public/browser/BUILD.gn"
            public_anchors = public_build.read_text()
            prepare_gesture_overlay(root)
            with public_build.open("a") as stream:
                stream.write(public_anchors)
            # ABI24 extends the gesture overlay's delegate edits.
            for relative, old, _ in force_click_patches():
                if relative == force_click_delegate:
                    continue
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            for relative, old, _ in pip_patches():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")

            for relative, old, _ in [*extension_install_patches(), *extension_inventory_patches(), *background_pages_patches(), *extension_navigation_patches(), *extension_tabs_patches(), *http_auth_patches(), *consent_patches()]:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            # ABI22 extends the ABI21 edits: anchors inside their insertions come from them.
            inserted = "".join(new for _, _, new in [*extension_tabs_patches(), *http_auth_patches()])
            for relative, old, _ in [*extension_windows_patches(), *unattended_prompts_patches()]:
                if old in inserted:
                    continue
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            for relative, old, _ in [*bangs_patches(), *passkey_window_patches(), *passkey_sheet_patches(), *services_patches(), *developer_world_patches(), *password_manager_patches(), *autofill_suggestions_patches(), *link_navigation_patches(), *external_link_patches(), *webstore_install_patches(), *badge_patches(), *startup_metrics_patches(), *component_updates_patches(), *safe_storage_patches()]:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            append_audio_volume_anchors(root)
            for relative, old, _ in [*session_cookies_patches(), *native_messaging_patches(), *extension_uninstall_patches(),
                                     # The unbreak list's line is anchored on a line the patch before it writes,
                                     # so an upstream tree doesn't have that anchor.
                                     *(patch for patch in content_blocking_patches() if patch[1] != CONTENT_BLOCKING_LIST_INPUT),
                                     # DEV-1563: what arx.js uses of uBlock has to be there.
                                     *((relative, definition, None)
                                       for relative, definitions in CONTENT_BLOCKING_UPSTREAM_USES.items()
                                       for definition in definitions),
                                     *private_extension_routing_patches(), *notification_patches(), *protected_media_patches(), *device_chooser_patches(), *http_auth_prompt_patches(), *cast_patches(), *live_connection_patches(), *bfcache_media_session_patches(), *dark_pages_patches(), *widevine_answer_patches(), *file_stream_guard_patches(), *occluded_frame_patches(), *hidden_frame_patches(), *translucent_backgrounds_patches(), *popup_blocker_patches(), *user_data_dir_key_patches(),
                                     # DEV-1562: page tones share one upstream anchor with dark pages, written once.
                                     *(patch for patch in page_tones_patches()
                                       if patch[:2] not in {dark[:2] for dark in dark_pages_patches()}),
                                     # DEV-1144: the page media overlay's renderer anchors come from inspection_overlay.py.
                                     *page_media_overlay.upstream_patches(),
                                     # DEV-1193: pages' refused chrome:// links.
                                     *browser_scheme_link_overlay.patches(),
                                     # DEV-1240: extension windows in Little Arx.
                                     *extension_window_create_patches(),
                                     # DEV-1314: an extension's own tab in Little Arx.
                                     *extension_tab_create_patches(),
                                     # DEV-1489: chrome.action.openPopup in Arx.
                                     *extension_action_open_popup_patches()]:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                with path.open("a") as stream:
                    stream.write(old + "\n")
            # Grit's message ids, stood in by a stable hash: the branding pass renames a message
            # and its translations' ids, and the fake tree has no Chromium checkout.
            extern = root / "tools/grit/grit/extern"
            extern.mkdir(parents=True, exist_ok=True)
            (root / "tools/grit/grit/__init__.py").write_text("")
            (extern / "__init__.py").write_text("")
            (extern / "tclib.py").write_text(
                "import hashlib\n\ndef GenerateMessageId(text, meaning=''):\n"
                "    return str(int(hashlib.sha1((meaning + '|' + text).encode()).hexdigest()[:12], 16))\n"
            )
            # A string file the anchors made is XML in a real tree; the branding pass parses it.
            for path in root.rglob("*"):
                if path.suffix in (".grd", ".grdp", ".xtb") and not path.read_text().lstrip().startswith("<"):
                    path.write_text("<grit-part>\n<message name=\"IDS_ANCHORS\">\n" + path.read_text() + "</message>\n</grit-part>\n")
            apply(root)
            first = {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}
            apply(root)
            # A tree another branch built keeps its exports: one this bridge doesn't define fails the
            # link, so the overlay drops it and keeps Chromium's own.
            exports_path = root / "chrome/app/framework.exports"
            exports_path.write_text(exports_path.read_text() + "_ArxEngineFromAnotherBranch\n")
            apply(root)
            second = {path.relative_to(root): path.read_bytes() for path in root.rglob("*") if path.is_file()}
            self.assertEqual(first, second)
            media = (root / "chrome/browser/media/chrome_media_session_client.cc").read_text()
            self.assertIn("return browser_context->IsOffTheRecord();", media)
            self.assertNotIn("IsPrimaryOTRProfileWithRegularParent", media)
            manager = (root / "chrome/browser/picture_in_picture/picture_in_picture_window_manager.cc").read_text()
            self.assertIn("initiator_activation_callback_.Run", manager)
            self.assertIn("CloseAndFocusInitiator();", manager)
            self.assertIn("Close(/*should_pause_video=*/false)", manager)
            delegate = (root / "chrome/browser/devtools/chrome_devtools_manager_delegate.cc").read_text()
            # DEV-785: Arx pages are DevTools "page" targets; the key is defined once.
            self.assertEqual(delegate.count("GetUserData(arx::DevToolsPageKey())"), 1)
            self.assertEqual(delegate.count("const void* arx::DevToolsPageKey()"), 1)
            manager_path = root / "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
            manager_path.write_text(manager_path.read_text().replace("  void FocusInitiator();", "  void DifferentUpstreamAPI();"))
            with self.assertRaisesRegex(ValueError, "overlay anchor changed"):
                apply_media_activation(root)
            for native in (PACKAGE / "Native").iterdir():
                if native.suffix in {".h", ".mm", ".gn"}:
                    self.assertEqual(native.read_bytes(), (root / "chrome/browser/arx" / native.name).read_bytes())
            branding = (root / "chrome/app/theme/chromium/BRANDING").read_text()
            self.assertIn("MAC_BUNDLE_ID=dev.capturecontext.arx\n", branding)
            self.assertIn("MAC_TEAM_ID=\n", branding)
            self.assertNotIn("S4Q33XPHB4", branding)
            # The exports the app looks up outside the ABI table (overlay.EXTRA_EXPORTS).
            exports = (root / "chrome/app/framework.exports").read_text().splitlines()
            self.assertEqual(exports, ["_ChromeMain", "_ArxEngineGetAPI", *EXTRA_EXPORTS])
            self.assertEqual(exports_path.read_text().splitlines(), ["_ChromeMain", "_ArxEngineGetAPI", *EXTRA_EXPORTS])
            # DEV-1144: the page media agent is created once, after the inspection Inspector.
            renderer = (root / "chrome/renderer/chrome_content_renderer_client.cc").read_text()
            self.assertEqual(renderer.count("new arx::page_media::PageMediaAgent(render_frame);"), 1)
            self.assertEqual(renderer.count("new arx::inspection::Inspector(render_frame);"), 1)
            badges = (root / "chrome/browser/badging/badge_manager.cc").read_text()
            self.assertEqual(badges.count("arx::PageBadgeChanged"), 1)
            self.assertIn('"Arx Storage Key"', (root / "components/os_crypt/common/keychain_password_mac.mm").read_text())


class PageSelectionBridgeTests(unittest.TestCase):
    def test_the_selection_never_comes_from_a_field_a_private_page_or_a_page_off_the_web(self):
        # DEV-1518: AI commands attach the page's selected text. A selection in an editable element
        # is a field's value (a password, say), so the engine answers nothing for it.
        native = (Path(__file__).resolve().parents[2] / "Packages/engine/Native/engine_bridge.mm").read_text()
        body = native[native.index("std::string PageSelection(uint64_t id) {"):]
        body = body[:body.index("\n}\n")]
        self.assertIn("IsOffTheRecord()) return {};", body)
        self.assertIn("SchemeIsHTTPOrHTTPS()) return {};", body)
        self.assertIn("IsFocusedElementEditable()) return {};", body)
        self.assertLess(body.index("IsFocusedElementEditable"), body.index("GetSelectedText"))
        self.assertNotIn("ExecuteJavaScript", body)

    def test_the_selection_export_is_listed(self):
        from Scripts.engine.overlay import EXTRA_EXPORTS
        self.assertIn("_ArxEngineCopyPageSelection", EXTRA_EXPORTS)


class EngineExportListTests(unittest.TestCase):
    def test_every_function_a_native_header_declares_is_exported(self):
        # The Mach-O export list wins over default visibility: a bridge function left out of
        # overlay.EXTRA_EXPORTS builds, but the app can't find it, and the feature quietly falls
        # back to Chrome's own UI. That is how the passkey sheet first shipped (DEV-1442).
        import re
        from Scripts.engine.overlay import EXTRA_EXPORTS

        native = Path(__file__).resolve().parents[2] / "Packages/engine/Native"
        missing = []
        for header in sorted(native.glob("*.h")):
            for match in re.finditer(r"^[A-Za-z_][\w \*]*?\b(ArxEngine\w+)\(", header.read_text(), re.M):
                if f"_{match.group(1)}" not in EXTRA_EXPORTS:
                    missing.append(f"{header.name}: {match.group(1)}")
        self.assertEqual(missing, [])

    def test_every_function_the_app_looks_up_is_exported(self):
        # DEV-1497: ArxEngineSetPageSharedHistory and ArxEngineSetSharedHistoryHandler are declared
        # in no header, so the test above missed them; dlsym found neither and a Chromium page's
        # swipe never reached the tab's WebKit page. Every engine name the Swift side spells out
        # must be in the export list.
        import re
        from Scripts.engine.overlay import EXTRA_EXPORTS

        sources = Path(__file__).resolve().parents[2] / "Packages/engine/Sources"
        names = set()
        for swift in sources.rglob("*.swift"):
            names.update(re.findall(r'"(ArxEngine\w+)"', swift.read_text()))
        self.assertIn("ArxEngineSetPageSharedHistory", names)
        self.assertIn("ArxEngineSetSharedHistoryHandler", names)
        exported = {"_ArxEngineGetAPI", *EXTRA_EXPORTS}
        self.assertEqual(sorted(name for name in names if f"_{name}" not in exported), [])


if __name__ == "__main__":
    unittest.main()
