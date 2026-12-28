"""Tests for linux/backup.py, the Backup module on Linux (seam 1 of spec #12): finding, testing,
unpacking and making Backups. Standard library only, like the module:

python -m unittest discover -s linux/tests

The tests that open a Backup make one with a real 7-Zip: the distro's 7z, 7zz or 7za, or the one
HOPOVER_TEST_7Z names (on Windows, the pinned 7zr.exe). Without one they are skipped, except in CI,
where they fail: CI's Linux runner installs the 7zip package.
"""

import contextlib
import errno
import hashlib
import io
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import unittest.mock
import uuid
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import backup  # noqa: E402
import restore_linux  # noqa: E402

SEVEN_ZIP = os.environ.get("HOPOVER_TEST_7Z") or backup.find_seven_zip()
MANIFEST = (
    '{ "formatVersion": 1, "hopoverVersion": "v0.5.3", "created": "2026-11-27T09:00:00.0000000Z", '
    '"sourceOs": "windows", "computerName": "FIXTURE-PC", "encrypted": true, '
    '"includesPasswordsAndKeys": false, "captured": ["settings"], "groups": ["settings"], "apps": [] }'
)
FILES = {
    "hopover.json": MANIFEST,
    "data/settings/dev/gitconfig": "[user]\n\tname = Fixture User\n",
    "data/settings/windows/Café.txt": "accented file name\n",
    "extras/manifest.json": '{ "Items": [] }',
}
PASSWORD = "correct horse battery"
# A hopover.json from a Hopover newer than this one.
NEWER = MANIFEST.replace('"formatVersion": 1', f'"formatVersion": {backup.FORMAT_VERSION + 1}')


