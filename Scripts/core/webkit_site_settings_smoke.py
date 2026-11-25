"""A WebKit page's location, notifications and clipboard reads follow the profile's site settings.

The app smoke's overnight `webkit-site-settings` phase. Set `ARX_SMOKE_OVERNIGHT=1` for
`make app-smoke` to run it: it moves a page to WebKit, which starts WebKit's own processes.

The app (`WebKitSiteSettingsSmoke`) lists `localhost` for WebKit and opens
`webkit-site-settings.html` there, with a fixed position in place of Core Location, a recorder in
place of Notification Center and a pasteboard of its own, so it never depends on Location Services
or notification permission being granted to Arx Dev. Location set to ask shows Arx's prompt, which
is answered Allow, and the page gets the position. Notifications blocked are denied with no prompt;
allowed in the site settings, the page's `Notification.permission` turns `granted`, its
notification posts, and a click fires its `click` and shows the tab. The clipboard set to ask shows
the prompt, which is answered Block: the page hears `NotAllowedError`, then again with no prompt.
The phase removes the site's settings and opens the page's unlisted `127.0.0.1` address, which
moves the tab back to Chromium.
"""

import os

PAGE = "webkit-site-settings.html"
MARKER = "ARX_WEBKIT_SITE_SETTINGS_SMOKE_SUCCESS"
STAGES = (
    "ARX_WEBKIT_SITE_SETTINGS_SMOKE in WebKit",
    "ARX_WEBKIT_SITE_SETTINGS_SMOKE location allowed",
    "ARX_WEBKIT_SITE_SETTINGS_SMOKE notification shown and clicked",
    "ARX_WEBKIT_SITE_SETTINGS_SMOKE clipboard blocked",
)

DOCUMENT = (
    "<!doctype html><meta charset=\"utf-8\"><title>WebKit site settings</title>"
    "<style>body{font:24px system-ui;padding:48px}</style>"
    "<h1>WebKit site settings</h1>"
    "<script>"
    "window.locate = () => navigator.geolocation.getCurrentPosition("
    "position => { document.title = 'located ' + position.coords.latitude + ',' + position.coords.longitude; },"
    "error => { document.title = 'location error ' + error.code; });"
    # Denied first; the page then watches for the settings to allow it.
    "window.askNotifications = () => Notification.requestPermission().then(answer => {"
    "document.title = 'notifications ' + answer;"
    "const watch = setInterval(() => { if (Notification.permission === 'granted') {"
    "clearInterval(watch); document.title = 'notifications granted'; } }, 200); });"
    "window.notify = () => { const notification = new Notification('WebKit site settings', { body: 'From the smoke' });"
    "notification.onshow = () => { document.title = 'notification shown'; };"
    "notification.onerror = () => { document.title = 'notification error'; };"
    "notification.onclick = () => { document.title = 'notification clicked'; }; };"
    "window.paste = () => navigator.clipboard.readText()"
    ".then(text => { document.title = 'pasted ' + text; })"
    ".catch(error => { document.title = error.name; });"
    "</script>"
)


def enabled(environment=os.environ):
    return environment.get("ARX_SMOKE_OVERNIGHT") == "1"


def prepare(root):
    with (root / PAGE).open("x") as page:
        page.write(DOCUMENT)
    return {"ARX_WEBKIT_SITE_SETTINGS_SMOKE": "1"}


def verify(stdout):
    lines = stdout.splitlines()
    for marker in STAGES + (MARKER,):
        if marker not in lines:
            raise ValueError("WebKit site settings smoke did not complete: " + marker)
