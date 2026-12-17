"""make source-paths-check: no shipped binary names the build Mac's folders (DEV-1559).

Swift's `#filePath` is the absolute path the compiler was given, and Point-Free's libraries take
it as a default argument almost everywhere (`@Dependency`, `reportIssue`, TCA's reducers, the
sharing keys). Every call site then leaves a string such as `/Users/<name>/…/arx-browser/Packages/…
/File.swift` in the binary: the build Mac's user name, its folder layout and the internal module
and file names. Swift's `-file-prefix-map` remaps debug, coverage and index info only, not these
literals, and the call sites are in dependencies too.

So the release build rewrites them after the build, before signing: `scrub` replaces the checkout's
path (and then the home folder's) in every Mach-O of the staged app with a relative path of the
same length, `././././…/Packages/…/File.swift`. A literal's length is compiled into the code that
uses it, so the replacement keeps it; the strings only label issue reports and assertions.

`check` then fails when any Mach-O still holds a home-folder (`/Users/<name>`) or external-volume
(`/Volumes/<name>`) path. macOS's own layout (`/System/Volumes/…`, `/Users/Shared`) doesn't count.
`make dmg`, `make install` and `make update` run both on the staged app; `make source-paths-check`
runs the check on any app, folder or binary.
"""

import argparse
import os
import re
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from .core.paths import ROOT


MACHO_MAGIC = {
    b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xfe\xed\xfa\xce",
    b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca", b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca",
}
# `/Users/<name>` or `/Volumes/<name>` where the path starts: not after another path component,
# as in `/System/Volumes/Data`.
LEAK = re.compile(rb"(?<![A-Za-z0-9._~/-])/(Users|Volumes)/([^\x00-\x20/\"'()]+)[\x21-\x7e]*")
# Folders every Mac has, which name nobody.
SHARED = {(b"Users", b"Shared")}
# The default target of make source-paths-check.
RELEASE_APP = ROOT / "build/release/Arx.app"


@dataclass(frozen=True)
class Leak:
    binary: Path
    count: int
    samples: tuple


def is_macho(path):
    try:
        with path.open("rb") as source:
            return source.read(4) in MACHO_MAGIC
    except OSError:
        return False


def machos(target):
    """Every Mach-O file at or under `target`, without following links."""
    target = Path(target)
    if target.is_file():
        return [target] if is_macho(target) else []
    found = []
    for directory, _, names in os.walk(target):
        for name in names:
            path = Path(directory) / name
            if not path.is_symlink() and is_macho(path):
                found.append(path)
    return sorted(found)


def redact(path):
    """A found path without the user or volume name, for logs and reports."""
    return re.sub(r"^/(Users|Volumes)/[^/]+", lambda match: f"/{match.group(1)}/…", path)


def leaks_in(data):
    """The home-folder and external-volume paths in a binary's bytes."""
    found = []
    for match in LEAK.finditer(data):
        if (match.group(1), match.group(2)) in SHARED:
            continue
        found.append(match.group(0).decode("ascii", "replace"))
    return found


def neutral(length):
    """A relative path of exactly `length` characters that names no folder: `./././.`."""
    return ("./" * length)[:length]


def prefixes(root=ROOT, home=None):
    """The folders to rewrite, longest first: the checkout as given and as resolved, where the
    package checkouts and the forks live too, then the home folder for anything else in it."""
    home = Path(home or Path.home())
    candidates = {str(Path(root)), str(Path(root).resolve()), str(home), str(home.resolve())}
    return sorted((value for value in candidates if value not in ("", "/")), key=len, reverse=True)


def scrub_bytes(data, folders):
    """`data` with each `folder/` replaced by a same-length relative path, and how many."""
    total = 0
    for folder in folders:
        prefix = folder.encode() + b"/"
        count = data.count(prefix)
        if count:
            data = data.replace(prefix, neutral(len(folder)).encode() + b"/")
            total += count
    return data, total


def scrub(target, folders=None):
    """Rewrites the build folders out of every Mach-O under `target`, before it is signed.
    Returns {binary: replacements} for the binaries it changed."""
    folders = prefixes() if folders is None else folders
    changed = {}
    for path in machos(target):
        data = path.read_bytes()
        scrubbed, count = scrub_bytes(data, folders)
        if count:
            mode = path.stat().st_mode
            path.write_bytes(scrubbed)
            os.chmod(path, mode)
            changed[path] = count
    return changed


def find(target):
    """A `Leak` for each Mach-O under `target` that names a home folder or external volume."""
    found = []
    for path in machos(target):
        hits = leaks_in(path.read_bytes())
        if hits:
            samples = tuple(text for text, _ in Counter(redact(hit) for hit in hits).most_common(3))
            found.append(Leak(path, len(hits), samples))
    return found


def report(target, found):
    target = Path(target)
    lines = []
    for leak in found:
        name = leak.binary.relative_to(target) if leak.binary != target and target.is_dir() else leak.binary.name
        lines.append(f"{leak.count:6d}  {name}")
        lines += [f"        {sample[:160]}" for sample in leak.samples]
    return lines


def check(target):
    """Fails when a Mach-O under `target` holds a home-folder or external-volume path."""
    target = Path(target)
    if not target.exists():
        raise ValueError(f"Nothing to check at {target}")
    binaries = machos(target)
    if not binaries:
        raise ValueError(f"No Mach-O binaries at {target}")
    found = find(target)
    if found:
        total = sum(leak.count for leak in found)
        raise ValueError(
            f"{total} build-machine paths in {len(found)} of {len(binaries)} binaries in {target.name} (DEV-1559):\n"
            + "\n".join(report(target, found))
        )
    print(f"{target.name}: no build-machine paths in {len(binaries)} binaries", flush=True)


def prepare(app):
    """The release build's step: rewrite the build folders out of the staged app, then check it."""
    changed = scrub(app)
    if changed:
        print(f"Rewrote {sum(changed.values())} build-machine paths in {len(changed)} binaries (DEV-1559)", flush=True)
    check(app)


def main(arguments=()):
    options = argparse.ArgumentParser(
        prog="make source-paths-check",
        description="Fail when a shipped binary names a home folder or external volume (DEV-1559).",
    )
    options.add_argument("targets", nargs="*", type=Path, help=f"apps, folders or binaries (default: {RELEASE_APP.relative_to(ROOT)})")
    options.add_argument("--counts", action="store_true", help="list the hits per binary without failing")
    options = options.parse_args(list(arguments))
    problems = []
    for target in options.targets or [RELEASE_APP]:
        if options.counts:
            found = find(target)
            print(f"{target.name}: {sum(leak.count for leak in found)} hits in {len(found)} of {len(machos(target))} binaries")
            print("\n".join(report(target, found)))
            continue
        try:
            check(target)
        except ValueError as error:
            problems.append(str(error))
    if problems:
        raise ValueError("\n".join(problems))
