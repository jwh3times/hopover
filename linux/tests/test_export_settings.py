"""Tests for linux/export_settings.py, the Linux settings export of a Back up's developer items
(#33): git config, package lists, the repos under the dev root, VS Code, Claude Code and Codex,
redacted and leak-scanned as Export-Settings.ps1 does on Windows. Each test builds a scratch home
and dev root, runs real git, and answers the other tools through a stand-in, so they run anywhere.
Standard library only, like the module:

    python3 -m unittest discover -s linux/tests
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import export_settings  # noqa: E402

# Token shapes the export redacts; built from parts so no scanner takes this file for a leak.
GH_TOKEN = "ghp_" + "a1B2c3D4e5F6g7H8i9J0k1L2m3N4"
NPM_TOKEN = "npm_" + "Z9y8X7w6V5u4T3s2R1q0P9o8N7m6L5k4"


def git(*args, cwd=None):
    subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True, text=True, timeout=60)


class Machine:
    """A scratch home and dev root, and a stand-in for the tools the export asks: git runs for
    real, every other tool answers from `tools` (its name to its output for each command), and a
    tool not in it isn't installed."""

    def __init__(self, test):
        # TemporaryDirectory retries read-only Git objects on Windows and reports cleanup errors.
        scratch = tempfile.TemporaryDirectory(prefix="hopover-export-")
        test.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.home = self.root / "home"
        self.dev = self.root / "home" / "dev"
        self.out = self.root / "out"
        self.secrets = self.root / "secrets"
        self.dev.mkdir(parents=True)
        self.tools = {}

    def git_env(self):
        """git as the scratch home's user: its own global config, none of the system's."""
        env = dict(os.environ)
        env.update(
            HOME=str(self.home),
            XDG_CONFIG_HOME=str(self.home / ".config"),
            GIT_CONFIG_NOSYSTEM="1",
            GIT_AUTHOR_NAME="Test",
            GIT_AUTHOR_EMAIL="test@example.invalid",
            GIT_COMMITTER_NAME="Test",
            GIT_COMMITTER_EMAIL="test@example.invalid",
        )
        env.pop("GIT_CONFIG_GLOBAL", None)
        return env

    def file(self, rel, text):
        p = self.home / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8", newline="\n")
        return p

    def run(self, args):
        if args[0] == "git":
            try:
                r = subprocess.run(
                    args, capture_output=True, text=True, timeout=60, env=self.git_env()
                )
            except OSError:
                return 127, ""
            return r.returncode, r.stdout
        answers = self.tools.get(args[0])
        if answers is None:
            return 127, ""
        # A command the tool has no answer for fails, as `docker info` does with Docker stopped.
        key = " ".join(args[1:])
        return (0, answers[key]) if key in answers else (1, "")

    def export(self, secrets=False, **kw):
        return export_settings.export(
            self.out,
            home=self.home,
            dev_root=self.dev,
            secrets_dir=self.secrets if secrets else None,
            run=self.run,
            **kw,
        )

    def read(self, rel):
        return (self.out / rel).read_text(encoding="utf-8")


