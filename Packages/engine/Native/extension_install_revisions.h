#ifndef ARX_EXTENSION_INSTALL_REVISIONS_H_
#define ARX_EXTENSION_INSTALL_REVISIONS_H_

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <iterator>
#include <map>
#include <set>
#include <string>

namespace arx {
// DEV-1270. Which inventory revisions an install may still be accepted against.
//
// An inventory's revision moves on every registry and prefs event for any
// extension in the profile, so the app's views and actions never act on state
// the person didn't see. An install is narrower. The person approves one
// package, and that package is bound by the prompt's own authority (digest,
// ID, version), so it only goes stale when:
//  - the visible inventory changed after the revision (or the snapshot failed),
//  - or its target extension (the one being updated, the store ID, or the
//    candidate) had any registry, prefs or permissions event after it, ABA
//    included: hidden grants never count as unchanged because the JSON is.
// Events for other extensions don't make it stale. Just after a profile starts
// Chrome disables and re-enables its component extension, and those writes
// used to refuse the person's Install click as a stale inventory.
//
// Revisions come from one process-wide increasing counter. Only a revision this
// inventory reported to the app is accepted, so another profile's revision or
// one from an earlier inventory of this profile never is. Bounded: whatever
// falls out of the bounds becomes stale, never current.
class ExtensionInstallRevisions {
 public:
  static constexpr size_t kMaximumIssued = 64;
  static constexpr size_t kMaximumTouched = 512;

  // The visible inventory changed at `revision`, or its snapshot failed:
  // every revision before it is stale for every install.
  void Visible(uint64_t revision) {
    visible_ = std::max(visible_, revision);
    issued_.erase(issued_.begin(), issued_.lower_bound(visible_));
    for (auto entry = touched_.begin(); entry != touched_.end();) {
      entry = entry->second <= visible_ ? touched_.erase(entry) : std::next(entry);
    }
  }

  // An event for one extension at `revision`.
  void Touched(const std::string& id, uint64_t revision) {
    if (id.empty()) { Visible(revision); return; }
    if (!touched_.contains(id) && touched_.size() >= kMaximumTouched) { Visible(revision); return; }
    auto& stamp = touched_[id];
    stamp = std::max(stamp, revision);
  }

  // The app was given `revision` with the inventory it describes.
  void Issued(uint64_t revision) {
    if (!revision || revision < visible_) return;
    issued_.insert(revision);
    while (issued_.size() > kMaximumIssued) issued_.erase(issued_.begin());
  }

  // Whether an install of `target` (empty when not yet known) bound to
  // `revision` may still go ahead.
  bool Current(uint64_t revision, const std::string& target) const {
    if (!revision || !issued_.contains(revision) || visible_ > revision) return false;
    if (target.empty()) return true;
    auto found = touched_.find(target);
    return found == touched_.end() || found->second <= revision;
  }

 private:
  uint64_t visible_ = 0;
  std::set<uint64_t> issued_;
  std::map<std::string, uint64_t> touched_;
};
}  // namespace arx

#endif  // ARX_EXTENSION_INSTALL_REVISIONS_H_
