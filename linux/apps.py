#!/usr/bin/env python3
"""apps.py: the apps on a Linux PC, found by their launchers for a Back up, each with its catalog
key (GLOSSARY.md) when catalog/linux-packages.json knows it. Python 3.10+, standard library only:

    python3 linux/apps.py        # prints the apps as JSON

An app is what has a launcher, a .desktop file the menu shows, so a library or a runtime is never
listed. Each app is written as hopover.json's `apps` lists it: {"catalogKey": ..., <source>: id},
the source one of SOURCES."""

import json
import re
import shlex
import subprocess
import sys
from collections import namedtuple
from pathlib import Path

import restore_linux

CATALOG_FILE = Path(__file__).resolve().parent.parent / "catalog" / "linux-packages.json"

# Where an app comes from, the key its id is written under: a distro package's name (apt, dnf,
# pacman), a Flathub id, a snap's name, an AppImage's file name, or a launcher no package owns.
SOURCES = ("apt", "dnf", "pacman", "flatpak", "snap", "appimage", "launcher")

# Where launchers are, in the order XDG reads them, each with what put them there: a launcher in
# an earlier folder hides one with the same id in a later one. "~" is the home folder.
LAUNCHER_FOLDERS = (
    ("~/.local/share/applications", "user"),
    ("~/.local/share/flatpak/exports/share/applications", "flatpak"),
    ("var/lib/flatpak/exports/share/applications", "flatpak"),
    ("usr/local/share/applications", "system"),
    ("usr/share/applications", "system"),
    ("var/lib/snapd/desktop/applications", "snap"),
)

# The home folder's folders AppImage tools keep AppImages in (AppImageLauncher, Gear Lever).
APPIMAGE_FOLDERS = ("Applications", "AppImages")


def parse_dpkg_owner(out):
    """dpkg-query -S: "vlc: /path", "a, b: /path" or "libfoo:amd64: /path", after any
    "diversion by <package> from: /path" lines."""
    lines = [ln for ln in out.splitlines() if ln.strip() and not ln.startswith("diversion by ")]
    return lines[0].rsplit(": ", 1)[0].split(", ")[0].split(":")[0] if lines else ""


def parse_first_line(out):
    lines = out.strip().splitlines()
    return lines[0] if lines else ""


def parse_source_rpm(out):
    """rpm's %{SOURCERPM}: libreoffice-7.6.4.1-1.fc41.src.rpm, its name before version-release."""
    name = out.strip().removesuffix(".src.rpm")
    return name.rsplit("-", 2)[0] if name.count("-") >= 2 else ""


# For each package manager: who owns a file (the command, given the path last, and how to read
# its answer), and which source package a package was built from (given the package last).
OWNER_QUERY = {
    "apt": (["dpkg-query", "-S"], parse_dpkg_owner),
    "dnf": (["rpm", "-qf", "--queryformat", "%{NAME}\\n"], parse_first_line),
    "pacman": (["pacman", "-Qoq"], parse_first_line),
}
SOURCE_PACKAGE_QUERY = {
    "apt": (["dpkg-query", "-W", "-f=${source:Package}"], parse_first_line),
    "dnf": (["rpm", "-q", "--queryformat", "%{SOURCERPM}"], parse_source_rpm),
}

# One .desktop file: its XDG id, where it is, which folder kind holds it, its keys, and for a
# user's launcher, the system's launcher of the same id it stands in for.
Launcher = namedtuple("Launcher", "id path kind keys twin")


def read_launcher(path):
    """The [Desktop Entry] group of a .desktop file, as a dict."""
    keys, group = {}, None
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return {}
    for line in text.splitlines():
        line = line.strip()
        if line.startswith("["):
            group = line
        elif group == "[Desktop Entry]" and "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            keys.setdefault(k.strip(), v.strip())
    return keys