class OutputFolder(unittest.TestCase):
    def test_rebuilds_its_own_output_on_every_run(self):
        m = Machine(self)
        m.file(".npmrc", "fund=false\n")
        m.export()
        (m.home / ".npmrc").unlink()
        m.export()
        self.assertFalse((m.out / "dev" / "npmrc").exists())

    def test_refuses_to_overwrite_a_folder_it_did_not_make(self):
        m = Machine(self)
        m.out.mkdir()
        (m.out / "mine.txt").write_text("keep\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            m.export()
        self.assertEqual((m.out / "mine.txt").read_text(encoding="utf-8"), "keep\n")


class GitConfig(unittest.TestCase):
    def test_copies_the_git_config_with_its_tokens_redacted(self):
        m = Machine(self)
        m.file(
            ".gitconfig",
            "[user]\n\tname = Someone\n"
            f'[url "https://someone:{GH_TOKEN}@github.com/"]\n\tinsteadOf = https://github.com/\n',
        )
        m.export()
        text = m.read("dev/gitconfig")
        self.assertIn("name = Someone", text)
        self.assertNotIn(GH_TOKEN, text)
        self.assertIn("https://someone:<redacted>@github.com/", text)

    def test_leaves_a_reference_to_a_secret_as_it_is(self):
        m = Machine(self)
        npmrc = "//registry.npmjs.org/:_authToken=${NPM_TOKEN}\npassword=%NPM_PASS%\n"
        m.file(".npmrc", npmrc)
        m.export()
        self.assertEqual(m.read("dev/npmrc"), npmrc)
        self.assertIn("Values redacted from copied files: **0**", m.read("README.md"))

    def test_copies_the_global_gitignore_and_npmrc(self):
        m = Machine(self)
        m.file(".gitconfig", "[core]\n\texcludesfile = ~/.config/git/ignore\n")
        m.file(".config/git/ignore", "*.swp\n")
        m.file(".npmrc", f"//registry.npmjs.org/:_authToken={NPM_TOKEN}\nfund=false\n")
        m.export()
        self.assertEqual(m.read("dev/gitignore_global"), "*.swp\n")
        npmrc = m.read("dev/npmrc")
        self.assertNotIn(NPM_TOKEN, npmrc)
        self.assertIn("_authToken=<redacted>", npmrc)
        self.assertIn("fund=false", npmrc)


class PackageLists(unittest.TestCase):
    def test_lists_the_global_packages_under_the_windows_keys(self):
        m = Machine(self)
        gobin = m.home / "go" / "bin"
        gobin.mkdir(parents=True)
        (gobin / "gopls").write_text("", encoding="utf-8")
        m.file(".local/share/powershell/Modules/Pester/5.7.1/Pester.psd1", "@{}\n")
        m.tools = {
            "npm": {
                "ls -g --depth=0 --json": json.dumps(
                    {"dependencies": {"npm": {}, "corepack": {}, "typescript": {}, "pnpm": {}}}
                )
            },
            "dotnet": {
                "tool list -g": "Package Id      Version      Commands\n"
                "-------------------------------------------\n"
                "dotnet-ef       9.0.0        dotnet-ef\n"
            },
            "go": {
                "env GOPATH": str(m.home / "go") + "\n",
                f"version -m {gobin / 'gopls'}": f"{gobin / 'gopls'}: go1.23\n"
                "\tpath\tgolang.org/x/tools/gopls\n\tmod\tgolang.org/x/tools/gopls\tv0.16.0\n",
            },
            "cargo": {"install --list": "ripgrep v14.1.0:\n    rg\nbat v0.24.0:\n    bat\n"},
            "uv": {"tool list": "ruff v0.8.0\n- ruff\n"},
        }
        m.export()
        self.assertEqual(
            json.loads(m.read("dev/packages.json")),
            {
                "Choco": [],
                "Npm": ["typescript", "pnpm"],
                "Dotnet": ["dotnet-ef"],
                "Go": ["golang.org/x/tools/gopls"],
                "Cargo": ["ripgrep", "bat"],
                "Uv": ["ruff"],
                "PowerShell": ["Pester"],
            },
        )
        md = m.read("dev/packages.md")
        self.assertIn("npm install -g typescript pnpm", md)
        self.assertIn("go install golang.org/x/tools/gopls@latest", md)

    def test_lists_nothing_for_tools_that_are_not_installed(self):
        m = Machine(self)
        m.export()
        packages = json.loads(m.read("dev/packages.json"))
        self.assertEqual([v for v in packages.values() if v], [])
        self.assertEqual(
            list(packages), ["Choco", "Npm", "Dotnet", "Go", "Cargo", "Uv", "PowerShell"]
        )


class Docker(unittest.TestCase):
    def test_lists_volumes_containers_and_images_when_docker_runs(self):
        m = Machine(self)
        m.tools = {
            "docker": {
                "info --format {{.ServerVersion}}": "27.3.1\n",
                "volume ls --format {{.Name}}": "pgdata\nredis-cache\n",
                "ps -a --format {{.Names}}  {{.Image}}  {{.Status}}": "db  postgres:16  Exited (0)\n",
                "image ls --format {{.Repository}}:{{.Tag}}  {{.Size}}": "postgres:16  432MB\n",
            }
        }
        m.export()
        md = m.read("dev/wsl-docker.md")
        self.assertIn("### Volumes (2)", md)
        self.assertIn("- pgdata\n", md)
        self.assertIn("- redis-cache\n", md)
        self.assertIn("- db  postgres:16  Exited (0)\n", md)
        self.assertIn("- postgres:16  432MB\n", md)

    def test_says_when_docker_is_not_running(self):
        m = Machine(self)
        m.tools = {"docker": {}}
        m.export()
        self.assertIn("Docker isn't running", m.read("dev/wsl-docker.md"))

    def test_says_when_docker_gives_no_answer_or_no_list_and_stops_asking(self):
        silent = (export_settings.NO_ANSWER, "")
        for command, answer, says in (
            ("info", silent, "didn't answer"),
            ("info", (0, "\n"), "isn't running"),  # an older client, with Docker stopped
            ("volume", silent, "didn't list its volumes"),
            ("volume", (1, ""), "didn't list its volumes"),
            ("ps", silent, "didn't answer"),
            ("image", silent, "didn't answer"),
        ):
            with self.subTest(command=command, answer=answer):
                m = Machine(self)
                asked = []

                def run(args, m=m, asked=asked, command=command, answer=answer):
                    if args[0] != "docker":
                        return Machine.run(m, args)
                    asked.append(args[1])
                    return answer if args[1] == command else (0, "x\n")

                m.run = run
                m.export()
                md = m.read("dev/wsl-docker.md")
                self.assertIn(f"Docker {says}", md)
                self.assertNotIn("### Volumes", md)
                self.assertEqual(asked[-1], command)

    def test_waits_only_so_long_for_dockers_answers_but_not_for_a_volumes_archive(self):
        done = SimpleNamespace(returncode=0, stdout="")
        for args, seconds in (
            (["docker", "info"], export_settings.DOCKER_SECONDS),
            (["docker", "volume", "ls"], export_settings.DOCKER_SECONDS),
        ):
            with mock.patch.object(subprocess, "run", return_value=done) as ran:
                export_settings.run_command(args)
            self.assertEqual(ran.call_args.kwargs["timeout"], seconds, args)

        # Eleven 30-second waits are more than the old 5-minute limit. The engine keeps answering.
        with (
            mock.patch.object(subprocess, "Popen") as start,
            mock.patch.object(subprocess, "run", return_value=done) as check,
        ):
            waited = start.return_value.wait
            start.return_value.poll.return_value = 0
            waited.side_effect = [subprocess.TimeoutExpired("docker", 30)] * 11 + [0]
            self.assertEqual(export_settings.run_command(["docker", "run", "--rm"]), (0, ""))
            self.assertEqual(waited.call_count, 12)
            self.assertEqual(check.call_count, 11)
            self.assertEqual(check.call_args.args[0][:2], ["docker", "info"])
            self.assertEqual(check.call_args.kwargs["timeout"], export_settings.DOCKER_SECONDS)

    def test_stops_the_volume_client_and_its_container_when_the_engine_stops_answering(self):
        with (
            mock.patch.object(subprocess, "Popen") as start,
            mock.patch.object(
                subprocess, "run", side_effect=subprocess.TimeoutExpired("docker", 30)
            ) as check,
        ):
            client = start.return_value
            client.poll.return_value = None
            client.wait.side_effect = [subprocess.TimeoutExpired("docker", 30), 1]
            code, _ = export_settings.run_command(["docker", "run", "--rm"])
            self.assertEqual(code, export_settings.NO_ANSWER)
            client.kill.assert_called_once()
            name = start.call_args.args[0][3]
            self.assertTrue(name.startswith("hopover-"))
            self.assertEqual(check.call_args.args[0], ["docker", "rm", "-f", name])
            self.assertEqual(check.call_args.kwargs["timeout"], export_settings.DOCKER_SECONDS)

    def test_tells_a_docker_that_never_answered_from_one_that_isnt_installed(self):
        for error, code in (
            (subprocess.TimeoutExpired("docker", 30), export_settings.NO_ANSWER),
            (FileNotFoundError(), 127),
        ):
            with mock.patch.object(subprocess, "run", side_effect=error):
                self.assertEqual(export_settings.run_command(["docker", "info"]), (code, ""))

    @unittest.skipIf(os.name != "posix", "the stand-in is a shell script")
    def test_gives_up_on_a_docker_that_never_answers_and_stops_its_client(self):
        m = Machine(self)
        tools = m.home / "bin"
        tools.mkdir()
        docker = tools / "docker"
        docker.write_text(f'#!/bin/sh\necho $$ > "{tools}/pid"\nexec sleep 60\n')
        docker.chmod(0o755)
        path = f"{tools}{os.pathsep}{os.environ['PATH']}"
        with (
            mock.patch.dict(os.environ, {"PATH": path}),
            mock.patch.object(export_settings, "DOCKER_SECONDS", 2),
        ):
            answer = export_settings.run_command(["docker", "info"])
        self.assertEqual(answer, (export_settings.NO_ANSWER, ""))
        with self.assertRaises(ProcessLookupError):
            os.kill(int((tools / "pid").read_text()), 0)


class Editors(unittest.TestCase):
    def test_copies_vs_code_settings_snippets_and_extensions(self):
        m = Machine(self)
        m.file(".config/Code/User/settings.json", '{ "editor.fontSize": 14 }\n')
        m.file(".config/Code/User/keybindings.json", "[]\n")
        m.file(".config/Code/User/snippets/python.json", "{}\n")
        m.tools = {"code": {"--list-extensions": "ms-python.python\nnot an id\neamodio.gitlens\n"}}
        m.export()
        self.assertEqual(m.read("vscode/settings.json"), '{ "editor.fontSize": 14 }\n')
        self.assertEqual(m.read("vscode/keybindings.json"), "[]\n")
        self.assertEqual(m.read("vscode/snippets/python.json"), "{}\n")
        self.assertEqual(m.read("vscode/extensions.txt"), "ms-python.python\neamodio.gitlens\n")
        self.assertIn("code --install-extension eamodio.gitlens", m.read("vscode/extensions.md"))

    def test_copies_claude_code_config_memory_and_skill_names(self):
        m = Machine(self)
        m.file(".claude/CLAUDE.md", "# Mine\n")
        m.file(".claude/settings.json", '{ "theme": "dark" }\n')
        m.file(".claude/agents/reviewer.md", "a reviewer\n")
        m.file(".claude/plugins/installed_plugins.json", "{}\n")
        m.file(".claude/projects/-home-me-dev-app/memory/MEMORY.md", "- a fact\n")
        m.file(".claude/skills/tidy/SKILL.md", "tidy\n")
        # Only Codex's .system folder is its own built-in skills; the Windows export lists this.
        m.file(".claude/skills/.system/SKILL.md", "mine\n")
        # Never captured: the sign-in session.
        m.file(".claude/.credentials.json", '{ "token": "session" }\n')
        m.export()
        self.assertEqual(m.read("claude/CLAUDE.md"), "# Mine\n")
        self.assertEqual(m.read("claude/settings.json"), '{ "theme": "dark" }\n')
        self.assertEqual(m.read("claude/agents/reviewer.md"), "a reviewer\n")
        self.assertEqual(m.read("claude/plugins/installed_plugins.json"), "{}\n")
        self.assertEqual(m.read("claude/memory/-home-me-dev-app/MEMORY.md"), "- a fact\n")
        self.assertIn("- tidy", m.read("claude/skills.md"))
        self.assertIn("- .system", m.read("claude/skills.md"))
        self.assertEqual([p for p in m.out.rglob("*credentials*")], [])

    def test_copies_vs_code_from_another_build_the_restore_knows(self):
        m = Machine(self)
        m.file(".config/VSCodium/User/settings.json", '{ "a": 1 }\n')
        # Code is installed too, but never opened: the settings are VSCodium's.
        m.tools = {
            "code": {"--version": "1.96.0\n"},
            "codium": {"--list-extensions": "ms-python.python\n"},
        }
        m.export()
        self.assertEqual(m.read("vscode/settings.json"), '{ "a": 1 }\n')
        self.assertEqual(m.read("vscode/extensions.txt"), "ms-python.python\n")

    def test_copies_vs_code_installed_from_flathub(self):
        m = Machine(self)
        m.file(".var/app/com.visualstudio.code/config/Code/User/settings.json", '{ "b": 2 }\n')
        m.tools = {"flatpak": {"run com.visualstudio.code --list-extensions": "eamodio.gitlens\n"}}
        m.export()
        self.assertEqual(m.read("vscode/settings.json"), '{ "b": 2 }\n')
        self.assertEqual(m.read("vscode/extensions.txt"), "eamodio.gitlens\n")

    def test_skips_mcp_servers_when_claude_json_is_not_an_object(self):
        m = Machine(self)
        m.file(".claude.json", "[]\n")
        m.file(".claude/CLAUDE.md", "# Mine\n")
        m.export()
        self.assertFalse((m.out / "claude" / "mcp-servers.json").exists())
        self.assertIn("skipped: couldn't read ~/.claude.json", m.read("README.md"))
        self.assertEqual(m.read("claude/CLAUDE.md"), "# Mine\n")

    def test_exports_mcp_servers_with_env_and_header_values_hidden(self):
        m = Machine(self)
        servers = {
            "mcpServers": {
                "search": {
                    "command": "npx",
                    "args": ["search-mcp"],
                    "env": {"SEARCH_KEY": "Hidden1Value2Here"},
                }
            },
            "projects": {
                "/home/me/dev/app": {
                    "mcpServers": {
                        "api": {"url": "https://x.example", "headers": {"X-Auth": "Header3Value4"}}
                    },
                    "history": ["machine state"],
                },
                "/home/me/dev/none": {"mcpServers": {}},
            },
            "numStartups": 12,
        }
        m.file(".claude.json", json.dumps(servers))
        m.export(secrets=True)
        mcp = json.loads(m.read("claude/mcp-servers.json"))
        self.assertEqual(
            mcp,
            {
                "user": {
                    "search": {
                        "command": "npx",
                        "args": ["search-mcp"],
                        "env": {"SEARCH_KEY": "<redacted>"},
                    }
                },
                "projects": {
                    "/home/me/dev/app": {
                        "api": {"url": "https://x.example", "headers": {"X-Auth": "<redacted>"}}
                    }
                },
            },
        )
        whole = json.loads(
            (m.secrets / "settings" / "claude" / "mcp-servers.json").read_text(encoding="utf-8")
        )
        self.assertEqual(whole["user"]["search"]["env"], {"SEARCH_KEY": "Hidden1Value2Here"})
        self.assertEqual(
            whole["projects"]["/home/me/dev/app"]["api"]["headers"], {"X-Auth": "Header3Value4"}
        )

    def test_copies_codex_config_rules_and_scripts(self):
        m = Machine(self)
        m.file(".codex/config.toml", 'model = "gpt"\n')
        m.file(".codex/AGENTS.md", "# Rules\n")
        m.file(".codex/rules/default.rules", "allow\n")
        m.file(".codex/notify.sh", "#!/bin/sh\n")
        m.file(".codex/skills/plan/SKILL.md", "plan\n")
        m.file(".codex/skills/.system/x/SKILL.md", "built in\n")
        # Never captured: the sign-in.
        m.file(".codex/auth.json", '{ "token": "session" }\n')
        m.export()
        self.assertEqual(m.read("codex/config.toml"), 'model = "gpt"\n')
        self.assertEqual(m.read("codex/AGENTS.md"), "# Rules\n")
        self.assertEqual(m.read("codex/rules/default.rules"), "allow\n")
        self.assertEqual(m.read("codex/notify.sh"), "#!/bin/sh\n")
        skills = m.read("codex/skills.md")
        self.assertIn("- plan", skills)
        self.assertNotIn(".system", skills)
        self.assertFalse((m.out / "codex" / "auth.json").exists())


class Repos(unittest.TestCase):
    def repo(self, m, rel, url=None, ignore=""):
        path = m.dev / rel
        path.mkdir(parents=True)
        run = lambda *a: git(*a, cwd=path)  # noqa: E731
        subprocess.run(
            ["git", "init", "-q", "-b", "main"], cwd=path, check=True, env=m.git_env(), timeout=60
        )
        (path / "README.md").write_text("hi\n", encoding="utf-8")
        if ignore:
            (path / ".gitignore").write_text(ignore, encoding="utf-8")
        subprocess.run(["git", "add", "-A"], cwd=path, check=True, env=m.git_env(), timeout=60)
        subprocess.run(
            ["git", "commit", "-q", "-m", "first"],
            cwd=path,
            check=True,
            env=m.git_env(),
            timeout=60,
        )
        if url:
            run("remote", "add", "origin", url)
        return path

    def test_lists_each_repo_with_its_remote_branch_and_gitignored_local_files(self):
        m = Machine(self)
        app = self.repo(m, "app", url="https://example.invalid/app.git", ignore=".env\nbuild/\n")
        (app / ".env").write_text("KEY=1\n", encoding="utf-8")
        (app / "build").mkdir()
        (app / "build" / "out.js").write_text("", encoding="utf-8")
        self.repo(m, "group/lib", url="https://example.invalid/lib.git")
        m.export()
        repos = json.loads(m.read("dev/repos.json"))
        self.assertEqual(
            repos,
            [
                {
                    "Path": "app",
                    "Url": "https://example.invalid/app.git",
                    "Branch": "main",
                    "LocalFiles": [".env"],
                },
                {
                    "Path": "group/lib",
                    "Url": "https://example.invalid/lib.git",
                    "Branch": "main",
                    "LocalFiles": [],
                },
            ],
        )
        self.assertIn(
            f'git clone https://example.invalid/app.git "{(m.dev / "app").as_posix()}"',
            m.read("dev/repos.md"),
        )

    def test_does_not_count_its_own_output_inside_a_repo_as_a_change(self):
        m = Machine(self)
        self.repo(m, "app", url="https://example.invalid/app.git")
        m.out = m.dev / "app" / "settings"
        m.export()
        self.assertIn("| app | 1 unpushed commit(s) |", m.read("dev/repos.md"))

    def test_reports_work_a_fresh_clone_would_lose(self):
        m = Machine(self)
        dirty = self.repo(m, "dirty", url="https://example.invalid/dirty.git")
        (dirty / "README.md").write_text("changed\n", encoding="utf-8")
        self.repo(m, "local-only")
        used = self.repo(m, "tools/upstream", url="https://example.invalid/up.git")
        (used / "README.md").write_text("changed\n", encoding="utf-8")
        loose = m.dev / "notes"
        loose.mkdir()
        (loose / "plan.txt").write_text("a plan\n", encoding="utf-8")
        (m.dev / "todo.txt").write_text("x\n", encoding="utf-8")
        m.export(use_only=["tools/upstream"])
        md = m.read("dev/repos.md")
        self.assertIn("| dirty | 1 unpushed commit(s); 1 uncommitted change(s) |", md)
        self.assertIn("| local-only | no remote; 1 unpushed commit(s) |", md)
        self.assertNotIn(
            "| tools/upstream |", md.split("## Files not in any repo")[0].split("Not checked")[0]
        )
        self.assertIn("Not checked (use-only repos", md)
        self.assertIn("| notes | 1 |", md)
        self.assertIn("`todo.txt`", md)

    def test_finds_repos_only_as_deep_as_the_repo_depth(self):
        m = Machine(self)
        self.repo(m, "a/b/c/deep", url="https://example.invalid/deep.git")
        self.repo(m, "a/b/mid", url="https://example.invalid/mid.git")
        self.repo(m, "a/near", url="https://example.invalid/near.git")
        m.export(repo_depth=1)
        self.assertEqual([r["Path"] for r in json.loads(m.read("dev/repos.json"))], ["a/near"])

    @unittest.skipUnless(
        os.name == "posix" and hasattr(os, "geteuid") and os.geteuid() != 0,
        "needs a folder its user can't read: POSIX, not root",
    )
    def test_carries_on_past_a_folder_it_cannot_read(self):
        m = Machine(self)
        self.repo(m, "a/near", url="https://example.invalid/near.git")
        locked = m.dev / "a" / "locked"
        locked.mkdir()
        (m.dev / "loose" / "locked").mkdir(parents=True)
        for p in (locked, m.dev / "loose" / "locked"):
            p.chmod(0)
            self.addCleanup(p.chmod, 0o755)
        m.export()
        self.assertEqual([r["Path"] for r in json.loads(m.read("dev/repos.json"))], ["a/near"])


class PasswordsAndKeys(unittest.TestCase):
    def test_keeps_the_original_of_a_redacted_file_in_the_secrets_part(self):
        m = Machine(self)
        npmrc = f"//registry.npmjs.org/:_authToken={NPM_TOKEN}\n"
        m.file(".npmrc", npmrc)
        m.file(".gitconfig", "[user]\n\tname = Someone\n")
        m.export(secrets=True)
        self.assertEqual(
            (m.secrets / "settings" / "dev" / "npmrc").read_text(encoding="utf-8"), npmrc
        )
        # A file that lost nothing to redaction has no copy there.
        self.assertFalse((m.secrets / "settings" / "dev" / "gitconfig").exists())

    def test_without_a_secrets_part_no_file_holds_a_secret(self):
        m = Machine(self)
        m.file(".npmrc", f"//registry.npmjs.org/:_authToken={NPM_TOKEN}\n")
        m.export()
        self.assertFalse(m.secrets.exists())
        for f in m.out.rglob("*"):
            if f.is_file():
                self.assertNotIn(NPM_TOKEN, f.read_text(encoding="utf-8"), f)

    def test_refuses_a_secrets_part_inside_the_output_or_around_it(self):
        m = Machine(self)
        # An output folder it made itself, which it would otherwise rebuild.
        m.export()
        for out, part in ((m.out, m.out / "secrets"), (m.secrets / "out", m.secrets)):
            with self.assertRaisesRegex(ValueError, "must be a folder of its own"):
                export_settings.export(
                    out, home=m.home, dev_root=m.dev, secrets_dir=part, run=m.run
                )


class SecretVariables(unittest.TestCase):
    """The secret environment variables a shell startup file exports: named in the export, with
    their values only in the passwords and keys part, as Export-Settings.ps1 keeps Windows' user
    variables."""

    def env(self, m):
        return json.loads(m.read("windows/env-user.json"))

    def held(self, m):
        return json.loads((m.secrets / "env-user.json").read_text(encoding="utf-8"))

    def test_names_a_secret_variable_and_keeps_its_value_in_the_secrets_part(self):
        m = Machine(self)
        m.file(".bashrc", f"alias ll='ls -l'\nexport GITHUB_TOKEN={GH_TOKEN}\nexport EDITOR=vim\n")
        m.export(secrets=True)
        self.assertEqual(self.env(m), {"Variables": {}, "SecretNames": ["GITHUB_TOKEN"]})
        self.assertEqual(self.held(m), {"Variables": {"GITHUB_TOKEN": GH_TOKEN}})
        self.assertIn("`GITHUB_TOKEN`", m.read("README.md"))
        for f in m.out.rglob("*"):
            if f.is_file():
                self.assertNotIn(GH_TOKEN, f.read_text(encoding="utf-8"), f)

    def test_finds_a_secret_by_its_value_whatever_its_name(self):
        m = Machine(self)
        value = "Ab12Cd34Ef56Gh78Ij90Kl12"
        m.file(".zshrc", f"export SERVICE_THING={value}\nexport GOPATH=/home/me/go\n")
        m.export(secrets=True)
        self.assertEqual(self.env(m)["SecretNames"], ["SERVICE_THING"])
        self.assertEqual(self.held(m)["Variables"], {"SERVICE_THING": value})

    def test_names_a_secret_set_from_a_command_or_another_variable_without_a_value(self):
        m = Machine(self)
        m.file(
            ".bashrc",
            'export API_TOKEN="$(pass show api)"\n'
            "export DB_PASSWORD=$OTHER\n"
            "export NPM_KEY=`cat ~/.npmkey`\n",
        )
        m.export(secrets=True)
        self.assertEqual(self.env(m)["SecretNames"], ["API_TOKEN", "DB_PASSWORD", "NPM_KEY"])
        self.assertFalse((m.secrets / "env-user.json").exists())

    def test_reads_quoted_values_environment_d_and_a_restores_own_file(self):
        m = Machine(self)
        m.file(".config/environment.d/50-keys.conf", "OPENAI_API_KEY=sk-from-environment-d\n")
        # As restore_linux.py's write_secret_env quotes a value with a single quote in it.
        m.file(
            ".config/hopover/secret-env.sh",
            "export SMTP_PASSWORD='it'\"'\"'s a secret'\nexport GH_PAT=\"double quoted pat\"\n",
        )
        m.file(
            ".profile", "export SMTP_PASSWORD=older # a comment\nexport DB_PASS=a#b # c\nAPI_KEY=\n"
        )
        m.export(secrets=True)
        self.assertEqual(
            self.held(m)["Variables"],
            {
                "DB_PASS": "a#b",
                "GH_PAT": "double quoted pat",
                "OPENAI_API_KEY": "sk-from-environment-d",
                "SMTP_PASSWORD": "it's a secret",
            },
        )
        self.assertNotIn("API_KEY", self.env(m)["SecretNames"])

    def test_reads_values_as_the_shell_does(self):
        m = Machine(self)
        m.file(
            ".bashrc",
            f"export GITHUB_TOKEN={GH_TOKEN}; echo hi\n"
            "export EDITOR=vim SMTP_PASSWORD=two-on-a-line\n"
            'export DB_PASS="a\\$b" && true\n'
            "MAIL_PWD=set-then-exported\nexport MAIL_PWD\n",
        )
        m.file(".config/environment.d/60.conf", "# a comment\nNPM_TOKEN=not #a comment\n")
        m.export(secrets=True)
        self.assertEqual(
            self.held(m)["Variables"],
            {
                "DB_PASS": "a$b",
                "GITHUB_TOKEN": GH_TOKEN,
                "MAIL_PWD": "set-then-exported",
                "NPM_TOKEN": "not #a comment",
                "SMTP_PASSWORD": "two-on-a-line",
            },
        )

    def test_reads_declare_x_and_keeps_a_value_a_command_prefix_does_not_change(self):
        m = Machine(self)
        m.file(
            ".bashrc",
            "declare -x GH_PAT=from-declare\ntypeset -x NPM_PASS=from-typeset\n"
            "export GH_TOKEN=real\nGH_TOKEN=for-one-command git push\n"
            "export API_KEY=\n"
            "export GREETING=abcdefghijklmnopqrstuvwxyz\n",
        )
        m.export(secrets=True)
        self.assertEqual(
            self.held(m)["Variables"],
            {"GH_PAT": "from-declare", "GH_TOKEN": "real", "NPM_PASS": "from-typeset"},
        )
        # Set to nothing, API_KEY has no secret to carry; a long word with no digit isn't a token.
        self.assertEqual(self.env(m)["SecretNames"], ["GH_PAT", "GH_TOKEN", "NPM_PASS"])

    def test_the_leak_scan_takes_out_a_copied_file_holding_a_secret_variables_value(self):
        m = Machine(self)
        value = "Ab12Cd34Ef56Gh78Ij90Kl12"
        m.file(".profile", f"export SERVICE_THING={value}\n")
        m.file(".claude/CLAUDE.md", f"# Mine\nThe service answers to {value}.\n")
        self.assertEqual(m.export(secrets=True), ["claude/CLAUDE.md"])
        self.assertIn(value, (m.secrets / "settings/claude/CLAUDE.md").read_text(encoding="utf-8"))
        for f in m.out.rglob("*"):
            if f.is_file():
                self.assertNotIn(value, f.read_text(encoding="utf-8"), f)

    def test_leaves_out_what_the_shell_does_not_export(self):
        m = Machine(self)
        m.file(
            ".bashrc",
            "login() {\n  password=only-a-local\n}\n"
            "GH_TOKEN=for-one-command git push\n"
            "echo export API_TOKEN=in-a-string\n",
        )
        m.export(secrets=True)
        self.assertEqual(self.env(m)["SecretNames"], [])

    def test_matches_export_settings_ps1s_tests(self):
        ps1 = (Path(__file__).resolve().parents[2] / "Export-Settings.ps1").read_text(
            encoding="utf-8"
        )
        name = re.search(r"function Test-SecretName.*?\n}", ps1, re.S).group(0)
        value = re.search(r"function Test-SecretValue.*?\n}", ps1, re.S).group(0)
        self.assertIn(f"'(?i){export_settings.SECRET_NAME_END}'", name)
        self.assertIn("-ge 24", value)
        for pattern in export_settings.SECRET_VALUE_SHAPE:
            self.assertIn(f"'{pattern}'", value)

    def test_leaves_out_variables_that_are_not_secret(self):
        m = Machine(self)
        m.file(".profile", "export EDITOR=vim\nPATH=$HOME/bin:$PATH\nexport LANG=en_US.UTF-8\n")
        m.export(secrets=True)
        self.assertEqual(self.env(m), {"Variables": {}, "SecretNames": []})
        self.assertFalse((m.secrets / "env-user.json").exists())
        self.assertIn("_none_", m.read("README.md"))

    def test_without_a_secrets_part_names_it_only(self):
        m = Machine(self)
        m.file(".profile", f"export GITHUB_TOKEN={GH_TOKEN}\n")
        m.export()
        self.assertEqual(self.env(m)["SecretNames"], ["GITHUB_TOKEN"])
        self.assertFalse(m.secrets.exists())


class CaptureOptions(unittest.TestCase):
    """What the Options tell a capture: the optional app-data items to add or leave out, read as
    lists or as one name (appData.include and appData.exclude), for the extras and the scan."""

    def options(self, config):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        root = Path(scratch.name)
        (root / "config.json").write_text(json.dumps(config), encoding="utf-8")
        old = os.environ.get("HOPOVER_OPTIONS")
        os.environ["HOPOVER_OPTIONS"] = str(root / "no-options.json")
        try:
            return export_settings.capture_options(root, dev_root=str(root / "dev"))
        finally:
            if old is None:
                del os.environ["HOPOVER_OPTIONS"]
            else:
                os.environ["HOPOVER_OPTIONS"] = old

    def test_reads_the_optional_items_to_add_and_leave_out(self):
        o = self.options({"appData": {"include": ["app-ssh", "app-*"], "exclude": "app-gpg"}})
        self.assertEqual((o.app_include, o.app_exclude), (["app-ssh", "app-*"], ["app-gpg"]))

    def test_adds_and_leaves_out_nothing_without_them(self):
        o = self.options({"appData": "not a section"})
        self.assertEqual((o.app_include, o.app_exclude), ([], []))


class LeakScan(unittest.TestCase):
    def test_removes_a_file_that_still_holds_a_secret_value_and_names_it(self):
        m = Machine(self)
        value = "Plain1Value2Seen3Twice"
        # Redacted in .npmrc, where its key names it a secret; left whole in the git config,
        # where nothing marks it as one.
        m.file(".npmrc", f"password={value}\n")
        m.file(".gitconfig", f"[alias]\n\tsay = !echo {value}\n")
        leaks = m.export(secrets=True)
        self.assertEqual(leaks, ["dev/gitconfig"])
        self.assertFalse((m.out / "dev" / "gitconfig").exists())
        self.assertIn("- dev/gitconfig", m.read("README.md"))
        # The secrets part keeps it, so a Backup with passwords and keys still restores it.
        self.assertIn(
            value, (m.secrets / "settings" / "dev" / "gitconfig").read_text(encoding="utf-8")
        )


if __name__ == "__main__":
    unittest.main()
