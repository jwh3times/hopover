"""Bookmark and extension capture for the shared browsers.zip format."""

import configparser
import json
import os
import re
import zipfile
from html import escape
from pathlib import Path
from typing import NamedTuple
from urllib.parse import quote, urlsplit

import plan
from restore_linux import CHROMIUM_LINUX


class Profile(NamedTuple):
    browser: str
    name: str
    path: Path
    package: str


def profiles(home, errors):
    config = Path(os.environ.get("XDG_CONFIG_HOME", ""))
    if home != Path.home() or not config.is_absolute():
        config = home / ".config"
    for browser, info in CHROMIUM_LINUX.items():
        native, flatpak = info["folders"]
        for root, package in ((config / Path(native).name, "Native"), (home / flatpak, "Flatpak")):
            if not root.is_dir() or root.is_symlink():
                continue
            try:
                paths = sorted(root.iterdir())
            except OSError:
                errors.append(browser)
                continue
            for path in paths:
                if (
                    re.fullmatch(r"Default|Profile [0-9]+", path.name)
                    and path.is_dir()
                    and not path.is_symlink()
                ):
                    yield Profile(browser, path.name, path, package)
    # Check the new native location last so existing choices keep their capture keys.
    seen_paths = set()
    for root, package in (
        (home / ".mozilla/firefox", "Native"),
        (home / "snap/firefox/common/.mozilla/firefox", "Snap"),
        (home / ".var/app/org.mozilla.firefox/.mozilla/firefox", "Flatpak"),
        (config / "mozilla/firefox", "Native"),
    ):
        ini = root / "profiles.ini"
        if not ini.is_file() or ini.is_symlink() or root.is_symlink():
            continue
        profiles_ini = configparser.ConfigParser(interpolation=None, strict=False)
        try:
            profiles_ini.read_string(ini.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError, configparser.Error):
            errors.append("firefox")
            continue
        for section in profiles_ini:
            if not re.fullmatch(r"Profile\d+", section):
                continue
            entry = profiles_ini[section]
            if not entry.get("name") or not entry.get("path"):
                continue
            path = Path(entry["path"])
            if entry.get("isrelative") == "1":
                if path.is_absolute() or ".." in path.parts:
                    continue
                path = root / path
            if path.is_absolute() and path.is_dir() and not path.is_symlink():
                resolved = path.resolve()
                if resolved in seen_paths:
                    continue
                seen_paths.add(resolved)
                yield Profile("firefox", entry["name"], path, package)


def read_json(path):
    if path.is_file() and not path.is_symlink():
        return json.loads(path.read_text(encoding="utf-8-sig"))
    return {}


def bookmark_html(roots):
    lines = [
        "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
        '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">',
        "<TITLE>Bookmarks</TITLE>",
        "<H1>Bookmarks</H1>",
        "<DL><p>",
    ]
    count = 0

    def add(node, toolbar=False):
        nonlocal count
        title = escape(node.get("name") or node.get("title") or "")
        if node.get("type") in ("url", "text/x-moz-place"):
            url = escape(node.get("url") or node["uri"])
            if url.startswith("place:"):
                return
            lines.append(f'<DT><A HREF="{url}">{title or url}</A>')
            count += 1
        elif node.get("children"):
            attr = (
                ' PERSONAL_TOOLBAR_FOLDER="true"'
                if toolbar or node.get("root") == "toolbarFolder"
                else ""
            )
            lines.append(f"<DT><H3{attr}>{title}</H3><DL><p>")
            for child in node["children"]:
                add(child)
            lines.append("</DL><p>")

    for key, node in roots.items():
        add(node, key == "bookmark_bar")
    lines.append("</DL><p>")
    return count, "\n".join(lines).encode()