class TempDir(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="hopover-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

    def folder(self):
        d = self.tmp / uuid.uuid4().hex
        d.mkdir()
        return d


def write_tree(root, files):
    for rel, text in files.items():
        p = Path(root) / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(text, bytes):
            p.write_bytes(text)
        else:
            p.write_text(text, encoding="utf-8", newline="\n")


def tree_of(root):
    """Every file under root, by its path relative to root, with its bytes."""
    root = Path(root)
    return {
        p.relative_to(root).as_posix(): p.read_bytes()
        for p in sorted(root.rglob("*"))
        if p.is_file() and p.name != ".hopover-unpacked.json"
    }


class NeedsSevenZip(TempDir):
    @classmethod
    def setUpClass(cls):
        if not SEVEN_ZIP:
            if os.environ.get("CI"):
                raise RuntimeError("No 7-Zip on this runner: CI installs the 7zip package.")
            raise unittest.SkipTest("no 7-Zip: install the 7zip package, or set HOPOVER_TEST_7Z")

    def make(self, name="Fixture PC", files=None, password=PASSWORD, volume=0, folder=None):
        """A Backup made with 7-Zip directly, the password on its command line (fine in a test),
        so these tests don't depend on how the module passes it."""
        stage = self.folder()
        write_tree(stage, FILES if files is None else files)
        out = folder or self.folder()
        archive = out / (name + backup.SUFFIX)
        cmd = [SEVEN_ZIP, "a", "-t7z", "-sccUTF-8", "-bd", "-y"]
        if password:
            cmd += [f"-p{password}", "-mhe=on"]
        if volume:
            cmd.append(f"-v{volume}b")
        cmd += [str(archive), "*"]
        env = dict(os.environ, LC_ALL="C.UTF-8")
        r = subprocess.run(cmd, cwd=stage, env=env, capture_output=True, stdin=subprocess.DEVNULL)
        self.assertEqual(r.returncode, 0, r.stdout.decode("utf-8", "replace"))
        return Path(f"{archive}.001") if volume else archive


class FindTests(TempDir):
    def test_lists_each_backup_once_by_name_a_split_one_by_its_first_piece_with_all_their_size(
        self,
    ):
        root = self.folder()
        write_tree(
            root,
            {
                "Laptop 2026-11-27.hopover.7z": b"x" * 10,
                "drive/Desk.hopover.7z.001": b"x" * 5,
                "drive/Desk.hopover.7z.002": b"x" * 7,
                # Beside the pieces, but not pieces of that Backup.
                "drive/Desk.hopover.7z.copy.001": b"x" * 300,
                "drive/Desk.hopover.7z.bak": b"x" * 300,
            },
        )
        found = {f.name: f for f in backup.find_backups([root])}
        self.assertEqual(sorted(found), ["Desk", "Laptop 2026-11-27"])
        self.assertEqual(found["Laptop 2026-11-27"].size, 10)
        self.assertFalse(found["Laptop 2026-11-27"].split)
        self.assertEqual(Path(found["Desk"].path), root / "drive" / "Desk.hopover.7z.001")
        self.assertEqual(found["Desk"].size, 12)
        self.assertTrue(found["Desk"].split)

    def test_skips_other_7z_files_later_pieces_and_anything_deeper_than_depth(self):
        root = self.folder()
        write_tree(
            root,
            {
                "photos.7z": b"x",
                "notes.hopover.7z.txt": b"x",
                "Lone.hopover.7z.002": b"x",
                "a/b/Two.hopover.7z": b"x",
                "a/b/c/Deep.hopover.7z": b"x",
            },
        )
        self.assertEqual([f.name for f in backup.find_backups([root])], ["Two"])
        self.assertEqual([f.name for f in backup.find_backups([root], depth=3)], ["Deep", "Two"])

    def test_finds_a_backup_whatever_the_case_of_its_extension(self):
        root = self.folder()
        write_tree(root, {"Old PC.HOPOVER.7Z": b"x"})
        self.assertEqual([f.name for f in backup.find_backups([root])], ["Old PC"])

    def test_passes_over_folders_that_are_not_there(self):
        root = self.folder()
        write_tree(root, {"Here.hopover.7z": b"x"})
        found = backup.find_backups([self.tmp / "not-mounted", root])
        self.assertEqual([f.name for f in found], ["Here"])


class OpenTests(NeedsSevenZip):
    def test_opens_with_its_password_and_refuses_any_other(self):
        b = self.make()
        self.assertEqual(backup.test_backup(b, PASSWORD, SEVEN_ZIP).result, "ok")
        self.assertEqual(
            backup.test_backup(b, "wrong horse battery", SEVEN_ZIP).result, "wrong-password"
        )
        self.assertEqual(backup.test_backup(b, None, SEVEN_ZIP).result, "password-needed")

    def test_takes_a_password_with_accented_and_non_latin_letters(self):
        pw = "pässwörd-日本"
        b = self.make(password=pw)
        self.assertEqual(backup.test_backup(b, pw, SEVEN_ZIP).result, "ok")
        self.assertEqual(backup.test_backup(b, "passwörd-日本", SEVEN_ZIP).result, "wrong-password")

    def test_opens_an_unprotected_backup_with_no_password(self):
        b = self.make(password=None)
        self.assertEqual(backup.test_backup(b, None, SEVEN_ZIP).result, "ok")

    def test_tells_a_missing_backup_from_a_damaged_one(self):
        self.assertEqual(
            backup.test_backup(self.tmp / "gone.hopover.7z", PASSWORD, SEVEN_ZIP).result, "missing"
        )
        junk = self.tmp / "junk.hopover.7z"
        junk.write_bytes(b"not a 7-Zip archive at all" * 40)
        self.assertEqual(backup.test_backup(junk, PASSWORD, SEVEN_ZIP).result, "damaged")

    def test_opens_a_split_backup_from_its_first_piece(self):
        files = dict(FILES, **{"extras/big.bin": os.urandom(60_000)})
        first = self.make(files=files, volume=20_000)
        self.assertTrue(first.name.endswith(".hopover.7z.001"))
        self.assertTrue(Path(str(first)[:-4] + ".003").exists())
        self.assertEqual(backup.test_backup(first, PASSWORD, SEVEN_ZIP).result, "ok")


class ManifestTests(NeedsSevenZip):
    def test_reads_hopover_json_without_unpacking_anything(self):
        b = self.make()
        checked = backup.read_manifest(b, PASSWORD, SEVEN_ZIP)
        self.assertEqual(checked.result, "ok")
        self.assertEqual(checked.raw, MANIFEST.encode("utf-8"))
        self.assertEqual(checked.manifest["computerName"], "FIXTURE-PC")
        self.assertEqual(sorted(p.name for p in b.parent.iterdir()), [b.name])

    def test_says_an_encrypted_backup_needs_its_password_and_a_wrong_one_does_not_open_it(self):
        b = self.make()
        needed = backup.read_manifest(b, None, SEVEN_ZIP)
        self.assertEqual(needed.result, "password-needed")
        self.assertIn("needs its password", needed.message)
        wrong = backup.read_manifest(b, "nope", SEVEN_ZIP)
        self.assertEqual(wrong.result, "wrong-password")
        self.assertIn('That password doesn\'t open the Backup "Fixture PC"', wrong.message)

    def test_refuses_a_backup_made_by_a_newer_hopover(self):
        b = self.make(files=dict(FILES, **{"hopover.json": NEWER}))
        checked = backup.read_manifest(b, PASSWORD, SEVEN_ZIP)
        self.assertEqual(checked.result, "newer")
        self.assertIn("made by a newer Hopover", checked.message)

    def test_calls_a_hopover_json_whose_format_version_is_not_a_number_damaged(self):
        odd = MANIFEST.replace('"formatVersion": 1', '"formatVersion": "one"')
        b = self.make(files=dict(FILES, **{"hopover.json": odd}))
        self.assertEqual(backup.read_manifest(b, PASSWORD, SEVEN_ZIP).result, "damaged")

    def test_calls_a_hopover_json_whose_format_version_is_true_or_false_damaged(self):
        odd = MANIFEST.replace('"formatVersion": 1', '"formatVersion": true')
        b = self.make(files=dict(FILES, **{"hopover.json": odd}))
        self.assertEqual(backup.read_manifest(b, PASSWORD, SEVEN_ZIP).result, "damaged")

    def test_calls_an_archive_without_a_hopover_json_damaged(self):
        b = self.make(files={"photo.txt": "not a Backup"})
        self.assertEqual(backup.read_manifest(b, PASSWORD, SEVEN_ZIP).result, "damaged")


class ExpandTests(NeedsSevenZip):
    def setUp(self):
        super().setUp()
        self.root = self.tmp / "restore"

    def test_unpacks_a_backup_into_a_folder_named_after_it(self):
        b = self.make()
        out = backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertEqual(Path(out.folder), self.root / "Fixture PC")
        self.assertFalse(out.reused)
        self.assertEqual(out.manifest["computerName"], "FIXTURE-PC")
        expected = {k: v.encode("utf-8") for k, v in FILES.items()}
        self.assertEqual(tree_of(out.folder), expected)

    def test_reuses_the_unpacked_copy_on_a_rerun_instead_of_unpacking_again(self):
        b = self.make()
        first = backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        (Path(first.folder) / "left by the first run.txt").write_text("x", encoding="utf-8")
        checked = backup.read_manifest(b, PASSWORD, SEVEN_ZIP)
        self.assertEqual(backup.unpacked_backup(b, checked, self.root), first.folder)
        again = backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertTrue(again.reused)
        self.assertTrue((Path(again.folder) / "left by the first run.txt").exists())

    def test_stops_on_a_wrong_password_in_plain_words_before_unpacking_anything(self):
        b = self.make()
        with self.assertRaisesRegex(backup.BackupError, "That password doesn't open"):
            backup.expand_backup(b, "nope", self.root, seven_zip=SEVEN_ZIP)
        self.assertFalse(self.root.exists())

    def test_refuses_a_backup_made_by_a_newer_hopover_before_unpacking_anything(self):
        b = self.make(files=dict(FILES, **{"hopover.json": NEWER}))
        with self.assertRaisesRegex(backup.BackupError, "newer Hopover"):
            backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertFalse(self.root.exists())

    def test_never_replaces_a_folder_of_that_name_that_hopover_did_not_unpack(self):
        b = self.make()
        mine = self.root / "Fixture PC"
        write_tree(mine, {"hopover.json": MANIFEST, "my notes.txt": "keep me"})
        with self.assertRaisesRegex(backup.BackupError, "in the way"):
            backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertEqual((mine / "my notes.txt").read_text(encoding="utf-8"), "keep me")

    def test_unpacks_again_over_its_own_copy_that_an_earlier_run_left_half_done(self):
        b = self.make()
        half = self.root / "Fixture PC"
        # The marker names this very Backup: only "complete" says the copy can't be reused.
        marker = {"backup": backup.backup_identity(MANIFEST.encode("utf-8")), "complete": False}
        write_tree(half, {backup.MARKER: json.dumps(marker), "partial.bin": "x"})
        out = backup.expand_backup(b, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertFalse(out.reused)
        self.assertFalse((half / "partial.bin").exists())
        self.assertTrue((half / "data" / "settings" / "dev" / "gitconfig").exists())

    def test_unpacks_afresh_when_a_different_backup_with_the_same_name_comes_along(self):
        first = self.make()
        backup.expand_backup(first, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        other = MANIFEST.replace("FIXTURE-PC", "OTHER-PC")
        second = self.make(files=dict(FILES, **{"hopover.json": other}))
        out = backup.expand_backup(second, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertFalse(out.reused)
        self.assertEqual(out.manifest["computerName"], "OTHER-PC")

    def test_removes_what_it_unpacked_when_7zip_fails_part_way(self):
        good = self.make()
        checked = backup.read_manifest(good, PASSWORD, SEVEN_ZIP)
        broken = self.folder() / good.name
        broken.write_bytes(good.read_bytes()[: good.stat().st_size // 2])
        with self.assertRaisesRegex(backup.BackupError, "couldn't unpack"):
            backup.expand_backup(broken, PASSWORD, self.root, checked=checked, seven_zip=SEVEN_ZIP)
        self.assertFalse((self.root / "Fixture PC").exists())

    def test_unpacks_a_split_backup_from_its_first_piece(self):
        big = os.urandom(60_000)
        first = self.make(files=dict(FILES, **{"extras/big.bin": big}), volume=20_000)
        out = backup.expand_backup(first, PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertEqual(Path(out.folder).name, "Fixture PC")
        self.assertEqual((Path(out.folder) / "extras" / "big.bin").read_bytes(), big)

    @unittest.skipIf(os.name != "posix", "POSIX permissions")
    def test_keeps_the_unpacked_copy_readable_by_this_user_only(self):
        out = backup.expand_backup(self.make(), PASSWORD, self.root, seven_zip=SEVEN_ZIP)
        self.assertEqual(os.stat(out.folder).st_mode & 0o077, 0)

    @unittest.skipIf(os.name != "posix", "Windows finds the home folder another way")
    def test_the_restore_root_is_under_the_users_local_share(self):
        home = self.folder()
        with unittest.mock.patch.dict(os.environ, {"HOME": str(home)}, clear=False):
            os.environ.pop("XDG_DATA_HOME", None)
            self.assertEqual(
                backup.restore_root(), home / ".local" / "share" / "hopover" / "restore"
            )
            os.environ["XDG_DATA_HOME"] = str(home / "data")
            self.assertEqual(backup.restore_root(), home / "data" / "hopover" / "restore")


# A staging tree as the Linux capture leaves it, with passwords and keys in its secrets part and in
# a secret extras item, before make_backup writes its hopover.json.
STAGING = {
    "data/settings/dev/gitconfig": "[user]\n\tname = Fixture User\n",
    "data/settings/vscode/Café.json": '{ "editor.fontSize": 14 }\n',
    "extras/manifest.json": json.dumps(
        {
            "Items": [
                {"Name": "dev-root-files", "File": "dev-root-files.zip"},
                {"Name": "app-ssh", "File": "app-ssh.zip"},
            ]
        }
    ),
    "extras/dev-root-files.zip": b"PK\x05\x06" + b"\0" * 18,
    "extras/app-ssh.zip": b"PK\x05\x06" + b"\0" * 18,
    "secrets/env-user.json": '{ "API_TOKEN": "planted-secret-value" }\n',
}
APPS = [{"catalogKey": "Mozilla.Firefox", "flatpak": "org.mozilla.firefox"}]


class MakeTests(NeedsSevenZip):
    """make_backup with a real 7-Zip: what it makes, opened by this module."""

    def stage(self, files=None):
        stage = self.folder()
        write_tree(stage, STAGING if files is None else files)
        return stage

    def test_makes_a_backup_that_opens_with_its_password_holding_the_staging_files_whole(self):
        stage = self.stage()
        expected = tree_of(stage)
        made = backup.make_backup(
            stage,
            self.folder(),
            "Linux PC",
            PASSWORD,
            captured=["settings"],
            apps=APPS,
            seven_zip=SEVEN_ZIP,
        )
        self.assertEqual(Path(made.path).name, "Linux PC" + backup.SUFFIX)
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")
        out = backup.expand_backup(made.path, PASSWORD, self.folder(), seven_zip=SEVEN_ZIP)
        got = tree_of(out.folder)
        self.assertEqual({k: v for k, v in got.items() if k != "hopover.json"}, expected)
        m = out.manifest
        self.assertEqual(m["sourceOs"], "linux")
        self.assertEqual(m["formatVersion"], backup.FORMAT_VERSION)
        self.assertIs(m["encrypted"], True)
        self.assertIs(m["includesPasswordsAndKeys"], True)
        self.assertEqual(m["captured"], ["settings"])
        self.assertEqual(m["apps"], APPS)

    def test_its_hopover_json_has_the_fields_windows_writes_in_their_order(self):
        made = backup.make_backup(
            self.stage(), self.folder(), "Linux PC", PASSWORD, apps=APPS, seven_zip=SEVEN_ZIP
        )
        m = backup.read_manifest(made.path, PASSWORD, SEVEN_ZIP).manifest
        self.assertEqual(
            list(m),
            [
                "formatVersion",
                "hopoverVersion",
                "created",
                "sourceOs",
                "computerName",
                "encrypted",
                "includesPasswordsAndKeys",
                "captured",
                "groups",
                "apps",
            ],
        )
        # A shallow clone with no tags (CI's) describes itself as a bare commit hash.
        self.assertEqual(m["hopoverVersion"], backup.hopover_version())
        self.assertRegex(m["created"], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{7}Z$")
        created = datetime.strptime(m["created"][:19], "%Y-%m-%dT%H:%M:%S")
        age = datetime.now(timezone.utc) - created.replace(tzinfo=timezone.utc)
        self.assertLess(abs(age.total_seconds()), 120)
        self.assertEqual(m["computerName"], platform.node().split(".")[0])
        # vscode settings, a dev-* extras item, and apps: the groups lib/Backup.ps1 would find.
        self.assertEqual(m["groups"], ["apps", "settings", "developer-tools"])

    def test_an_encrypted_backup_hides_its_file_names_without_the_password(self):
        made = backup.make_backup(
            self.stage(), self.folder(), "Hidden PC", PASSWORD, seven_zip=SEVEN_ZIP
        )
        listing = backup.run_seven_zip(SEVEN_ZIP, ["l", "-sccUTF-8", "-bd", made.path])
        self.assertNotEqual(listing.code, 0, listing.output)
        self.assertNotIn("gitconfig", listing.output)

    def test_names_items_whatever_their_case_as_windows_does(self):
        files = dict(STAGING)
        files["extras/manifest.json"] = json.dumps(
            {
                "Items": [
                    {"Name": "Dev-Root-Files", "File": "dev-root-files.zip"},
                    {"Name": "App-SSH", "File": "app-ssh.zip"},
                ]
            }
        )
        del files["data/settings/vscode/Café.json"]
        made = backup.make_backup(
            self.stage(files), self.folder(), "Case PC", encrypt=False, seven_zip=SEVEN_ZIP
        )
        self.assertEqual(sorted(made.left_out), ["App-SSH", "secrets"])
        out = backup.expand_backup(made.path, None, self.folder(), seven_zip=SEVEN_ZIP)
        self.assertNotIn("extras/app-ssh.zip", tree_of(out.folder))
        self.assertEqual(out.manifest["groups"], ["developer-tools"])

    def test_puts_a_backup_given_a_relative_destination_there_not_in_the_staging_folder(self):
        stage, here = self.stage(), self.folder()
        cwd = os.getcwd()
        os.chdir(here)
        self.addCleanup(os.chdir, cwd)
        made = backup.make_backup(stage, "out", "Relative PC", PASSWORD, seven_zip=SEVEN_ZIP)
        expected = Path(os.path.abspath(here / "out" / ("Relative PC" + backup.SUFFIX)))
        self.assertEqual(Path(made.path), expected)
        self.assertTrue(Path(made.path).is_file())
        self.assertEqual([Path(f) for f in made.files], [Path(made.path)])
        self.assertFalse(list(stage.rglob("*" + backup.SUFFIX)))

    def test_the_make_command_takes_the_password_piped_in_and_says_what_it_made(self):
        stage, out = self.stage(), self.folder()
        stdin = unittest.mock.Mock(
            isatty=lambda: False, buffer=io.BytesIO(b"\xef\xbb\xbfpw-\xc3\xa4\n")
        )
        printed = io.StringIO()
        with unittest.mock.patch.object(sys, "stdin", stdin), contextlib.redirect_stdout(printed):
            code = backup.main(
                [
                    "--seven-zip",
                    SEVEN_ZIP,
                    "make",
                    str(stage),
                    "--destination",
                    str(out),
                    "--name",
                    "Cli PC",
                    "--no-passwords-and-keys",
                ]
            )
        said = json.loads(printed.getvalue().strip().splitlines()[-1])
        self.assertEqual(code, 0, said)
        self.assertEqual(said["result"], "ok")
        self.assertEqual(said["path"], str(out / ("Cli PC" + backup.SUFFIX)))
        self.assertEqual(sorted(said["leftOut"]), ["app-ssh", "secrets"])
        self.assertEqual(backup.test_backup(said["path"], "pw-ä", SEVEN_ZIP).result, "ok")

    def assert_holds_no_passwords_and_keys(self, made, password):
        self.assertEqual(sorted(made.left_out), ["app-ssh", "secrets"])
        out = backup.expand_backup(made.path, password, self.folder(), seven_zip=SEVEN_ZIP)
        got = tree_of(out.folder)
        self.assertFalse([k for k in got if k.startswith("secrets/")], list(got))
        self.assertNotIn("extras/app-ssh.zip", got)
        self.assertIn("extras/dev-root-files.zip", got)
        self.assertFalse([k for k, v in got.items() if b"planted-secret-value" in v])
        items = json.loads(got["extras/manifest.json"])["Items"]
        self.assertEqual([i["Name"] for i in items], ["dev-root-files"])
        self.assertIs(out.manifest["includesPasswordsAndKeys"], False)
        return out.manifest

    def test_an_unprotected_backup_never_holds_passwords_and_keys(self):
        made = backup.make_backup(
            self.stage(), self.folder(), "Open PC", encrypt=False, seven_zip=SEVEN_ZIP
        )
        self.assertIs(made.encrypted, False)
        self.assertEqual(backup.test_backup(made.path, None, SEVEN_ZIP).result, "ok")
        manifest = self.assert_holds_no_passwords_and_keys(made, None)
        self.assertIs(manifest["encrypted"], False)

    def test_an_encrypted_backup_made_without_passwords_and_keys_leaves_them_out(self):
        made = backup.make_backup(
            self.stage(),
            self.folder(),
            "Without PC",
            PASSWORD,
            passwords_and_keys=False,
            seven_zip=SEVEN_ZIP,
        )
        self.assertIs(made.encrypted, True)
        manifest = self.assert_holds_no_passwords_and_keys(made, PASSWORD)
        self.assertIs(manifest["encrypted"], True)

    def test_splits_a_backup_into_pieces_that_open_from_the_first(self):
        stage = self.stage({**STAGING, "data/big.bin": os.urandom(40_000)})
        out = self.folder()
        made = backup.make_backup(
            stage, out, "Split PC", PASSWORD, split_bytes=16_384, seven_zip=SEVEN_ZIP
        )
        self.assertEqual(Path(made.path).name, "Split PC" + backup.SUFFIX + ".001")
        names = [Path(f).name for f in made.files]
        self.assertGreaterEqual(len(names), 3)
        self.assertEqual(names, sorted(p.name for p in out.iterdir()))
        self.assertEqual(backup.test_backup(made.path, PASSWORD, SEVEN_ZIP).result, "ok")


STUB = r"""
import json, os, sys
record, args = sys.argv[1], sys.argv[2:]
stdin = sys.stdin.buffer.read().decode("utf-8")
entry = {"args": args, "stdin": stdin, "lc_all": os.environ.get("LC_ALL")}
if hasattr(os, "getsid"):
    entry["session_leader"] = os.getsid(0) == os.getpid()
with open(record, "a", encoding="utf-8") as f:
    f.write(json.dumps(entry) + "\n")
if os.environ.get("STUB_PROMPTS"):
    # A 7-Zip whose prompt for a password read nothing, and says only that it asked.
    sys.stdout.write("Enter password (will not be echoed):\n")
    sys.exit(2)
if os.environ.get("STUB_FAILS_PART_WAY") and args[0] == "a":
    # A 7-Zip that wrote part of a split archive, then failed.
    with open(args[-2] + ".001", "wb") as f:
        f.write(b"half a Backup")
    sys.stdout.write("ERROR: No space left on device\n")
    sys.exit(2)
if os.environ.get("STUB_VERIFIES") and args[0] == "a" and "-p" in args:
    # p7zip 16.02 adding with -p: it reads the password, then reads it again to verify it.
    typed = stdin.split("\n")
    if len(typed) < 2 or not typed[0] or typed[0] != typed[1]:
        sys.stdout.write("Verify password (will not be echoed) :\nERROR: password verification failed\n")
        sys.exit(2)
if "-so" in args:
    sys.stdout.write('{"formatVersion": 1}')
"""


class PasswordTests(TempDir):
    """A 7-Zip stand-in that records its arguments and standard input."""

    def setUp(self):
        super().setUp()
        stub = self.tmp / "seven_zip_stub.py"
        stub.write_text(STUB, encoding="utf-8")
        self.record = self.tmp / "record.jsonl"
        self.seven_zip = [sys.executable, str(stub), str(self.record)]
        self.backup = self.tmp / "Stub PC.hopover.7z"
        self.backup.write_bytes(b"stand-in")

    def runs(self):
        lines = self.record.read_text(encoding="utf-8").splitlines()
        return [json.loads(x) for x in lines]

    def open_everything(self, password):
        backup.test_backup(self.backup, password, self.seven_zip)
        backup.read_manifest(self.backup, password, self.seven_zip)
        backup.expand_backup(self.backup, password, self.tmp / "restore", seven_zip=self.seven_zip)
        runs = self.runs()
        self.assertEqual([r["args"][0] for r in runs], ["t", "e", "e", "x"])
        return runs

    def test_gives_7zip_the_password_on_standard_input_when_testing_and_unpacking(self):
        for r in self.open_everything("s3cret-pässwörd"):
            self.assertEqual(r["stdin"], "s3cret-pässwörd\n")

    def test_never_puts_the_password_on_7zips_command_line(self):
        for r in self.open_everything("s3cret-pässwörd"):
            self.assertFalse([a for a in r["args"] if "s3cret" in a], r["args"])

    def test_passes_no_p_where_a_bare_p_would_mean_an_empty_password(self):
        for r in self.open_everything("s3cret-pässwörd"):
            self.assertFalse([a for a in r["args"] if a.startswith("-p")], r["args"])

    def test_closes_standard_input_at_once_when_there_is_no_password(self):
        for r in self.open_everything(None):
            self.assertEqual(r["stdin"], "")

    def test_runs_7zip_in_a_utf8_locale_so_p7zip_reads_the_password_as_typed(self):
        for r in self.open_everything("pw"):
            self.assertEqual(r["lc_all"], "C.UTF-8")

    def test_a_7zip_that_only_says_it_asked_for_a_password_needs_one(self):
        with unittest.mock.patch.dict(os.environ, {"STUB_PROMPTS": "1"}):
            self.assertEqual(
                backup.test_backup(self.backup, None, self.seven_zip).result, "password-needed"
            )

    @unittest.skipIf(os.name != "posix", "sessions are POSIX")
    def test_runs_7zip_in_a_session_of_its_own_so_p7zip_cannot_read_the_terminal(self):
        for r in self.open_everything("pw"):
            self.assertTrue(r["session_leader"])


class HopoverVersionTests(TempDir):
    """hopover_version on a scratch tool folder, as tests/Backup.Tests.ps1 tests Get-HopoverVersion."""

    def tool(self, stamped):
        tool = self.folder()
        write_tree(tool, {"VERSION": "0.2.0\n", "lib/version.txt": stamped})
        return tool

    def test_reads_the_version_git_archive_wrote_into_lib_version_txt(self):
        self.assertEqual(backup.hopover_version(self.tool("v0.2.6\n")), "v0.2.6")

    def test_reads_it_past_a_bom(self):
        self.assertEqual(backup.hopover_version(self.tool("\ufeffv0.2.6\n")), "v0.2.6")

    def test_falls_back_to_the_version_line_when_the_placeholder_was_never_filled_and_no_git(self):
        tool = self.tool("$Format:%(describe:tags=true)$\n")
        self.assertEqual(backup.hopover_version(tool), "0.2.0")

    def test_falls_back_when_git_archive_filled_the_placeholder_with_nothing(self):
        self.assertEqual(backup.hopover_version(self.tool("")), "0.2.0")

    def test_is_unknown_with_nothing_to_go_by(self):
        self.assertEqual(backup.hopover_version(self.folder()), "unknown")


class GroupsTests(TempDir):
    def groups_of(self, items):
        stage = self.folder()
        write_tree(stage, {"extras/manifest.json": json.dumps({"Items": items})})
        return backup.backup_groups(stage, [])

    def test_names_your_files_when_the_backup_holds_one_of_the_folders(self):
        archived = {"Name": "files-documents", "File": "files-documents.zip", "Status": "ok"}
        self.assertIn("your-files", self.groups_of([archived]))
        # A synced folder the Back up left out has no archive.
        synced = {"Name": "files-documents", "Status": "skipped", "Synced": "onedrive"}
        self.assertNotIn("your-files", self.groups_of([synced]))
        # An archive that failed holds nothing to trust.
        failed = {"Name": "files-documents", "File": "files-documents.zip", "Status": "FAILED"}
        self.assertNotIn("your-files", self.groups_of([failed]))


class CopyTests(NeedsSevenZip):
    """copy_backup: a Backup's second copy, tested where it lands, as Copy-BackupTo in
    lib/Backup.ps1 makes it."""

    def split_backup(self):
        """A Backup in more than one piece, as its files in order."""
        first = self.make(files={**FILES, "extras/random.bin": os.urandom(5000)}, volume=2000)
        files = backup.backup_files(first.parent, "Fixture PC")
        self.assertGreater(len(files), 2)
        return files

    def test_copies_every_piece_to_a_folder_made_for_it_and_opens_there_on_its_own(self):
        files = self.split_backup()
        pieces = {f.name: f.read_bytes() for f in files}
        to = self.folder() / "Hopover Backups"
        first = backup.copy_backup(files, to, PASSWORD, SEVEN_ZIP)
        self.assertEqual(first, str(to / "Fixture PC.hopover.7z.001"))
        self.assertEqual(tree_of(to), pieces)
        shutil.rmtree(files[0].parent)
        self.assertEqual(backup.test_backup(first, PASSWORD, SEVEN_ZIP).result, "ok")

    def test_a_copy_keeps_the_time_the_backup_was_made(self):
        made = self.make()
        os.utime(made, (1_800_000_000, 1_800_000_000))
        first = backup.copy_backup([made], self.folder(), PASSWORD, SEVEN_ZIP)
        self.assertEqual(int(Path(first).stat().st_mtime), 1_800_000_000)

    def test_a_copy_that_fails_its_test_is_removed_and_its_folder_when_it_made_it(self):
        made = self.make()
        made.write_bytes(made.read_bytes()[:-1])
        new, there = self.folder() / "new", self.folder()
        write_tree(there, {"mine.txt": "yours"})
        for to in (new, there):
            with self.subTest(to=to.name):
                with self.assertRaisesRegex(backup.BackupError, "damaged"):
                    backup.copy_backup([made], to, PASSWORD, SEVEN_ZIP)
                self.assertTrue(made.is_file())
                self.assertFalse((to / made.name).exists())
        self.assertFalse(new.exists())
        self.assertEqual(tree_of(there), {"mine.txt": b"yours"})

    def test_ended_part_way_it_leaves_nothing_of_the_copy(self):
        # The drive fills, or a Stop ends the job (backup_job.py's _stopped).
        files = self.split_backup()
        for end in (OSError(errno.ENOSPC, "No space left on device"), SystemExit(143)):
            with self.subTest(end=end):
                to, written = self.folder(), []

                def ends(fd, end=end, written=written):
                    written.append(fd)
                    if len(written) == 2:
                        raise end

                with (
                    unittest.mock.patch.object(backup.os, "fsync", ends),
                    self.assertRaises(type(end)),
                ):
                    backup.copy_backup(files, to, PASSWORD, SEVEN_ZIP)
                self.assertEqual(len(written), 2, "it ended with a piece already written")
                self.assertTrue(to.is_dir(), "it was there before the copy")
                self.assertEqual(tree_of(to), {})
                self.assertTrue(all(f.is_file() for f in files))

    def test_never_replaces_or_removes_a_file_already_there(self):
        made = self.make()
        whole = made.read_bytes()
        # Its own folder, as a drive that ignores case can turn out to be.
        with self.assertRaises(FileExistsError):
            backup.copy_backup([made], made.parent, PASSWORD, SEVEN_ZIP)
        self.assertEqual(made.read_bytes(), whole)


class SaveFolderTests(TempDir):
    """save_folder_ready and same_folder: where a Back up may save."""

    def test_a_folder_is_ready_when_it_or_the_folder_it_goes_in_is_there(self):
        root = self.folder()
        write_tree(root, {"file.txt": "x"})
        (root / "file.txt").chmod(0o755)  # one that runs passes for a folder you may write in
        self.assertTrue(backup.save_folder_ready(root))
        self.assertTrue(backup.save_folder_ready(root / "Hopover Backups"))
        self.assertFalse(backup.save_folder_ready(root / "not" / "there"))
        self.assertFalse(backup.save_folder_ready(root / "file.txt"))
        self.assertFalse(backup.save_folder_ready(root / "file.txt" / "in it"))

    @unittest.skipIf(os.name != "posix" or os.geteuid() == 0, "a folder's mode binds only a user")
    def test_a_folder_that_cant_be_made_isnt_ready_as_an_unplugged_drives(self):
        # /media/<user> is root's: a USB drive's folder isn't there while it's unplugged.
        media = self.folder()
        media.chmod(0o555)
        self.assertFalse(backup.save_folder_ready(media / "USB"))

    @unittest.skipIf(os.name != "posix", "links need no rights on Linux only")
    def test_a_link_to_a_folder_that_is_gone_isnt_ready(self):
        root = self.folder()
        (root / "usb").symlink_to(root / "unplugged")
        self.assertFalse(backup.save_folder_ready(root / "usb"))

    def test_knows_one_folder_by_two_paths(self):
        root = self.folder()
        (root / "a").mkdir()
        self.assertTrue(backup.same_folder(root / "a", f"{root / 'a'}{os.sep}"))
        self.assertTrue(backup.same_folder(root / "new", root / "a" / ".." / "new"))
        self.assertFalse(backup.same_folder(root / "a", root))
        self.assertFalse(backup.same_folder(root / "new", root / "a"))

    @unittest.skipIf(os.name != "posix", "links need no rights on Linux only")
    def test_knows_one_folder_through_a_link(self):
        root = self.folder()
        (root / "real").mkdir()
        (root / "link").symlink_to(root / "real")
        self.assertTrue(backup.same_folder(root / "link", root / "real"))
        self.assertTrue(backup.same_folder(root / "link" / "new", root / "real" / "new"))


class AutoSplitTests(unittest.TestCase):
    """The same cases as tests/SaveBackup.Tests.ps1 gives Get-AutoSplitBytes in lib/Backup.ps1."""

    def test_writes_4000_mb_pieces_when_any_place_is_fat32_unless_told_a_size(self):
        for file_systems, split_mb, size in (
            (["FAT32"], 0, 4_194_304_000),
            (["ext2/ext3"], 0, 0),
            (["exfat"], 0, 0),
            ([""], 0, 0),
            (["FAT32"], 100, 104_857_600),
            (["ext2/ext3"], 100, 104_857_600),
            (["ext2/ext3", "FAT32"], 0, 4_194_304_000),
            (["FAT32", "ext2/ext3"], 0, 4_194_304_000),
            (["ext2/ext3", "exfat"], 0, 0),
            (["ext2/ext3", "FAT32"], 100, 104_857_600),
        ):
            with self.subTest(file_systems=file_systems, split_mb=split_mb):
                self.assertEqual(backup.auto_split_bytes(file_systems, split_mb), size)


def git(folder, *args):
    """git in a scratch repository, with nobody's settings and no signing."""
    env = dict(os.environ, GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
    who = ["-c", "user.name=test", "-c", "user.email=test@example.invalid"]
    subprocess.run(
        ["git", "-C", str(folder), "-c", "core.autocrlf=false", *who, *args],
        check=True,
        capture_output=True,
        env=env,
    )


class ToolFolderTests(TempDir):
    """copy_tool_folder, with the cases tests/SaveBackup.Tests.ps1 gives Copy-ToolFolder in
    lib/Backup.ps1."""

    SEVEN_ZIP_EXE = b"the pinned 7zr.exe"
    RELEASE = {
        "Hopover.cmd": "@echo off\n",
        "README.md": "# Hopover\n",
        "lib/7zip.json": json.dumps({"sha256": hashlib.sha256(SEVEN_ZIP_EXE).hexdigest()}),
        "lib/7zr.exe": SEVEN_ZIP_EXE,
        "lib/version.txt": "v9.9.9\n",
        "linux/backup.py": "# the module\n",
    }

    def release(self, **more):
        tool = self.folder()
        write_tree(tool, {**self.RELEASE, **more})
        return tool

    def copied(self, dest):
        return sorted(tree_of(dest / "Hopover"))

    def test_copies_a_release_copy_less_its_data_its_backups_and_what_running_it_left(self):
        kept = sorted([*self.RELEASE, ".hopover-copy"])
        left_out = {
            "data/config.json": "{}",
            "mine/config.json": "{}",
            "old.hopover.7z": "a Backup",
            "LOUD.HOPOVER.7Z": "a renamed Backup",
            "saved/old.hopover.7z.001": "a piece",
            "START HERE.txt": "Hopover Backups",
            "Hopover/Hopover.cmd": "an older copy",
            "Hopover.partial-12/Hopover.cmd": "a copy that was stopped",
            "linux/__pycache__/backup.cpython-310.pyc": "compiled",
        }
        tool, dest = self.release(**left_out), self.folder()
        made = backup.copy_tool_folder(dest, tool, data_dir=tool / "mine")
        self.assertEqual(made, (True, str(dest / "Hopover"), ""))
        self.assertEqual(self.copied(dest), kept)
        self.assertEqual([p.name for p in dest.iterdir()], ["Hopover"])

    def test_leaves_out_a_data_folder_in_capitals(self):
        tool, dest = self.release(**{"DATA/config.json": "{}"}), self.folder()
        backup.copy_tool_folder(dest, tool)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    def test_copies_files_that_only_look_like_your_data_or_a_backup(self):
        alike = {
            "linux/data/table.json": "{}",
            "linux/hopover/module.py": "",
            "docs/old.hopover.7z.md": "about Backups",
        }
        tool, dest = self.release(**alike), self.folder()
        backup.copy_tool_folder(dest, tool)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, *alike, ".hopover-copy"]))

    def test_copies_it_when_there_is_no_data_folder(self):
        tool, dest = self.release(), self.folder()
        self.assertTrue(backup.copy_tool_folder(dest, tool, data_dir=tool / "data").written)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    @unittest.skipIf(os.name != "posix", "links need no rights on Linux only")
    def test_leaves_out_a_data_folder_named_through_a_link(self):
        tool, dest = self.release(**{"mine/config.json": "{}"}), self.folder()
        link = self.tmp / "hopover-link"
        link.symlink_to(tool)
        backup.copy_tool_folder(dest, tool, data_dir=link / "mine")
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    @unittest.skipIf(os.name != "posix", "named pipes are POSIX")
    def test_passes_over_a_named_pipe(self):
        tool, dest = self.release(), self.folder()
        os.mkfifo(tool / "pipe")
        backup.copy_tool_folder(dest, tool)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    def test_copies_a_release_copy_whose_backups_are_saved_inside_it(self):
        for where in (".", "backups"):
            with self.subTest(where=where):
                tool = self.release(**{f"{where}/holiday.jpg": "yours"})
                dest = tool / where
                backup.copy_tool_folder(dest, tool)
                self.assertIn("Hopover.cmd", self.copied(dest))
                self.assertNotIn("backups/holiday.jpg", self.copied(dest))
                self.assertFalse(
                    [f for f in self.copied(dest) if "Hopover/" in f or "partial" in f]
                )

    @unittest.skipIf(os.name != "posix", "links need no rights on Linux only")
    def test_never_follows_a_link_out_of_the_tool(self):
        tool, dest, private = self.release(), self.folder(), self.folder()
        write_tree(private, {"id_ed25519": "a private key"})
        (tool / "keys").symlink_to(private)
        (tool / "key").symlink_to(private / "id_ed25519")
        backup.copy_tool_folder(dest, tool)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    @unittest.skipIf(os.name != "posix" or os.geteuid() == 0, "root reads every folder")
    def test_refuses_a_copy_missing_a_folder_it_couldnt_read(self):
        tool, dest = self.release(**{"ui/index.html": "the page"}), self.folder()
        before = {"Hopover/.hopover-copy": b"ours", "Hopover/ui/index.html": b"the last copy"}
        write_tree(dest, before)
        (tool / "ui").chmod(0)
        self.addCleanup((tool / "ui").chmod, 0o700)
        with self.assertRaises(PermissionError):
            backup.copy_tool_folder(dest, tool)
        self.assertEqual(tree_of(dest), before)
        self.assertEqual([p.name for p in dest.iterdir()], ["Hopover"], "no partial folder")

    def test_carries_only_the_7_zip_the_pin_names(self):
        tool, dest = self.release(**{"lib/7zr.exe": b"another program"}), self.folder()
        self.assertTrue(backup.copy_tool_folder(dest, tool).written)
        self.assertNotIn("lib/7zr.exe", self.copied(dest))
        self.assertIn("lib/7zip.json", self.copied(dest))

    def clone(self):
        clone = self.folder()
        write_tree(
            clone,
            {
                **self.RELEASE,
                "lib/version.txt": "$Format:%(describe:tags=true)$\n",
                "docs/guide.md": "for developers",
                "untracked.txt": "not Hopover's",
                ".env": "TOKEN=secret",
                "data/config.json": "{}",
                ".gitattributes": "/.gitattributes export-ignore\n/.gitignore export-ignore\n"
                "/docs export-ignore\n",
                ".gitignore": "/.env\n/data/\n/lib/7zr.exe\n",
            },
        )
        git(clone, "init", "-q")
        tracked = [f for f in self.RELEASE if f != "lib/7zr.exe"]
        git(clone, "add", ".gitattributes", ".gitignore", "docs/guide.md", *tracked)
        git(clone, "commit", "-q", "-m", "test")
        git(clone, "tag", "v1.2.3")
        return clone

    def test_copies_from_a_clone_what_the_release_zip_holds_with_the_version(self):
        clone, dest = self.clone(), self.folder()
        self.assertTrue(backup.copy_tool_folder(dest, clone).written)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))
        self.assertEqual((dest / "Hopover/lib/version.txt").read_text("utf-8"), "v1.2.3")

    def test_changes_nothing_when_git_cant_read_the_clone(self):
        tool, dest = self.release(**{".git/broken": "", ".env": "TOKEN=secret"}), self.folder()
        before = {"Hopover/.hopover-copy": b"ours", "Hopover/Hopover.cmd": b"the last copy"}
        write_tree(dest, before)
        with self.assertRaisesRegex(backup.BackupError, "git"):
            backup.copy_tool_folder(dest, tool)
        self.assertEqual(tree_of(dest), before)
        self.assertEqual([p.name for p in dest.iterdir()], ["Hopover"], "no partial folder")

    def test_says_so_when_a_clone_has_no_git_to_read_it(self):
        clone, dest = self.clone(), self.folder()
        with (
            unittest.mock.patch.dict(os.environ, {"PATH": str(self.folder())}),
            self.assertRaisesRegex(backup.BackupError, "git couldn't give the tool's files"),
        ):
            backup.copy_tool_folder(dest, clone)
        self.assertEqual(list(dest.iterdir()), [])

    def test_ended_part_way_it_keeps_the_last_copy_and_no_part_of_the_new_one(self):
        # The drive fills, or a Stop ends the job (backup_job.py's _stopped).
        for end in (OSError(errno.ENOSPC, "No space left on device"), SystemExit(143)):
            with self.subTest(end=end):
                tool, dest = self.release(), self.folder()
                before = {"Hopover/.hopover-copy": b"ours", "Hopover/Hopover.cmd": b"the last copy"}
                write_tree(dest, before)
                copy, copied = shutil.copyfile, []

                def ends(source, to, end=end, copy=copy, copied=copied):
                    if len(copied) == 2:
                        raise end
                    copied.append(copy(source, to))

                with (
                    unittest.mock.patch.object(backup.shutil, "copyfile", ends),
                    self.assertRaises(type(end)),
                ):
                    backup.copy_tool_folder(dest, tool)
                self.assertEqual(len(copied), 2, "it ended with files already written")
                self.assertEqual(tree_of(dest), before)

    def test_starts_afresh_over_part_of_a_copy_left_by_a_job_with_its_number(self):
        tool, dest = self.release(), self.folder()
        write_tree(dest, {f"Hopover.partial-{os.getpid()}/stale.txt": "cut off"})
        backup.copy_tool_folder(dest, tool)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    def test_replaces_its_own_folder(self):
        tool, dest = self.release(), self.folder()
        write_tree(dest, {"Hopover/.hopover-copy": "ours", "Hopover/stale.txt": "older"})
        self.assertTrue(backup.copy_tool_folder(dest, tool).written)
        self.assertEqual(self.copied(dest), sorted([*self.RELEASE, ".hopover-copy"]))

    def test_leaves_alone_a_folder_it_didnt_write_or_one_holding_a_data_folder(self):
        for there in (
            {"Hopover/Hopover.cmd": b"a download"},
            {"Hopover/.hopover-copy": b"ours", "Hopover/data/config.json": b"{}"},
        ):
            with self.subTest(there=sorted(there)):
                dest = self.folder()
                write_tree(dest, there)
                made = backup.copy_tool_folder(dest, self.release())
                self.assertEqual(made, (False, str(dest / "Hopover"), "not-hopover"))
                self.assertEqual(tree_of(dest), there)

    def test_leaves_the_copy_it_runs_from_in_place(self):
        dest = self.folder()
        write_tree(dest / "Hopover", {**self.RELEASE, ".hopover-copy": "ours"})
        before = tree_of(dest)
        made = backup.copy_tool_folder(dest, dest / "Hopover" / "lib" / "..")
        self.assertEqual((made.written, made.reason), (True, "running-from-it"))
        self.assertEqual(tree_of(dest), before)


class StartHereTests(TempDir):
    """write_start_here, whose words are Write-StartHere's in lib/Backup.ps1."""

    def start(self, dest, tool_there=True):
        backup.write_start_here(dest, tool_there)
        return (dest / "START HERE.txt").read_bytes().decode("utf-8")

    def test_lists_every_backup_there_oldest_first_and_a_split_one_by_its_first_piece(self):
        dest = self.folder()
        noon = datetime(2026, 12, 20, 12, 5).timestamp()
        for hours, name in enumerate(
            ("Zebra.hopover.7z", "Café.HOPOVER.7Z", "Big.hopover.7z.001", "Big.hopover.7z.002")
        ):
            write_tree(dest, {name: "a Backup"})
            os.utime(dest / name, (noon + 3600 * hours,) * 2)
        write_tree(dest, {"holiday.7z": "not a Backup"})
        (dest / "Folder.hopover.7z").mkdir()
        listed = [line for line in self.start(dest).split("\r\n") if "   made " in line]
        self.assertEqual(
            listed,
            [
                "  Zebra.hopover.7z   made 2026-12-20 12:05",
                "  Café.HOPOVER.7Z   made 2026-12-20 13:05",
                "  Big.hopover.7z.001   made 2026-12-20 14:05"
                " (the first of its pieces: keep them all together)",
            ],
        )

    def test_lists_a_backup_whose_name_isnt_utf_8(self):
        dest = self.folder()
        # How Python reads a Latin-1 name from the drive.
        write_tree(dest, {"Caf\udce9.hopover.7z": "a Backup"})
        self.assertIn("  Caf?.hopover.7z   made ", self.start(dest))

    def test_failed_refresh_only_recommends_a_marked_copy(self):
        dest = self.folder()
        write_tree(dest, {"Hopover/Hopover.cmd": "a launcher"})
        start = self.start(dest, tool_there=False)
        self.assertIn("releases/latest", start)
        self.assertNotIn("no Hopover folder", start)
        self.assertNotIn("beside this file", start)

        write_tree(dest, {"Hopover/.hopover-copy": "previous copy"})
        start = self.start(dest, tool_there=False)
        self.assertIn("Open the Hopover folder beside this file", start)
        self.assertIn("bash Hopover/hopover.sh", start)
        self.assertIn("newer", start)
        self.assertIn("releases/latest", start)
        self.assertIn("needs the network", start)

    def test_points_to_the_download_when_hopover_isnt_beside_it(self):
        start = self.start(self.folder(), tool_there=False)
        self.assertIn("https://github.com/jwh3times/hopover/releases/latest", start)
        self.assertNotIn("beside this file", start)

    def test_says_a_windows_pc_needs_the_network_only_when_the_copy_has_no_7_zip(self):
        dest = self.folder()
        self.assertIn(
            "\r\n  Hopover downloads 7-Zip there the first time, so that PC needs the network.\r\n",
            self.start(dest),
        )
        write_tree(dest, {"Hopover/lib/7zr.exe": b"7-Zip"})
        self.assertNotIn("network", self.start(dest))

    def test_says_it_in_the_words_lib_backup_ps1_uses(self):
        ps1 = (Path(__file__).resolve().parents[2] / "lib" / "Backup.ps1").read_text("utf-8")
        body = ps1[ps1.index("function Write-StartHere") : ps1.index("function Find-Backup")]
        header, windows, linux, download, footer = (
            [line.replace("''", "'") for line in re.findall(r"'((?:[^']|'')*)'", array)]
            for array in re.findall(r"\$lines \+?= @\((.*?)\)", body, re.S)
        )
        dest = self.folder()
        write_tree(dest, {"Hopover/lib/7zr.exe": b"7-Zip"})
        for tool_there, how in ((True, windows + linux), (False, download)):
            with self.subTest(tool_there=tool_there):
                self.assertEqual(
                    self.start(dest, tool_there).split("\r\n"), [*header, "", *how, *footer, ""]
                )


class SecretExtrasTests(unittest.TestCase):
    def test_names_the_same_secret_extras_items_as_lib_backup_ps1(self):
        ps1 = (Path(__file__).resolve().parents[2] / "lib" / "Backup.ps1").read_text(
            encoding="utf-8"
        )
        listed = re.search(r"^\$SecretExtras = @\(([^)]*)\)", ps1, re.M).group(1)
        self.assertEqual(sorted(re.findall(r"'([^']+)'", listed)), sorted(backup.SECRET_EXTRAS))


class MakePasswordTests(TempDir):
    """make_backup with the 7-Zip stand-in, which records its arguments and standard input."""

    def setUp(self):
        super().setUp()
        stub = self.tmp / "seven_zip_stub.py"
        stub.write_text(STUB, encoding="utf-8")
        self.record = self.tmp / "record.jsonl"
        self.seven_zip = [sys.executable, str(stub), str(self.record)]
        self.stage = self.folder()
        write_tree(self.stage, STAGING)

    def make(self, password="s3cret-pässwörd", **kw):
        backup.make_backup(
            self.stage, self.folder(), "Stub PC", password, seven_zip=self.seven_zip, **kw
        )
        lines = self.record.read_text(encoding="utf-8").splitlines()
        return [json.loads(x) for x in lines]

    def test_makes_a_backup_with_a_7zip_that_asks_for_the_password_twice_as_p7zip_16_does(self):
        with unittest.mock.patch.dict(os.environ, {"STUB_VERIFIES": "1"}):
            (run,) = self.make()
        self.assertEqual(run["stdin"], "s3cret-pässwörd\ns3cret-pässwörd\n")

    def test_asks_for_aes_with_hidden_names_and_never_puts_the_password_on_the_command_line(self):
        (run,) = self.make()
        self.assertEqual(run["args"][:5], ["a", "-t7z", "-sccUTF-8", "-bd", "-y"])
        self.assertIn("-p", run["args"])
        self.assertIn("-mhe=on", run["args"])
        self.assertFalse([a for a in run["args"] if "s3cret" in a], run["args"])

    def test_makes_an_unprotected_backup_with_no_p_and_nothing_on_standard_input(self):
        (run,) = self.make(None, encrypt=False)
        self.assertFalse([a for a in run["args"] if a.startswith("-p") or a == "-mhe=on"])
        self.assertEqual(run["stdin"], "")

    def test_the_make_command_says_it_failed_when_the_staging_folder_cannot_be_written(self):
        printed = io.StringIO()
        stdin = unittest.mock.Mock(isatty=lambda: False, buffer=io.BytesIO(b"pw\n"))
        missing = self.tmp / "no such staging folder"
        with unittest.mock.patch.object(sys, "stdin", stdin), contextlib.redirect_stdout(printed):
            code = backup.main(
                [
                    "--seven-zip",
                    sys.executable,
                    "make",
                    str(missing),
                    "--destination",
                    str(self.folder()),
                    "--name",
                    "Nowhere PC",
                ]
            )
        said = json.loads(printed.getvalue().strip().splitlines()[-1])
        self.assertEqual((code, said["result"]), (1, "failed"))

    def refused(self, password, destination=None, **kw):
        with self.assertRaises(backup.BackupError) as e:
            backup.make_backup(
                self.stage,
                destination or self.folder(),
                "Stub PC",
                password,
                seven_zip=self.seven_zip,
                **kw,
            )
        self.assertFalse(self.record.exists(), "7-Zip ran")
        return str(e.exception)

    def test_refuses_an_encrypted_backup_with_no_password(self):
        self.assertIn("needs a password", self.refused(None))

    def test_refuses_a_password_with_a_line_break(self):
        self.assertIn("line break", self.refused("two\nlines"))

    def test_refuses_a_name_a_backup_or_a_split_backups_piece_already_has_and_leaves_it_alone(self):
        for existing in ("Stub PC.hopover.7z", "Stub PC.hopover.7z.001"):
            out = self.folder()
            (out / existing).write_bytes(b"an older Backup")
            self.assertIn("already a Backup", self.refused("pw", out))
            self.assertEqual((out / existing).read_bytes(), b"an older Backup")

    def test_removes_its_pieces_when_7zip_fails_part_way(self):
        out = self.folder()
        with (
            unittest.mock.patch.dict(os.environ, {"STUB_FAILS_PART_WAY": "1"}),
            self.assertRaises(backup.BackupError) as e,
        ):
            backup.make_backup(self.stage, out, "Stub PC", "pw", seven_zip=self.seven_zip)
        self.assertIn("No space left on device", str(e.exception))
        self.assertEqual(list(out.iterdir()), [])


@unittest.skipIf(os.name != "posix", "finds commands on a POSIX PATH")
class FindSevenZipTests(TempDir):
    def path_with(self, *names):
        bin_dir = self.folder()
        for n in names:
            p = bin_dir / n
            p.write_text("#!/bin/sh\n", encoding="utf-8")
            p.chmod(0o755)
        return str(bin_dir)

    def test_finds_7z_7zz_or_7za_in_that_order(self):
        for names, want in (
            (("7za", "7zz", "7z"), "7z"),
            (("7za", "7zz"), "7zz"),
            (("7za",), "7za"),
        ):
            with unittest.mock.patch.dict(os.environ, {"PATH": self.path_with(*names)}):
                self.assertEqual(Path(backup.find_seven_zip()).name, want)

    def test_finds_nothing_when_no_7zip_is_installed(self):
        with unittest.mock.patch.dict(os.environ, {"PATH": self.path_with("7zr")}):
            self.assertIsNone(backup.find_seven_zip())


class RestoreFromBackupTests(NeedsSevenZip):
    """restore_linux.py opening the Backup it restores from."""

    def setUp(self):
        super().setUp()
        self.root = self.tmp / "restore"
        self.asked = []
        quiet = contextlib.redirect_stdout(io.StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)

    def ask(self, answer):
        def ask(prompt):
            self.asked.append(prompt)
            return answer

        return ask

    def open(self, b, dry_run=False, answer=PASSWORD):
        opened = restore_linux.open_backup(
            b, dry_run, ask=self.ask(answer), root=self.root, seven_zip=SEVEN_ZIP
        )
        self.addCleanup(restore_linux.close_backup, opened)
        return opened

    def test_a_restore_runs_against_the_copy_unpacked_into_the_restore_root(self):
        opened = self.open(self.make())
        self.assertEqual(Path(opened.folder), self.root / "Fixture PC")
        self.assertFalse(opened.temporary)
        self.assertTrue((Path(opened.folder) / "data" / "settings" / "dev" / "gitconfig").exists())
        self.assertEqual(self.asked, ["Password for Fixture PC"])

    def test_a_rerun_reuses_the_copy(self):
        b = self.make()
        first = self.open(b)
        (Path(first.folder) / "rerun.txt").write_text("x", encoding="utf-8")
        again = self.open(b)
        self.assertEqual(again.folder, first.folder)
        self.assertTrue((Path(again.folder) / "rerun.txt").exists())

    def test_a_dry_run_unpacks_into_a_temporary_copy_it_removes_and_leaves_the_restore_root_alone(
        self,
    ):
        opened = restore_linux.open_backup(
            self.make(), True, ask=self.ask(PASSWORD), root=self.root, seven_zip=SEVEN_ZIP
        )
        self.assertTrue(opened.temporary)
        self.assertTrue((Path(opened.folder) / "data").is_dir())
        self.assertFalse(self.root.exists())
        restore_linux.close_backup(opened)
        self.assertFalse(Path(opened.folder).exists())

    def test_closing_a_real_restore_keeps_its_copy_and_the_restore_root_for_the_next_run(self):
        opened = self.open(self.make())
        restore_linux.close_backup(opened)
        self.assertTrue((Path(opened.folder) / "hopover.json").exists())
        self.assertTrue(self.root.is_dir())

    def test_an_unprotected_backup_is_opened_without_asking_for_a_password(self):
        opened = self.open(self.make(password=None))
        self.assertEqual(self.asked, [])
        self.assertTrue((Path(opened.folder) / "hopover.json").exists())

    def test_a_wrong_password_stops_the_restore_before_anything_is_unpacked(self):
        with self.assertRaisesRegex(backup.BackupError, "That password doesn't open"):
            self.open(self.make(), answer="nope")
        self.assertFalse(self.root.exists())

    def test_a_backup_made_by_a_newer_hopover_stops_the_restore_before_anything_is_unpacked(self):
        with self.assertRaisesRegex(backup.BackupError, "newer Hopover"):
            self.open(self.make(files=dict(FILES, **{"hopover.json": NEWER})), dry_run=True)
        self.assertFalse(self.root.exists())


class ReadPasswordTests(unittest.TestCase):
    def piped(self, data):
        stdin = unittest.mock.Mock()
        stdin.isatty.return_value = False
        stdin.buffer = io.BytesIO(data)
        return unittest.mock.patch.object(sys, "stdin", stdin)

    def test_reads_one_line_piped_in_as_utf8(self):
        with self.piped("pässwörd\nnext line\n".encode()):
            self.assertEqual(backup.read_password("Password"), "pässwörd")

    def test_drops_the_bom_windows_powershell_puts_in_front_of_piped_text(self):
        with self.piped("\ufeffcorrect horse\r\n".encode()):
            self.assertEqual(backup.read_password("Password"), "correct horse")

    def test_gives_nothing_for_an_empty_line(self):
        with self.piped(b"\n"):
            self.assertIsNone(backup.read_password("Password"))


class NameTests(unittest.TestCase):
    def test_a_backup_is_named_by_its_file_without_the_extension(self):
        self.assertEqual(
            backup.backup_name("/media/u/E/Laptop 2026-11-27.hopover.7z"), "Laptop 2026-11-27"
        )
        self.assertEqual(backup.backup_name("/media/u/E/Laptop.hopover.7z.001"), "Laptop")

    def test_a_renamed_backup_keeps_its_own_name_less_the_extension(self):
        self.assertEqual(backup.backup_name("/home/u/Downloads/my stuff.7z"), "my stuff")

    def test_a_name_with_nothing_usable_left_is_backup(self):
        self.assertEqual(backup.backup_name("/tmp/.hopover.7z"), "Backup")


if __name__ == "__main__":
    unittest.main()
