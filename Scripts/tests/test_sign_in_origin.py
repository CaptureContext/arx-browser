"""Run the sign-in providers' origin gate (DEV-1530) from sign_in_origin.h without Chromium."""

from pathlib import Path
import subprocess
import tempfile
import unittest

from Scripts.engine.overlay import PACKAGE


class SignInOriginTests(unittest.TestCase):
    def test_https_and_loopback_over_http_only(self):
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "sign-in-origin"
            compiled = subprocess.run(
                ["xcrun", "clang++", "-std=c++20", "-Wall", "-Werror",
                 "-fsanitize=address,undefined", "-fno-omit-frame-pointer",
                 "-I", str(PACKAGE / "Native"),
                 str(Path(__file__).parent / "fixtures/sign_in_origin.cc"), "-o", str(executable)],
                capture_output=True, text=True, timeout=60,
            )
            self.assertEqual(compiled.returncode, 0, compiled.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_the_bridge_asks_through_the_gate_with_chromiums_loopback_check(self):
        # The loopback set is Chromium's: the bridge passes net::IsLocalhost, the same check
        # net::IsOriginPotentiallyTrustworthy makes, and no https-only test is left beside it.
        native = (PACKAGE / "Native/autofill_bridge.mm").read_text()
        ask = native[native.index("  std::optional<Ask> SignInAsk("):native.index("  // DEV-1487: whether `field` is a sign-in field of a profile whose route")]
        self.assertIn('#include "chrome/browser/arx/sign_in_origin.h"', native)
        self.assertIn('#include "net/base/url_util.h"', native)
        self.assertIn("arx::AsksSignInProviders(origin.scheme(), origin.host(), net::IsLocalhost(origin.GetURL()))", ask)
        self.assertLess(ask.index("arx::AsksSignInProviders("), ask.index("Ask ask;"))
        self.assertNotIn("kHttpsScheme", native)
        self.assertIn('"sign_in_origin.h"', (PACKAGE / "Native/BUILD.gn").read_text())


if __name__ == "__main__":
    unittest.main()
