"""Tests for linux/apps.py, which finds the apps on a Linux PC by their launchers for a Back up
(#33). Each test builds a scratch filesystem root and answers the package manager's questions
through a stand-in, so they run anywhere. Standard library only, like the module:

    python3 -m unittest discover -s linux/tests
"""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import apps  # noqa: E402

UBUNTU = SimpleNamespace(id="ubuntu", base="ubuntu", family="apt")
FEDORA = SimpleNamespace(id="fedora", base="fedora", family="dnf")
ARCH = SimpleNamespace(id="arch", base="arch", family="pacman")


def launcher(name="App", **keys):
    lines = ["[Desktop Entry]", "Type=Application", f"Name={name}", "Exec=app %U"]
    lines = [ln for ln in lines if ln.split("=")[0] not in keys]
    lines += [f"{k}={v}" for k, v in keys.items()]
    return "\n".join(lines) + "\n"


class Machine:
    """A scratch filesystem root with a home in it, and a stand-in package manager that owns
    the files it is told about."""

    def __init__(self, test):
        self.root = Path(tempfile.mkdtemp(prefix="hopover-apps-"))
        test.addCleanup(shutil.rmtree, self.root, True)
        self.home = self.root / "home" / "me"
        self.home.mkdir(parents=True)
        self.owners = {}
        self.sources = {}
        self.asked = []

    def file(self, path, text=""):
        p = self.root / path.lstrip("/") if not path.startswith("~/") else self.home / path[2:]
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        return p

    def owned(self, path, text, package, source=None):
        """A launcher `package` owns, built from the source package `source` when it is split."""
        self.file(path, text)
        self.owners[path] = package
        self.sources[package] = source or package

    def run(self, args):
        """dpkg-query -S, rpm -qf and pacman -Qoq, as they answer for one file, and dpkg-query -W
        and rpm -q, as they name a package's source package."""
        self.asked.append(args)
        if args[:2] == ["dpkg-query", "-W"]:
            return 0, self.sources.get(args[-1], args[-1])
        if args[:2] == ["rpm", "-q"]:
            return 0, f"{self.sources.get(args[-1], args[-1])}-7.6.4.1-1.fc41.src.rpm\n"
        path = "/" + Path(args[-1]).relative_to(self.root).as_posix()
        package = self.owners.get(path)
        if args[0] == "dpkg-query":
            if package is None:
                return 1, ""
            return 0, f"{package}: {path}\n"
        if package is None:
            return 1, f"file {path} is not owned by any package\n" if args[0] == "rpm" else ""
        return 0, package + "\n"

    def find(self, system=UBUNTU):
        return apps.find_apps(self.home, system, self.run, root=self.root)