def is_shown(keys):
    """A launcher the menu shows for an application: not a link, a helper it hides, or one the
    user removed."""
    return (
        keys.get("Type") == "Application"
        and keys.get("NoDisplay", "").lower() != "true"
        and keys.get("Hidden", "").lower() != "true"
    )


def launchers(home, root):
    """The launchers the menu reads, the first of each id only. A launcher in a subfolder has the
    folder in its id, as XDG names it (wine/Programs/x.desktop is wine-Programs-x.desktop)."""
    every = []
    for folder, kind in LAUNCHER_FOLDERS:
        folder = Path(home) / folder[2:] if folder.startswith("~/") else Path(root) / folder
        files = sorted(folder.rglob("*.desktop")) if folder.is_dir() else []
        every += [(p.relative_to(folder).as_posix().replace("/", "-"), p, kind) for p in files]
    system = {}
    for ident, path, kind in every:
        if kind == "system":
            system.setdefault(ident, path)
    seen = set()
    for ident, path, kind in every:
        if ident not in seen:
            seen.add(ident)
            twin = system.get(ident) if kind == "user" else None
            yield Launcher(ident, path, kind, read_launcher(path), twin)


def ask(query, last, run):
    """A package manager's answer to `query` about `last`, read as the query reads it, or None."""
    command, read = query
    code, out = run(command + [str(last)])
    return (read(out).strip() or None) if code == 0 else None


def program(keys):
    """The program a launcher's Exec line starts, past an `env NAME=value` prefix."""
    line = keys.get("Exec", "")
    try:
        words = shlex.split(line)
    except ValueError:
        words = line.split()
    if words and Path(words[0]).name == "env":
        words = words[1:]
    while words and "=" in words[0] and not words[0].startswith("/"):
        words = words[1:]
    return words[0] if words else ""


def is_appimage(path):
    return str(path).lower().endswith(".appimage")


def source_of(launcher, system, run):
    """(source, id) for a launcher: where its app comes from, by the id that source knows it."""
    keys, starts = launcher.keys, program(launcher.keys)
    if launcher.kind == "flatpak" or keys.get("X-Flatpak"):
        return "flatpak", keys.get("X-Flatpak") or launcher.path.stem
    if launcher.kind == "snap" or keys.get("X-SnapInstanceName"):
        return "snap", keys.get("X-SnapInstanceName") or launcher.path.stem.split("_")[0]
    if is_appimage(starts):
        return "appimage", Path(starts).name
    # A launcher of the user's own that stands in for a package's starts the package's app.
    owned = launcher.twin if launcher.kind == "user" else launcher.path
    query = OWNER_QUERY.get(system.family)
    package = ask(query, owned, run) if query and owned else None
    return (system.family, package) if package else ("launcher", launcher.id)


def appimages(home):
    """AppImages kept where AppImage tools keep them, whether or not a launcher starts them."""
    for folder in APPIMAGE_FOLDERS:
        folder = Path(home) / folder
        for path in sorted(folder.iterdir()) if folder.is_dir() else []:
            if path.is_file() and is_appimage(path):
                yield path


def plain(text):
    """A name to compare whatever its case and punctuation: Proton Pass and proton-pass alike."""
    return re.sub(r"[^a-z0-9]", "", text.lower())


def appimage_app_name(file_name):
    """The app an AppImage's file name names, before its version or architecture
    (Bruno-x86_64.AppImage is Bruno)."""
    words = re.split(r"[-_. ]+", Path(file_name).stem.lower())
    name = []
    for w in words:
        if w[:1].isdigit() or w in ("x86", "x64", "amd64", "aarch64", "arm64", "linux"):
            break
        name.append(w)
    return "".join(name)


def asset_package(pattern):
    """The package a GitHub release's .deb or .rpm installs, as its asset's name begins
    (dbeaver-ce-[\\d.]+-linux-x86_64\\.deb$ installs dbeaver-ce)."""
    return re.split(r"[\[\\({^$]", pattern, maxsplit=1)[0].rstrip("-_")


