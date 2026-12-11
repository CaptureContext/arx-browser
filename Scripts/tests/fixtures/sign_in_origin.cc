// Runs Packages/engine/Native/sign_in_origin.h (DEV-1530) on its own.
// No Chromium: `loopback` is what net::IsLocalhost answers for each URL, per
// net/base/url_util.cc (an IP literal that is loopback, or localhost and
// *.localhost).
#include "sign_in_origin.h"

#include <cstdio>

namespace {
struct Case {
  const char* url;
  const char* scheme;
  const char* host;
  bool loopback;
  bool asks;
};

constexpr Case kCases[] = {
    {"https://example.com", "https", "example.com", false, true},
    {"https://localhost:8443", "https", "localhost", true, true},
    {"http://localhost:3200", "http", "localhost", true, true},
    {"http://127.0.0.1", "http", "127.0.0.1", true, true},
    {"http://127.8.9.10:8080", "http", "127.8.9.10", true, true},
    {"http://[::1]:5173", "http", "[::1]", true, true},
    {"http://app.localhost", "http", "app.localhost", true, true},
    {"http://192.168.1.10", "http", "192.168.1.10", false, false},
    {"http://10.0.0.2:3000", "http", "10.0.0.2", false, false},
    {"http://example.com", "http", "example.com", false, false},
    {"http://localhost.example.com", "http", "localhost.example.com", false, false},
    {"file:///Users/me/login.html", "file", "", false, false},
    {"ftp://localhost", "ftp", "localhost", true, false},
    {"chrome-extension://abcdefghijklmnop", "chrome-extension", "abcdefghijklmnop", false, false},
    {"https:// (empty host)", "https", "", false, false},
};
}  // namespace

int main() {
  int failures = 0;
  for (const Case& c : kCases) {
    if (arx::AsksSignInProviders(c.scheme, c.host, c.loopback) != c.asks) {
      std::printf("FAILED: %s should %s\n", c.url, c.asks ? "ask" : "not ask");
      ++failures;
    }
  }
  return failures ? 1 : 0;
}