class DistroPackageTests(unittest.TestCase):
    def test_lists_a_distro_packages_launcher_by_its_catalog_key(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC media player"), "vlc")
        self.assertEqual(m.find(), [{"catalogKey": "VideoLAN.VLC", "apt": "vlc"}])

    def test_lists_no_library_or_helper_with_no_launcher_of_its_own_to_show(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC"), "vlc")
        hidden = launcher("GTK helper", NoDisplay="true")
        m.owned("/usr/share/applications/gtk-helper.desktop", hidden, "libgtk-3-bin")
        m.owned("/usr/share/applications/gone.desktop", launcher(Hidden="true"), "libgone0")
        m.owned("/usr/share/applications/site.desktop", launcher(Type="Link"), "site-links")
        m.owned("/usr/share/applications/no-group.desktop", "Type=Application\n", "libnogroup0")
        m.file("/usr/share/applications/README", "not a launcher")
        self.assertEqual(m.find(), [{"catalogKey": "VideoLAN.VLC", "apt": "vlc"}])

    def test_lists_a_package_with_several_launchers_once(self):
        m = Machine(self)
        for name in ("vlc", "vlc-record"):
            m.owned(f"/usr/share/applications/{name}.desktop", launcher(name), "vlc")
        self.assertEqual(m.find(), [{"catalogKey": "VideoLAN.VLC", "apt": "vlc"}])

    def test_lists_a_package_the_catalog_does_not_know_by_its_name(self):
        m = Machine(self)
        m.owned("/usr/share/applications/foo.desktop", launcher("Foo"), "foo-viewer")
        self.assertEqual(m.find(), [{"apt": "foo-viewer"}])

    def test_reads_dpkgs_answer_for_a_file_two_packages_share_or_an_architectures_package(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC"), "vlc, vlc-bin")
        m.owned("/usr/share/applications/w.desktop", launcher("Wine"), "wine64:amd64")
        self.assertEqual(
            m.find(), [{"catalogKey": "VideoLAN.VLC", "apt": "vlc"}, {"apt": "wine64"}]
        )

    def test_knows_a_package_a_vendor_repo_or_a_vendor_deb_installs(self):
        m = Machine(self)
        m.owned("/usr/share/applications/spotify.desktop", launcher("Spotify"), "spotify-client")
        m.owned("/usr/share/applications/steam.desktop", launcher("Steam"), "steam-launcher")
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Spotify.Spotify", "apt": "spotify-client"},
                {"catalogKey": "Valve.Steam", "apt": "steam-launcher"},
            ],
        )

    def test_asks_rpm_on_fedora_by_the_names_fedora_uses(self):
        m = Machine(self)
        m.owned("/usr/share/applications/firefox.desktop", launcher("Firefox"), "firefox")
        m.owned("/usr/share/applications/tool.desktop", launcher("Tool"), "unknown-tool")
        self.assertEqual(
            m.find(FEDORA),
            [{"catalogKey": "Mozilla.Firefox", "dnf": "firefox"}, {"dnf": "unknown-tool"}],
        )
        self.assertEqual(m.asked[0][:2], ["rpm", "-qf"])

    def test_asks_pacman_on_arch_and_knows_an_aur_package(self):
        m = Machine(self)
        m.owned("/usr/share/applications/code.desktop", launcher("Code"), "visual-studio-code-bin")
        m.owned("/usr/share/applications/lo.desktop", launcher("LibreOffice"), "libreoffice-fresh")
        self.assertEqual(
            m.find(ARCH),
            [
                {"catalogKey": "Microsoft.VisualStudioCode", "pacman": "visual-studio-code-bin"},
                {"catalogKey": "TheDocumentFoundation.LibreOffice", "pacman": "libreoffice-fresh"},
            ],
        )
        self.assertEqual(m.asked[0][:2], ["pacman", "-Qoq"])

    def test_does_not_take_another_package_managers_name_for_this_one(self):
        m = Machine(self)
        # libreoffice-fresh is Arch's name; on Ubuntu a package of that name is something else.
        m.owned("/usr/share/applications/lo.desktop", launcher("LO"), "libreoffice-fresh")
        self.assertEqual(m.find(UBUNTU), [{"apt": "libreoffice-fresh"}])

    def test_takes_aur_and_github_asset_names_only_for_the_package_manager_they_serve(self):
        m = Machine(self)
        # visual-studio-code-bin is an AUR name; dbeaver-ce the name DBeaver's .deb and .rpm use.
        m.owned("/usr/share/applications/code.desktop", launcher("Code"), "visual-studio-code-bin")
        self.assertEqual(m.find(UBUNTU), [{"apt": "visual-studio-code-bin"}])
        m = Machine(self)
        m.owned("/usr/share/applications/dbeaver.desktop", launcher("DBeaver"), "dbeaver-ce")
        self.assertEqual(m.find(ARCH), [{"pacman": "dbeaver-ce"}])

    def test_lists_a_launcher_rpm_says_no_package_owns_by_its_launcher_id(self):
        m = Machine(self)
        m.file("/usr/local/share/applications/made-here.desktop", launcher("Made here"))
        self.assertEqual(m.find(FEDORA), [{"launcher": "made-here.desktop"}])

    def test_keeps_a_split_packages_own_name_when_the_catalog_knows_neither(self):
        m = Machine(self)
        m.owned("/usr/share/applications/foo.desktop", launcher("Foo"), "foo-viewer", source="foo")
        self.assertEqual(m.find(), [{"apt": "foo-viewer"}])

    def test_knows_a_split_package_by_the_source_package_the_catalog_installs(self):
        m = Machine(self)
        for part in ("writer", "calc"):
            m.owned(
                f"/usr/share/applications/libreoffice-{part}.desktop",
                launcher(part),
                f"libreoffice-{part}",
                source="libreoffice",
            )
        expected = {"catalogKey": "TheDocumentFoundation.LibreOffice"}
        self.assertEqual(m.find(UBUNTU), [{**expected, "apt": "libreoffice"}])
        self.assertEqual(m.find(FEDORA), [{**expected, "dnf": "libreoffice"}])

    def test_knows_a_vendor_package_the_catalog_names_only_by_its_download(self):
        m = Machine(self)
        # Bitwarden's .deb is a URL and DBeaver's a GitHub asset: neither names the package.
        m.owned("/usr/share/applications/bitwarden.desktop", launcher("Bitwarden"), "bitwarden")
        m.owned("/usr/share/applications/dbeaver-ce.desktop", launcher("DBeaver"), "dbeaver-ce")
        m.owned("/usr/share/applications/pass.desktop", launcher("Proton Pass"), "proton-pass")
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Bitwarden.Bitwarden", "apt": "bitwarden"},
                {"catalogKey": "dbeaver.dbeaver", "apt": "dbeaver-ce"},
                {"catalogKey": "Proton.ProtonPass", "apt": "proton-pass"},
            ],
        )


