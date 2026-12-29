"""Fixture for check-linux-source.sh. Only run inside its disposable containers."""

import json
import os
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import backup  # noqa: E402
import extras  # noqa: E402
import restore_linux  # noqa: E402

PASSWORD = "fixture password"
FIXTURE = Path("/fixture")


def make():
    stage = Path("/tmp/source")
    dev = stage / "data/settings/dev"
    dev.mkdir(parents=True)
    (dev / "gitconfig").write_text("[credential]\n\thelper = libsecret\n")
    folder = stage / "extras"
    folder.mkdir()
    items = []

    def archive(name, path, content, **fields):
        with zipfile.ZipFile(folder / f"{name}.zip", "w") as z:
            z.writestr(path, content)
        items.append({"Name": name, "File": f"{name}.zip", "Status": "ok", **fields})

    archive("files-documents", "letter.txt", "hello", Folder="Documents")
    archive("app-ssh", ".ssh/id_fixture", "fixture key")

    def network(cmd):
        if "--show-secrets" in cmd:
            return 0, "fixture passphrase"
        return 0, (
            "connection.id:Studio\n802-11-wireless.ssid:Studio\n"
            "802-11-wireless.mode:infrastructure\n802-11-wireless.hidden:no\n"
            "802-11-wireless-security.key-mgmt:wpa-psk"
        )

    _, xml = extras.wifi_profile(network, "fixture", "Studio")
    archive("wifi", "one.xml", xml, Networks=[{"Name": "Studio", "File": "one.xml"}])
    (folder / "manifest.json").write_text(json.dumps({"Items": items}))
    backup.make_backup(
        stage,
        FIXTURE,
        "Ubuntu",
        password=PASSWORD,
        captured=["catalog", "settings", "extras"],
        apps=[{"apt": "firefox", "catalogKey": "Mozilla.Firefox"}, {"launcher": "Unlisted"}],
    )


def restore():
    copy = backup.expand_backup(FIXTURE / "Ubuntu.hopover.7z", PASSWORD)
    home = Path("/tmp/new-home")
    home.mkdir()
    # No radio in a container. Exercise the real profile writer and stand in for nmcli.
    (home / "nmcli").symlink_to("/bin/true")
    env = dict(os.environ, HOME=str(home), PATH=f"{home}:{os.environ['PATH']}")
    report = home / "report.md"

    def run(*args):
        subprocess.run(
            [
                sys.executable,
                str(HERE / "restore_linux.py"),
                "--data",
                str(Path(copy.folder) / "data"),
                "--extras",
                str(copy.folder),
                "--report",
                str(report),
                *args,
            ],
            check=True,
            env=env,
            timeout=90,
        )

    run("--steps", "packages", "--dry-run")
    family = {"fedora": "dnf", "archlinux": "pacman"}[sys.argv[1]]
    assert f"Firefox ({family}: firefox)" in report.read_text(), report.read_text()
    assert "- Unlisted" in report.read_text()
    run("--steps", "your-files,git-config,wifi")
    assert (home / "Documents/letter.txt").read_text() == "hello"
    assert (home / ".ssh/id_fixture").read_text() == "fixture key"
    assert "helper = libsecret" in (home / ".gitconfig").read_text()
    wifi = Path(restore_linux.NM_CONNECTIONS) / "Studio.nmconnection"
    assert "fixture passphrase" in wifi.read_text()


if __name__ == "__main__":
    if not Path("/.dockerenv").exists() or not FIXTURE.is_dir():
        sys.exit("Use check-linux-source.sh")
    if sys.argv[1] == "ubuntu":
        make()
    else:
        restore()