class CatalogKeys:
    """catalog/linux-packages.json, asked the other way round from restore_linux.Catalog's
    lookup: which entry installs this app."""

    def __init__(self):
        self.packages = json.loads(CATALOG_FILE.read_text(encoding="utf-8"))["packages"]

    def key_for(self, source, ident, system):
        """The catalog key of the first entry that installs `ident` from `source`; else of the
        first whose name or key is the app's name, for a package, snap or AppImage no method
        names (a vendor's download, a renamed AppImage); else None."""
        if source == "snap":
            # A second install of a snap is <snap>_<instance>: the same app.
            ident = ident.split("_")[0]
        for key, entry in self.packages.items():
            for m in entry.get("methods") or []:
                if self.installs(m, source, ident, system):
                    return key
        name = appimage_app_name(ident) if source == "appimage" else plain(ident)
        if not name or source in ("flatpak", "launcher"):
            return None
        for key, entry in self.packages.items():
            if name in (plain(entry.get("name", "")), plain(key), plain(key.split(".")[-1])):
                return key
        return None

    @staticmethod
    def installs(method, source, ident, system):
        if source == "appimage":
            # The pattern names the release's file, which an AppImage keeps unless renamed.
            pattern = method.get("appimage")
            return bool(pattern) and re.search(pattern, ident, re.IGNORECASE) is not None
        if source == "flatpak":
            return method.get("flatpak") == ident
        return ident in CatalogKeys.package_names(method, source, system)

    @staticmethod
    def package_names(method, source, system):
        """The distro packages a method installs for `source` (apt, dnf, pacman); for a snap,
        what any package manager calls them, which a snap's name usually is."""
        anywhere = source == "snap"
        names = []
        if "distro" in method:
            spec = method["distro"]
            if anywhere and isinstance(spec, dict) and "any" not in spec:
                values = spec.values()
            else:
                values = [restore_linux.pick(spec, system)]
            for v in values:
                found = restore_linux.names_of(v)
                names += found[1] if found else []
        serves = {"apt": "deb", "dnf": "rpm"}.get(source)
        from_vendor = "repo" in method or anywhere or (serves is not None and serves in method)
        if from_vendor and "package" in method:
            found = restore_linux.names_of(method["package"])
            names += found[1] if found else []
        if "github" in method and (serves in method or anywhere):
            names += [asset_package(method[k]) for k in ("deb", "rpm") if k in method]
        if "aur" in method and source in ("pacman", "snap"):
            names.append(method["aur"])
        # A name with {1} in it stands for many (dotnet-sdk-{1}.0): no one package.
        return [n for n in names if n and "{" not in n]


def identify(source, ident, system, run, catalog):
    """(source, id, catalog key or None) for an app. A distro package the catalog doesn't know
    may be one part of a split package (libreoffice-writer of libreoffice): then it is the source
    package the catalog installs, by its name."""
    key = catalog.key_for(source, ident, system)
    query = SOURCE_PACKAGE_QUERY.get(source)
    if key is None and query:
        built_from = ask(query, ident, run)
        if built_from and built_from != ident:
            key = catalog.key_for(source, built_from, system)
            ident = built_from if key else ident
    return source, ident, key


def find_apps(home, system, run, root="/"):
    """The apps whose launchers are on this PC, in the order their launchers are found, then
    AppImages no launcher starts."""
    catalog = CatalogKeys()
    sources = [
        source_of(launcher, system, run)
        for launcher in launchers(home, root)
        if is_shown(launcher.keys)
    ]
    sources += [("appimage", path.name) for path in appimages(home)]
    found = []
    for source, ident, key in dict.fromkeys(
        identify(s, i, system, run, catalog) for s, i in dict.fromkeys(sources)
    ):
        found.append({"catalogKey": key, source: ident} if key else {source: ident})
    return found


def run_command(args):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return 127, ""
    return r.returncode, r.stdout


def main():
    found = find_apps(Path.home(), restore_linux.System(), run_command)
    print(json.dumps(found, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