FLATPAK_SYSTEM = "/var/lib/flatpak/exports/share/applications"
FLATPAK_USER = "~/.local/share/flatpak/exports/share/applications"
SNAPS = "/var/lib/snapd/desktop/applications"


class FlatpakAndSnapTests(unittest.TestCase):
    def test_lists_a_flatpak_by_its_app_id_with_its_catalog_key(self):
        m = Machine(self)
        m.file(
            f"{FLATPAK_SYSTEM}/org.mozilla.firefox.desktop",
            launcher("Firefox", **{"X-Flatpak": "org.mozilla.firefox"}),
        )
        m.file(
            f"{FLATPAK_USER}/com.example.Tool.desktop",
            launcher("Tool", **{"X-Flatpak": "com.example.Tool"}),
        )
        # A runtime has no launcher: only its files.
        m.file("/var/lib/flatpak/runtime/org.gnome.Platform/x86_64/46/active/metadata", "")
        self.assertEqual(
            m.find(),
            [
                {"flatpak": "com.example.Tool"},
                {"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"},
            ],
        )
        self.assertEqual(m.asked, [])

    def test_lists_a_snap_by_its_name_once_for_all_its_launchers(self):
        m = Machine(self)
        for app in ("spotify", "spotify-helper"):
            m.file(
                f"{SNAPS}/spotify_{app}.desktop", launcher(app, **{"X-SnapInstanceName": "spotify"})
            )
        m.file(f"{SNAPS}/mailspring_mailspring.desktop", launcher("Mailspring"))
        # core, snapd and gnome-42 have no launchers.
        m.file("/snap/core22/current/meta/snap.yaml", "name: core22\n")
        self.assertEqual(
            m.find(), [{"snap": "mailspring"}, {"catalogKey": "Spotify.Spotify", "snap": "spotify"}]
        )
        self.assertEqual(m.asked, [])

    def test_knows_a_snap_by_the_name_its_app_has_elsewhere(self):
        m = Machine(self)
        for snap in ("firefox", "code", "discord"):
            m.file(f"{SNAPS}/{snap}_{snap}.desktop", launcher(snap))
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Microsoft.VisualStudioCode", "snap": "code"},
                {"catalogKey": "Discord.Discord", "snap": "discord"},
                {"catalogKey": "Mozilla.Firefox", "snap": "firefox"},
            ],
        )

    def test_lists_a_second_install_of_a_snap_by_its_instance_name(self):
        m = Machine(self)
        # snap install spotify_work: a second Spotify, named in the launcher, not its file name.
        m.file(
            f"{SNAPS}/spotify+work_spotify.desktop",
            launcher("Spotify", **{"X-SnapInstanceName": "spotify_work"}),
        )
        self.assertEqual(m.find(), [{"catalogKey": "Spotify.Spotify", "snap": "spotify_work"}])

    def test_lists_a_launcher_that_names_its_flatpak_as_one_wherever_it_is(self):
        m = Machine(self)
        m.file(
            f"{USER_LAUNCHERS}/firefox-work.desktop",
            launcher("Firefox (work)", **{"X-Flatpak": "org.mozilla.firefox"}),
        )
        self.assertEqual(
            m.find(), [{"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"}]
        )