def store_link(ident, update_url):
    """Only link extensions whose update URL uses a known store's HTTPS endpoint."""
    if not isinstance(update_url, str):
        return ""
    try:
        url = urlsplit(update_url)
        if url.scheme != "https" or url.username is not None or url.port not in (None, 443):
            return ""
    except ValueError:
        return ""
    if url.hostname == "edge.microsoft.com":
        return f"https://microsoftedge.microsoft.com/addons/detail/{ident}"
    if url.hostname == "clients2.google.com":
        return f"https://chromewebstore.google.com/detail/{ident}"
    return ""


def chromium_extensions(path, errors):
    settings = {}
    for filename in ("Secure Preferences", "Preferences"):
        settings.update(read_json(path / filename).get("extensions", {}).get("settings", {}))
    root = path / "Extensions"
    if not root.is_dir() or root.is_symlink():
        return
    for ext in sorted(root.iterdir()):
        if ext.is_symlink() or not ext.is_dir() or not re.fullmatch("[a-p]+", ext.name):
            continue
        s = settings.get(ext.name, {})
        if (
            s.get("was_installed_by_default")
            or s.get("was_installed_by_oem")
            or s.get("location") in (5, 10)
        ):
            continue
        try:
            versions = [d for d in ext.iterdir() if d.is_dir() and not d.is_symlink()]
            if not versions:
                continue
            newest = max(versions, key=lambda d: tuple(map(int, re.findall(r"\d+", d.name))))
            manifest = read_json(newest / "manifest.json")
            if not manifest:
                continue
            name = manifest.get("name") or ext.name
            token = re.fullmatch(r"__MSG_(.+)__", name)
            locale = manifest.get("default_locale") or "en"
            if token and re.fullmatch(r"[\w-]+", locale):
                locales = newest / "_locales"
                if not locales.is_symlink() and not (locales / locale).is_symlink():
                    messages = read_json(locales / locale / "messages.json")
                    name = messages.get(token[1], {}).get("message") or name
            link = store_link(ext.name, manifest.get("update_url"))
        except (OSError, ValueError, TypeError, AttributeError, RecursionError):
            errors.append(ext.name)
            continue
        yield name, link


def chromium_bookmarks(path, files):
    own = read_json(path / "Bookmarks")
    roots = own.get("roots", {})
    count, html = bookmark_html(roots)
    if count:
        own.pop("sync_metadata", None)
        files["Bookmarks"] = json.dumps(own, ensure_ascii=False).encode()
    account = read_json(path / "AccountBookmarks").get("roots", {})
    if account:
        combined = dict(roots)
        combined["account"] = {
            "name": "Bookmarks in your account",
            "children": list(account.values()),
        }
        count, html = bookmark_html(combined)
    if count:
        files["bookmarks.html"] = html
    return count


