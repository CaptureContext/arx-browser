#include <algorithm>
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <string>
#include <string_view>
#include <vector>
#include "extension_install_revisions.h"
namespace extensions {
using ExtensionId = std::string;
struct Extension {
  std::string id_;
  const std::string& id() const { return id_; }
};
enum UnloadedExtensionReason { kUnload };
enum UninstallReason { kUninstall };
using DisableReasonSet = std::vector<int>;
}
namespace content { struct BrowserContext {}; }
namespace base { using FilePath = std::string; }
uint64_t NextRevision() { static uint64_t revision = 0; return ++revision; }
using extensions::ExtensionId;
using arx::ExtensionInstallRevisions;
struct LegacyObserver {
  int changes = 0;
  virtual ~LegacyObserver() = default;
  virtual void OnExtensionPrefsUpdated(const extensions::ExtensionId&) { ++changes; }
  // DEFAULT_FORWARDING
};
struct Inventory {
  Inventory() { install_revisions_.Visible(revision_); }
  uint64_t revision_ = NextRevision();
  ExtensionInstallRevisions install_revisions_;
  std::string last_json_;
  base::FilePath last_fixture_path_;
  bool owned_fixture_ = false;
  size_t diagnostic_count_ = 0;
  std::optional<std::string> snapshot = "ordinary metadata";
  int reads = 0;
  std::optional<std::string> Read(const base::FilePath& fixture_path) {
    last_fixture_path_ = fixture_path;
    ++reads;
    auto json = snapshot;
    if (!json) return std::nullopt;
    // READ_TAIL
  // OBSERVERS
  // CHANGED
};
int main() {
  LegacyObserver legacy;
  legacy.OnExtensionPrefUpdated("id", "active_bit");
  assert(legacy.changes == 1); // existing observers still see exactly one
  legacy.OnExtensionPrefUpdated("id", "granted_permissions.api");
  assert(legacy.changes == 2);
  legacy.OnExtensionPrefsUpdated("id");
  assert(legacy.changes == 3);
  Inventory inventory;
  assert(inventory.Read("exact owned fixture"));
  const auto initial = inventory.revision_;
  for (const auto* noise : {"active_bit", "running", "is_active"}) {
    inventory.OnExtensionPrefUpdated("id", noise);
    inventory.OnExtensionPrefUpdated("id", noise); // same-value write also quiet
    assert(inventory.revision_ == initial);
    assert(inventory.last_fixture_path_ == "exact owned fixture");
  }
  // Hidden security keys are NOT in public metadata. Both legs of an ABA still
  // invalidate, as do unknown/empty keys and legacy key-less notifications.
  for (const auto* key : {"granted_permissions.api", "desired_active_permissions.explicit_host",
       "runtime_granted_permissions.api", "withholding_permissions", "incognito", "allow_file_access",
       "disable_reasons", "manifest", "active_bit.suffix", "unknown", ""}) {
    auto revision = inventory.revision_;
    inventory.OnExtensionPrefUpdated("id", key);
    assert(inventory.revision_ != revision);
    revision = inventory.revision_;
    inventory.OnExtensionPrefUpdated("id", key);
    assert(inventory.revision_ != revision && inventory.snapshot == "ordinary metadata");
  }
  auto revision = inventory.revision_;
  inventory.OnExtensionPrefsUpdated("id"); assert(inventory.revision_ != revision);
  // Every dedicated registry/permission observer stays unconditional even if
  // a transition returns to the same serialized state before the next read.
  auto changed = [&](auto action) {
    auto before = inventory.revision_; action(); assert(inventory.revision_ != before);
    before = inventory.revision_; action(); assert(inventory.revision_ != before);
  };
  changed([&] { inventory.OnExtensionLoaded(nullptr, nullptr); });
  changed([&] { inventory.OnExtensionReady(nullptr, nullptr); });
  changed([&] { inventory.OnExtensionUnloaded(nullptr, nullptr, extensions::kUnload); });
  changed([&] { inventory.OnExtensionEnabled(nullptr, nullptr); });
  changed([&] { inventory.OnExtensionInstalled(nullptr, nullptr, false); });
  changed([&] { inventory.OnExtensionUninstalled(nullptr, nullptr, extensions::kUninstall); });
  changed([&] { inventory.OnExtensionDisableReasonsChanged("id", {}); });
  changed([&] { inventory.OnExtensionRuntimePermissionsChanged("id"); });
  revision = inventory.revision_;
  inventory.snapshot = "changed policy metadata";
  inventory.OnExtensionPrefUpdated("id", "active_bit");
  assert(inventory.revision_ != revision);
  revision = inventory.revision_;
  inventory.snapshot.reset();
  inventory.OnExtensionPrefUpdated("id", "running");
  assert(inventory.revision_ != revision); // failed bounded read is fail closed
  Inventory diagnostics; diagnostics.owned_fixture_ = true;
  for (int i = 0; i < 100; ++i)
    diagnostics.OnExtensionPrefUpdated("id", "\n" + std::string(200, 'x'));
  assert(diagnostics.diagnostic_count_ == 64);

  // DEV-1270. The prompt is bound to a revision the app was given; then, just
  // after the profile starts, Chrome disables and re-enables its component
  // extension before the person clicks Install.
  Inventory fresh;
  assert(fresh.Read("profile"));
  const auto prompt = fresh.Issue();
  const extensions::Extension component{"component"};
  fresh.OnExtensionDisableReasonsChanged("component", {1});
  fresh.OnExtensionPrefUpdated("component", "disable_reasons");
  fresh.OnExtensionPrefUpdated("component", "disable_reason_by_extension_id");
  fresh.OnExtensionUnloaded(nullptr, &component, extensions::kUnload);
  fresh.OnExtensionPrefUpdated("component", "active_permissions.api");
  fresh.OnExtensionPrefsUpdated("component");
  fresh.OnExtensionRuntimePermissionsChanged("component");
  fresh.OnExtensionLoaded(nullptr, &component);
  fresh.OnExtensionReady(nullptr, &component);
  fresh.OnExtensionEnabled(nullptr, &component);
  fresh.OnExtensionDisableReasonsChanged("component", {});
  assert(fresh.revision_ != prompt); // views and actions still see every event
  assert(fresh.Read("profile")); // the visible list is back where it was
  assert(fresh.InstallCurrent(prompt, "candidate")); // the click installs
  assert(fresh.InstallCurrent(prompt, "")); // before the candidate is known too
  assert(!fresh.InstallCurrent(prompt, "component"));

  // Update guard: any event for the install's own target, ABA included.
  const auto update = fresh.Issue();
  fresh.OnExtensionPrefUpdated("target", "granted_permissions.api");
  fresh.OnExtensionPrefUpdated("target", "granted_permissions.api");
  assert(fresh.Read("profile"));
  assert(!fresh.InstallCurrent(update, "target"));
  assert(fresh.InstallCurrent(update, "candidate"));
  for (auto event : std::vector<void (*)(Inventory&)>{
           [](Inventory& i) { i.OnExtensionPrefsUpdated("target"); },
           [](Inventory& i) { i.OnExtensionRuntimePermissionsChanged("target"); },
           [](Inventory& i) { i.OnExtensionDisableReasonsChanged("target", {}); },
           [](Inventory& i) { const extensions::Extension e{"target"}; i.OnExtensionLoaded(nullptr, &e); },
           [](Inventory& i) { const extensions::Extension e{"target"}; i.OnExtensionInstalled(nullptr, &e, false); },
           [](Inventory& i) { const extensions::Extension e{"target"}; i.OnExtensionUninstalled(nullptr, &e, extensions::kUninstall); }}) {
    assert(fresh.Read("profile"));
    const auto bound = fresh.Issue();
    event(fresh);
    assert(fresh.Read("profile"));
    assert(!fresh.InstallCurrent(bound, "target"));
    assert(fresh.InstallCurrent(bound, "other"));
  }
  // Operational keys stay quiet for the target as well.
  const auto quiet = fresh.Issue();
  fresh.OnExtensionPrefUpdated("target", "active_bit");
  assert(fresh.InstallCurrent(quiet, "target"));

  // A visible change, or a failed snapshot, makes every install stale.
  const auto shown = fresh.Issue();
  fresh.snapshot = "another extension appeared";
  assert(fresh.Read("profile"));
  assert(!fresh.InstallCurrent(shown, "candidate") && !fresh.InstallCurrent(shown, ""));
  const auto failing = fresh.Issue();
  fresh.snapshot.reset();
  fresh.OnExtensionPrefUpdated("other", "running");
  fresh.snapshot = "another extension appeared";
  assert(fresh.Read("profile"));
  assert(!fresh.InstallCurrent(failing, "candidate"));

  // Only revisions this inventory reported count: never one it didn't issue,
  // nor one from another profile's inventory or an earlier one of this profile.
  assert(!fresh.InstallCurrent(0, "candidate"));
  assert(!fresh.InstallCurrent(fresh.revision_ + 1, "candidate"));
  fresh.OnExtensionPrefsUpdated("other");
  assert(!fresh.InstallCurrent(fresh.revision_, "candidate")); // current but never issued
  Inventory other;
  assert(other.Read("other profile"));
  const auto foreign = other.Issue();
  assert(fresh.Read("profile"));
  assert(!fresh.InstallCurrent(foreign, "candidate"));
  assert(other.InstallCurrent(foreign, "candidate"));
}