USER_LAUNCHERS = "~/.local/share/applications"


class AppImageAndLooseLauncherTests(unittest.TestCase):
    def test_lists_an_appimage_by_its_file_name_from_its_launcher_or_its_folder(self):
        m = Machine(self)
        image = m.file("~/Applications/bruno_1.29.0_x86_64_linux.AppImage")
        exec_line = f'"{image}" --no-sandbox %U'
        m.file(f"{USER_LAUNCHERS}/appimagekit-bruno.desktop", launcher("Bruno", Exec=exec_line))
        m.file("~/Applications/Obsidian-1.8.9.AppImage")
        m.file("~/AppImages/Some_Tool-x86_64.appimage")
        m.file("~/Applications/notes.txt")
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Bruno.Bruno", "appimage": "bruno_1.29.0_x86_64_linux.AppImage"},
                {"catalogKey": "obsidian", "appimage": "Obsidian-1.8.9.AppImage"},
                {"appimage": "Some_Tool-x86_64.appimage"},
            ],
        )
        self.assertEqual(m.asked, [])

    def test_knows_an_appimage_renamed_from_its_release_by_its_apps_name(self):
        m = Machine(self)
        m.file("~/AppImages/obsidian.appimage")
        m.file("~/AppImages/Bruno-x86_64.AppImage")
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Bruno.Bruno", "appimage": "Bruno-x86_64.AppImage"},
                {"catalogKey": "obsidian", "appimage": "obsidian.appimage"},
            ],
        )

    def test_names_a_renamed_appimage_by_the_words_before_its_version_or_platform(self):
        m = Machine(self)
        for name in ("Bruno-2.0-beta.AppImage", "Bruno-linux.AppImage", "Bruno-tool-1.AppImage"):
            m.file(f"~/AppImages/{name}")
        self.assertEqual(
            m.find(),
            [
                {"catalogKey": "Bruno.Bruno", "appimage": "Bruno-2.0-beta.AppImage"},
                {"catalogKey": "Bruno.Bruno", "appimage": "Bruno-linux.AppImage"},
                {"appimage": "Bruno-tool-1.AppImage"},
            ],
        )

    def test_finds_the_appimage_a_launcher_starts_past_its_environment(self):
        m = Machine(self)
        m.file(
            f"{USER_LAUNCHERS}/x.desktop",
            launcher("X", Exec="env FOO=1 BAR=2 /home/me/Apps/X-tool.AppImage %U"),
        )
        m.file(f"{USER_LAUNCHERS}/y.desktop", launcher("Y", Exec="/opt/v=2/Y-tool.AppImage"))
        self.assertEqual(
            m.find(), [{"appimage": "X-tool.AppImage"}, {"appimage": "Y-tool.AppImage"}]
        )

    def test_reads_launchers_in_subfolders_by_their_xdg_id(self):
        m = Machine(self)
        exe = "C:\\\\Program Files\\\\Notepad++\\\\notepad++.exe"
        m.file(
            f"{USER_LAUNCHERS}/wine/Programs/Notepad++.desktop",
            launcher("Notepad++", Exec=f"env WINEPREFIX=/home/me/.wine wine {exe}"),
        )
        m.owned("/usr/share/applications/kde4/kate.desktop", launcher("Kate"), "kate")
        self.assertEqual(
            m.find(), [{"launcher": "wine-Programs-Notepad++.desktop"}, {"apt": "kate"}]
        )

    def test_lists_a_launcher_no_package_owns_by_its_launcher_id(self):
        m = Machine(self)
        m.file(
            f"{USER_LAUNCHERS}/jetbrains-idea.desktop",
            launcher("IntelliJ IDEA", Exec="/home/me/.local/share/JetBrains/idea/bin/idea"),
        )
        m.file("/usr/local/share/applications/made-here.desktop", launcher("Made here"))
        self.assertEqual(
            m.find(), [{"launcher": "jetbrains-idea.desktop"}, {"launcher": "made-here.desktop"}]
        )
        # Only the system's launcher is a package's to own; the user's own folder is theirs.
        self.assertEqual(len(m.asked), 1)

    def test_lets_a_launcher_in_the_users_folder_hide_the_systems_as_the_menu_does(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC"), "vlc")
        m.file(f"{USER_LAUNCHERS}/vlc.desktop", launcher("VLC", Hidden="true"))
        m.owned("/usr/share/applications/gimp.desktop", launcher("GIMP"), "gimp")
        m.file(f"{USER_LAUNCHERS}/gimp.desktop", launcher("GIMP, my way", Exec="gimp --x"))
        # The user's own GIMP launcher still starts the gimp package's GIMP.
        self.assertEqual(m.find(), [{"catalogKey": "gimp", "apt": "gimp"}])

    def test_lists_launchers_by_their_id_where_no_package_manager_can_be_asked(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC"), "vlc")
        m.file(f"{FLATPAK_SYSTEM}/org.gimp.GIMP.desktop", launcher("GIMP"))
        other = SimpleNamespace(id="gentoo", base="", family=None)
        self.assertEqual(
            m.find(other),
            [{"catalogKey": "gimp", "flatpak": "org.gimp.GIMP"}, {"launcher": "vlc.desktop"}],
        )
        self.assertEqual(m.asked, [])

    def test_lists_a_launcher_by_its_id_when_asking_its_owner_fails(self):
        m = Machine(self)
        m.owned("/usr/share/applications/vlc.desktop", launcher("VLC"), "vlc")
        self.assertEqual(
            apps.find_apps(m.home, UBUNTU, lambda args: (127, ""), root=m.root),
            [{"launcher": "vlc.desktop"}],
        )

    def test_reads_past_the_diversions_dpkg_reports_before_the_owner(self):
        m = Machine(self)
        m.file("/usr/share/applications/vlc.desktop", launcher("VLC"))
        said = (
            "diversion by vlc-fixer from: /usr/share/applications/vlc.desktop\n"
            "diversion by vlc-fixer to: /usr/share/applications/vlc.desktop.real\n"
            "vlc: /usr/share/applications/vlc.desktop\n"
        )
        self.assertEqual(
            apps.find_apps(m.home, UBUNTU, lambda args: (0, said), root=m.root),
            [{"catalogKey": "VideoLAN.VLC", "apt": "vlc"}],
        )


@unittest.skipUnless(os.name == "posix", "the command reads this Linux PC")
class CommandTests(unittest.TestCase):
    def test_prints_the_apps_on_this_pc_as_json(self):
        script = Path(__file__).resolve().parent.parent / "apps.py"
        r = subprocess.run(
            [sys.executable, str(script)], capture_output=True, text=True, timeout=120
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        found = json.loads(r.stdout)
        self.assertIsInstance(found, list)
        for app in found:
            sources = [k for k in app if k != "catalogKey"]
            self.assertEqual(len(sources), 1, app)
            self.assertIn(sources[0], apps.SOURCES, app)


if __name__ == "__main__":
    unittest.main()
