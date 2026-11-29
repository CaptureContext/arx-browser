"""System Settings › Desktop & Dock › Default web browser lists an app only when it handles http
and https links and opens HTML documents. Arx declared the links alone, and was missing there."""

import re
import unittest

from Scripts.core.paths import ROOT


class DefaultBrowserDeclarationTests(unittest.TestCase):
    def setUp(self):
        self.spec = (ROOT / ".xcodegen/macOS.yml").read_text()

    def test_app_handles_web_links(self):
        self.assertRegex(self.spec, r"CFBundleURLSchemes:\s*\[http, https\]")

    def test_app_opens_html_documents(self):
        match = re.search(r"^\s+CFBundleDocumentTypes:\n((?:\s+[-\w#].*\n)+?)\s+UTExportedTypeDeclarations:",
                          self.spec, re.MULTILINE)
        self.assertIsNotNone(match, "CFBundleDocumentTypes is missing from .xcodegen/macOS.yml")
        types = re.findall(r"LSItemContentTypes:\s*\[(.*)\]", match.group(1))
        self.assertIn("public.html", types)
        self.assertIn("public.xhtml", types)
