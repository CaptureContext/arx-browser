"""DEV-1270: which inventory revisions an extension install may be accepted against."""
from pathlib import Path
import subprocess
import tempfile
import unittest

from Scripts.engine.config import PACKAGE


class ExtensionInstallRevisionsTests(unittest.TestCase):
    def test_scoped_staleness_and_bounds_fail_closed(self):
        source = r'''#include "extension_install_revisions.h"
#include <cassert>
#include <string>
int main() {
  using arx::ExtensionInstallRevisions;
  ExtensionInstallRevisions revisions;
  revisions.Visible(1);
  assert(!revisions.Current(1, "")); // never issued
  revisions.Issued(1);
  assert(revisions.Current(1, "") && revisions.Current(1, "a"));
  assert(!revisions.Current(0, ""));

  // Another extension's events don't touch an install of "a"; its own do.
  revisions.Touched("b", 2);
  revisions.Touched("b", 3);
  assert(revisions.Current(1, "a") && revisions.Current(1, ""));
  assert(!revisions.Current(1, "b"));
  revisions.Issued(3);
  assert(revisions.Current(3, "b")); // the app saw the state after the event
  revisions.Touched("a", 4);
  assert(!revisions.Current(3, "a") && revisions.Current(3, "b"));

  // An empty ID is treated as a visible change.
  revisions.Issued(4);
  revisions.Touched("", 5);
  assert(!revisions.Current(4, "") && !revisions.Current(4, "c"));

  // A visible change drops everything before it, and revisions issued before
  // it are never accepted again.
  revisions.Issued(5);
  revisions.Visible(6);
  assert(!revisions.Current(5, ""));
  revisions.Issued(5); // late report of an older revision
  assert(!revisions.Current(5, ""));
  revisions.Issued(6);
  assert(revisions.Current(6, "a") && revisions.Current(6, "b"));
  revisions.Visible(5); // never moves back
  assert(revisions.Current(6, ""));

  // Bounded issued revisions: the oldest fall out and become stale.
  uint64_t next = 7;
  const uint64_t first = next;
  for (size_t i = 0; i < ExtensionInstallRevisions::kMaximumIssued + 1; ++i) revisions.Issued(next++);
  assert(!revisions.Current(first, "") && !revisions.Current(6, ""));
  assert(revisions.Current(first + 1, "") && revisions.Current(next - 1, ""));

  // Bounded touched extensions: past the limit an event counts as visible.
  const uint64_t bound = next - 1;
  for (size_t i = 0; i < ExtensionInstallRevisions::kMaximumTouched; ++i)
    revisions.Touched("id" + std::to_string(i), next++);
  assert(revisions.Current(bound, "a") && !revisions.Current(bound, "id0"));
  revisions.Touched("one too many", next++);
  assert(!revisions.Current(bound, "a") && !revisions.Current(bound, ""));
}
'''
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "test.cc").write_text(source)
            built = subprocess.run(["xcrun", "clang++", "-std=c++20", "-Wall", "-Wextra", "-Werror",
                "-fsanitize=address,undefined", "-I", str(PACKAGE / "Native"),
                str(root / "test.cc"), "-o", str(root / "test")], capture_output=True, text=True, timeout=30)
            self.assertEqual(built.returncode, 0, built.stderr)
            ran = subprocess.run([str(root / "test")], capture_output=True, text=True, timeout=10)
            self.assertEqual(ran.returncode, 0, ran.stderr)


if __name__ == "__main__":
    unittest.main()
