"""The HTTP sign-in phase's fixture server and its stage check (#8)."""

import base64
import functools
import http.server
import threading
import unittest
import urllib.error
import urllib.request

from Scripts.core import http_auth_smoke


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if not http_auth_smoke.serve(self):
            self.send_error(404)

    def log_message(self, *arguments):
        pass


class HttpAuthSmokeTests(unittest.TestCase):
    def setUp(self):
        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = f"http://127.0.0.1:{self.server.server_port}{http_auth_smoke.PATH}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def request(self, authorization=None):
        request = urllib.request.Request(self.url)
        if authorization:
            request.add_header("Authorization", authorization)
        try:
            with urllib.request.urlopen(request) as response:
                return response.status, dict(response.headers), response.read()
        except urllib.error.HTTPError as error:
            return error.code, dict(error.headers), error.read()

    def test_challenges_with_basic_until_the_right_credentials(self):
        status, headers, body = self.request()
        self.assertEqual(status, 401)
        self.assertEqual(headers["WWW-Authenticate"], 'Basic realm="Arx smoke", charset="UTF-8"')
        self.assertIn(b"Arx HTTP auth refused", body)

        wrong = "Basic " + base64.b64encode(b"arx:wrong").decode()
        self.assertEqual(self.request(wrong)[0], 401)

        status, _, body = self.request(http_auth_smoke.expected_authorization())
        self.assertEqual(status, 200)
        self.assertIn(b"Arx HTTP auth signed in", body)

    def test_the_cancel_path_never_signs_in(self):
        self.url = f"http://127.0.0.1:{self.server.server_port}{http_auth_smoke.CANCEL_PATH}"
        status, headers, _ = self.request(http_auth_smoke.expected_authorization())
        self.assertEqual(status, 401)
        self.assertIn('realm="Arx smoke cancel"', headers["WWW-Authenticate"])

    def test_other_paths_are_left_to_the_runner(self):
        with self.assertRaises(urllib.error.HTTPError) as caught:
            urllib.request.urlopen(f"http://127.0.0.1:{self.server.server_port}/index.html")
        self.assertEqual(caught.exception.code, 404)

    def test_runs_only_overnight_and_verifies_stages_in_order(self):
        self.assertFalse(http_auth_smoke.enabled({}))
        self.assertTrue(http_auth_smoke.enabled({"ARX_SMOKE_OVERNIGHT": "1"}))
        self.assertEqual(http_auth_smoke.prepare(None), {"ARX_HTTP_AUTH_SMOKE": "1"})
        complete = "\n".join(http_auth_smoke.STAGES + (http_auth_smoke.MARKER,))
        http_auth_smoke.verify("noise\n" + complete)
        with self.assertRaisesRegex(ValueError, "did not complete"):
            http_auth_smoke.verify("\n".join(reversed(http_auth_smoke.STAGES)) + "\n" + http_auth_smoke.MARKER)


if __name__ == "__main__":
    unittest.main()