def firefox_json(data):
    """Read Mozilla's size-prefixed LZ4 block, bounded even for a damaged match length."""
    size = int.from_bytes(data[8:12], "little")
    if data[:8] != b"mozLz40\0" or not 0 < size <= 64 * 1024 * 1024:
        raise ValueError("invalid Firefox backup header")
    pos = 12
    result = bytearray()

    def length(n):
        nonlocal pos
        if n == 15:
            while True:
                extra = data[pos]
                pos += 1
                n += extra
                if extra != 255:
                    break
        return n

    while pos < len(data):
        token = data[pos]
        pos += 1
        count = length(token >> 4)
        if pos + count > len(data) or len(result) + count > size:
            raise ValueError("invalid literal length")
        result.extend(data[pos : pos + count])
        pos += count
        if pos == len(data):
            break
        distance = int.from_bytes(data[pos : pos + 2], "little")
        pos += 2
        count = length(token & 15) + 4
        if not 0 < distance <= len(result) or len(result) + count > size:
            raise ValueError("invalid match")
        # A match can overlap itself.
        start = len(result) - distance
        chunk = result[start : start + count]
        result.extend((chunk * ((count + distance - 1) // distance))[:count])
    if len(result) != size:
        raise ValueError("incomplete Firefox backup")
    return json.loads(result)


def firefox_bookmarks(path, files):
    backups = path / "bookmarkbackups"
    if backups.is_symlink():
        return 0, None
    latest = max(
        (
            f
            for f in backups.glob("bookmarks-*.jsonlz4")
            if re.match(r"bookmarks-\d{4}-\d\d-\d\d", f.name) and not f.is_symlink() and f.is_file()
        ),
        default=None,
    )
    if latest is None:
        return 0, None
    tree = firefox_json(latest.read_bytes())
    count, html = bookmark_html(dict(enumerate(tree["children"])))
    if count:
        files["bookmarks.html"] = html
    return count, latest.name[10:20]


def firefox_extensions(path):
    for addon in read_json(path / "extensions.json").get("addons", []):
        if addon.get("location") == "app-profile" and addon.get("type") in ("extension", "theme"):
            title = (addon.get("defaultLocale") or {}).get("name") or addon["id"]
            yield (
                title,
                "https://addons.mozilla.org/firefox/addon/" + quote(addon["id"], safe="") + "/",
            )


def extension_html(extensions):
    lines = ['<!DOCTYPE html><meta charset="utf-8"><title>Extensions</title><ul>']
    for name, link in extensions:
        text = escape(name)
        if link:
            text = f'<a href="{escape(link)}">{text}</a>'
        lines.append(f"<li>{text}</li>")
    return ("\n".join(lines) + "</ul>").encode()


def capture(ex, discovered, errors):
    listed = []
    seen = set()
    for browser, profile, path, package in discovered:
        # A package's choice must survive another installation appearing or disappearing.
        original = profile if package == "Native" else f"{profile} ({package})"
        name = original
        key = f"{browser}/{name}"
        n = 2
        while key.lower() in seen:
            name = f"{original} ({n})"
            key = f"{browser}/{name}"
            n += 1
        seen.add(key.lower())
        if not ex.list_only and plan.leaves_out(ex.plan, "browsers", "browsers", key):
            continue
        files = {}
        as_of = None
        try:
            if browser == "firefox":
                count, as_of = firefox_bookmarks(path, files)
            else:
                count = chromium_bookmarks(path, files)
        except (
            OSError,
            ValueError,
            KeyError,
            TypeError,
            AttributeError,
            RecursionError,
            IndexError,
        ):
            errors.append(key)
            count = 0
            files.clear()
        try:
            extensions = list(
                firefox_extensions(path)
                if browser == "firefox"
                else chromium_extensions(path, errors)
            )
            if extensions:
                files["extensions.html"] = extension_html(extensions)
        except (OSError, ValueError, KeyError, TypeError, AttributeError, RecursionError):
            errors.append(key)
            extensions = []
        if not files:
            continue
        folder = f"profile-{len(listed)}"
        if not ex.list_only:
            with zipfile.ZipFile(
                ex.dest / "browsers.zip", "a" if listed else "w", zipfile.ZIP_DEFLATED
            ) as z:
                for filename, data in files.items():
                    z.writestr(f"{folder}/{filename}", data)
        listed.append(
            {
                "Key": key,
                "Profile": profile,
                "Browser": browser,
                "Name": name,
                "Folder": folder,
                "Bookmarks": count,
                "Importable": "Bookmarks" in files,
                "Extensions": len(extensions),
                "AsOf": as_of,
                "LeftOut": False,
                "Bytes": sum(map(len, files.values())),
            }
        )
    if listed or errors:
        status = "listed" if ex.list_only else "ok"
        if errors:
            status = "PARTIAL" if listed else "FAILED"
        size = sum(p["Bytes"] for p in listed) if ex.list_only else None
        entry = ex.save(
            "browsers",
            "browsers",
            "browsers.zip" if listed else None,
            "",
            len(listed),
            status,
            f"{len(errors)} browser read errors" if errors else "",
            size,
        )
        entry["Profiles"] = listed
