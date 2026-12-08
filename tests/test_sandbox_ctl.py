#!/usr/bin/env python3
"""Comprehensive unit and integration test suite for Python sandbox-ctl."""

from __future__ import annotations

import importlib.machinery
import importlib.util
import json
import subprocess
import sys
from pathlib import Path
from types import ModuleType
from typing import Any

import pytest

SANDBOX_CTL_PATH = Path(__file__).resolve().parent.parent / "scripts" / "sandbox-ctl"


def load_sandbox_ctl() -> ModuleType:
    """Load the extensionless sandbox-ctl script as a Python module."""
    loader = importlib.machinery.SourceFileLoader("sandbox_ctl", str(SANDBOX_CTL_PATH))
    spec = importlib.util.spec_from_loader("sandbox_ctl", loader)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules["sandbox_ctl"] = mod
    spec.loader.exec_module(mod)
    return mod


sctl = load_sandbox_ctl()


@pytest.fixture()
def isolated_home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Isolate HOME, XDG_CONFIG_HOME, and XDG_RUNTIME_DIR into tmp_path."""
    home = tmp_path / "home"
    xdg_cfg = home / ".config"
    xdg_run = tmp_path / "run"
    home.mkdir()
    xdg_cfg.mkdir()
    xdg_run.mkdir()
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(xdg_cfg))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(xdg_run))
    monkeypatch.delenv("SANDBOX_SUDO_ENABLED", raising=False)
    return home


def test_merge_env_deletion_and_override() -> None:
    """Setting a key to None deletes inherited general env/secrets."""
    base = {"A": "1", "B": "2", "GH_TOKEN": "kpxc://a:b"}
    override: dict[str, str | None] = {"B": "new", "GH_TOKEN": None, "C": "3"}
    merged = sctl.merge_env(base, override)
    assert merged == {"A": "1", "B": "new", "C": "3"}


def test_yaml_parse_and_profile_inheritance(isolated_home: Path) -> None:
    """Verify general -> binary/service inheritance, extendable mounts, and env deletion."""
    raw = {
        "schema_version": 1,
        "name": "mypai",
        "engine": "bwrap",
        "private_basepath": "~/agent-private",
        "general": {
            "capabilities": {"pid_share": True, "wayland": False, "dbus": False, "systemd": True},
            "mounts": {"private": ["lifeos"], "extra": ["~/agent-shared:agent-shared"]},
            "env": {"KEEP": "yes", "DROP_ME": "secret"},
            "secrets": {
                "GH_TOKEN": "kpxc://browser/important/github.com:GH_PUBLIC_READONLY",
                "HF_TOKEN": "kpxc://browser/huggingface.co:HF_TOKEN_READONLY",
            },
        },
        "service": {
            "enabled": True,
            "cmd": "/usr/bin/bun",
            "args": ["run", "pulse.ts"],
            "mounts": {"extra": ["/data/logs:logs:ro"]},
            "env": {"DROP_ME": None, "SVC_ONLY": "1"},
            "secrets": {"HF_TOKEN": None},
        },
        "isolated_helper": {
            "enabled": True,
            "cmd": "/usr/bin/python3",
            "args": ["helper.py"],
            "expose_sockets": [
                {
                    "src": "$XDG_RUNTIME_DIR/mypai-helper/helper.sock",
                    "dst": "$XDG_RUNTIME_DIR/mypai-helper/helper.sock",
                    "ro": False,
                }
            ],
        },
        "profiles": {
            "antigravity-gui": {
                "capabilities": {"wayland": True, "x11": True, "dbus": True},
                "mounts": {"extra": ["~/projects:projects"]},
            }
        },
        "wrapper": [
            "omp",
            {
                "antigravity": {
                    "profile": "antigravity-gui",
                    "default_args": ["--no-sandbox", "--disable-chromium-sandbox"],
                }
            },
        ],
    }
    cfg = sctl.parse_yaml_config(raw, "mypai")
    # dbus=False forces systemd=False in general
    assert cfg.capabilities["systemd"] is False
    assert cfg.capabilities["pid_share"] is True

    # Profile overlay extends mounts and overrides capabilities
    prof_bin = sctl.build_effective_profile(
        cfg,
        profile_name="antigravity-gui",
        cli_mounts=["/tmp/ad_hoc:ad_hoc:ro"],
        cli_secrets={"HF_TOKEN": "kpxc://browser/huggingface.co:HF_TOKEN_READWRITE"},
    )
    assert prof_bin.capabilities["wayland"] is True
    assert prof_bin.capabilities["dbus"] is True
    assert len(prof_bin.mounts.extra) == 3
    assert prof_bin.secrets["HF_TOKEN"] == "kpxc://browser/huggingface.co:HF_TOKEN_READWRITE"
    assert len(prof_bin.expose_sockets) == 1

    # Service profile deletes DROP_ME and HF_TOKEN
    prof_svc = sctl.build_effective_profile(cfg, for_service=True)
    assert "DROP_ME" not in prof_svc.env
    assert prof_svc.env["KEEP"] == "yes"
    assert prof_svc.env["SVC_ONLY"] == "1"
    assert "HF_TOKEN" not in prof_svc.secrets
    assert prof_svc.secrets["GH_TOKEN"] == "kpxc://browser/important/github.com:GH_PUBLIC_READONLY"


def test_bwrap_and_systemd_builders(isolated_home: Path) -> None:
    """Verify bwrap and systemd property generation with pid_share, ro mounts, and in-memory secrets."""
    cfg = sctl.parse_yaml_config(
        {
            "name": "mypai",
            "general": {
                "capabilities": {
                    "pid_share": True,
                    "ipc_share": False,
                    "hardware": False,
                    "xdg_runtime": True,
                },
                "mounts": {"extra": ["/tmp/ro_src:ro_dst:ro"]},
                "env": {"FOO": "bar"},
            },
        },
        "mypai",
    )
    prof = sctl.build_effective_profile(cfg)
    secrets = {"GH_TOKEN": "s3cr3t_val"}

    bwrap_args = sctl.build_bwrap_args(prof, str(isolated_home), cfg.private_basepath, secrets)
    assert "--unshare-all" not in bwrap_args
    assert "--unshare-ipc" in bwrap_args
    assert "--unshare-pid" not in bwrap_args
    assert "--ro-bind" in bwrap_args
    idx_ro = bwrap_args.index("/tmp/ro_src")
    assert bwrap_args[idx_ro - 1] == "--ro-bind"
    assert "--setenv" in bwrap_args
    # Bug #1 fix: secrets must NEVER appear on bwrap/systemd-run command lines
    assert "s3cr3t_val" not in bwrap_args
    caps_idx = bwrap_args.index("SANDBOX_CAPS")
    assert bwrap_args[caps_idx + 1].startswith("exec,network,xdg_runtime,")

    sd_props = sctl.build_systemd_properties(
        prof, str(isolated_home), cfg.private_basepath, secrets
    )
    assert "PrivateDevices=yes" in sd_props
    assert "PrivateIPC=yes" in sd_props
    assert f"BindReadOnlyPaths=/tmp/ro_src:{isolated_home}/ro_dst" in sd_props
    assert all("s3cr3t_val" not in p for p in sd_props)
    assert any(p.startswith("Environment=SANDBOX_CAPS=exec,network,xdg_runtime,") for p in sd_props)

    hot_prof = sctl.build_effective_profile(
        cfg, sudo_enabled=True, all_access=True, session_mode="hotshell"
    )
    assert sctl.format_sandbox_caps(hot_prof).startswith("hotshell,sudo,all_access,")


def test_units_and_desktops_generation(isolated_home: Path) -> None:
    """Verify systemd service, isolated_helper auto-start wiring, and multi-GUI .desktop files."""
    raw = {
        "name": "mypai",
        "general": {
            "secrets": {"GH_TOKEN": "kpxc://browser/important/github.com:GH_PUBLIC_READONLY"}
        },
        "service": {
            "enabled": True,
            "cmd": "/usr/bin/bun",
            "args": ["run", "pulse.ts"],
            "sidecars": [
                {
                    "name": "side",
                    "cmd": "/usr/bin/sleep",
                    "args": ["5"],
                    "env": {"GH_TOKEN": None, "X": "1"},
                }
            ],
        },
        "isolated_helper": {"enabled": True, "cmd": "/usr/bin/python3", "args": ["helper.py"]},
        "desktop": [
            {
                "id": "mypai-antigravity",
                "name": "Antigravity (mypai)",
                "exec": "~/.local/bin/antigravity %F",
            },
            {
                "id": "mypai-antigravity-hotshell",
                "name": "Antigravity HotShell (mypai)",
                "exec": "~/.local/bin/sandbox-ctl hotshell --gui mypai",
                "terminal": True,
            },
        ],
    }
    cfg = sctl.parse_yaml_config(raw, "mypai")
    sctl.write_units_and_desktops(cfg)

    svc_text = (isolated_home / ".config" / "systemd" / "user" / "mypai.service").read_text(
        encoding="utf-8"
    )
    sec_text = (isolated_home / ".config" / "systemd" / "user" / "mypai-secrets.service").read_text(
        encoding="utf-8"
    )
    hlp_text = (isolated_home / ".config" / "systemd" / "user" / "mypai-helper.service").read_text(
        encoding="utf-8"
    )
    assert "Wants=mypai-helper.service" in svc_text
    assert "After=mypai-helper.service" in svc_text
    assert "Requires=mypai-secrets.service" in svc_text
    assert "After=mypai-secrets.service" in svc_text
    assert "EnvironmentFile=%t/sandbox-ctl/mypai.env" in svc_text
    assert "Type=oneshot" in sec_text
    assert "secret-export mypai" in sec_text
    assert "s3cr3t" not in svc_text
    assert "-u GH_TOKEN" in svc_text
    assert "PartOf=mypai.service" in hlp_text
    assert "Before=mypai.service" in hlp_text

    desk1 = (
        isolated_home / ".local" / "share" / "applications" / "mypai-antigravity.desktop"
    ).read_text(encoding="utf-8")
    desk2 = (
        isolated_home / ".local" / "share" / "applications" / "mypai-antigravity-hotshell.desktop"
    ).read_text(encoding="utf-8")
    assert "Antigravity (mypai)" in desk1
    assert "Terminal=true" in desk2
    assert "hotshell --gui mypai" in desk2


def test_secret_resolver_uri_and_kpxc(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """Verify SecretResolver URIs, strict sandbox-ctl-only caller whitelist, and secret install/uninstall/status."""
    monkeypatch.setenv("UNIT_TEST_SECRET", "alpha123")
    sock = isolated_home / "kpxc.sock"
    sock.touch()
    cfg_file = isolated_home / ".config" / "sandbox-ctl" / "git-credential-keepassxc"

    resolver = sctl.SecretResolver(kpxc_socket=str(sock), kpxc_config=str(cfg_file))
    assert resolver.resolve("env://UNIT_TEST_SECRET") == "alpha123"
    assert resolver.resolve("cmd://echo hello-secret") == "hello-secret"
    assert resolver.normalize_uri("github.com/KPH: ReadOnly") == "kpxc://github.com:ReadOnly"

    seen_inputs: list[str] = []

    def fake_run(cmd: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
        if "input" in kwargs and isinstance(kwargs["input"], str):
            seen_inputs.append(kwargs["input"])
        if "configure" in cmd:
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")
        if "--totp" in cmd:
            return subprocess.CompletedProcess(cmd, 0, stdout="password=654321\n", stderr="")
        inp = str(kwargs.get("input") or "")
        if "username=huggingface-readonly" in inp:
            payload = {"username": "huggingface-readonly", "password": "hf_distinct_value"}
        elif "username=github-readonly" in inp:
            payload = {"username": "github-readonly", "password": "github_pat_distinct_value"}
        else:
            payload = {
                "username": "u",
                "password": "pw",
                "string_fields": {"KPH: HF_TOKEN_READONLY": "hf_xyz"},
            }
        return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(payload), stderr="")

    monkeypatch.setenv("KEEPASSXC_BROWSER_SOCKET_PATH", str(sock))
    monkeypatch.setattr(sctl, "_is_socket", lambda p: p == str(sock))
    monkeypatch.setattr(subprocess, "run", fake_run)
    assert resolver.resolve("kpxc://browser/huggingface.co:HF_TOKEN_READONLY") == "hf_xyz"
    assert resolver.resolve("kpxc://browser/huggingface.co:totp") == "654321"
    assert (
        resolver.resolve("kpxc://mypai/github-readonly@harness.local")
        == "github_pat_distinct_value"
    )
    assert (
        resolver.resolve("kpxc://mypai/huggingface-readonly@harness.local") == "hf_distinct_value"
    )
    assert any(
        "host=harness.local\n" in i and "username=huggingface-readonly\n" in i for i in seen_inputs
    )

    saved = json.loads(cfg_file.read_text(encoding="utf-8"))
    caller_paths = {c.get("path") for c in saved["callers"]}
    assert str(Path(sys.executable).resolve()) in caller_paths
    assert "/usr/bin/bash" not in caller_paths
    assert "/usr/bin/git" not in caller_paths

    assert sctl.cmd_secret(["install", "--group", "Automation"]) == 0
    assert sctl.cmd_secret(["status"]) == 0
    assert "Config: INSTALLED" in capsys.readouterr().out
    assert sctl.cmd_secret(["uninstall"]) == 0
    assert not cfg_file.exists()


def test_secret_resolver_locked_keystore_prompts_and_aborts(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """Verify locked KeePassXC triggers --unlock retry when interactive and raises KeystoreLockedError if still locked."""
    sock = isolated_home / "kpxc.sock"
    sock.touch()
    cfg_file = isolated_home / ".config" / "sandbox-ctl" / "git-credential-keepassxc"
    resolver = sctl.SecretResolver(kpxc_socket=str(sock), kpxc_config=str(cfg_file))

    calls: list[list[str]] = []

    def locked_run(cmd: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
        calls.append(cmd)
        return subprocess.CompletedProcess(cmd, 1, stdout="", stderr="Database not opened")

    monkeypatch.setattr(sctl, "_is_socket", lambda p: p == str(sock))
    monkeypatch.setattr(subprocess, "run", locked_run)
    monkeypatch.setenv("DISPLAY", ":0")
    monkeypatch.delenv("SANDBOX_SECRET_NO_UNLOCK", raising=False)

    with pytest.raises(sctl.KeystoreLockedError, match="locked"):
        resolver.resolve("kpxc://browser/huggingface.co:HF_TOKEN_READONLY")

    assert any("--unlock" in c for c in calls)
    assert "Warning: KeePassXC database is locked" in capsys.readouterr().err


def test_sudo_fail_closed_and_safe_polkit_rule(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """Verify cmd_sudo fails closed, Polkit rule has no cache bypass, and status falls back to sudo test -f."""
    assert sctl.cmd_sudo("sudo", ["id"]) == 1
    rule = sctl.render_polkit_sudo_rule()
    assert "sandbox_sudo_cache" not in rule
    assert "polkit.Result.AUTH_ADMIN" in rule

    monkeypatch.setattr(sctl.Path, "is_file", lambda self: False)
    monkeypatch.setattr(sctl.os, "geteuid", lambda: 1000)
    monkeypatch.setattr(
        sctl.shutil, "which", lambda name: "/usr/bin/sudo" if name == "sudo" else None
    )
    monkeypatch.setattr(
        sctl.subprocess,
        "run",
        lambda cmd, **kwargs: subprocess.CompletedProcess(cmd, 0),
    )
    assert sctl.cmd_system(["sandbox-sudo.rules", "status"]) == 0
    assert "Status: INSTALLED" in capsys.readouterr().out


def test_install_uninstall_and_wrapper_dispatch(
    isolated_home: Path, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Verify install creates profile-aware wrappers, run/hotrun match wrappers, and run rejects --sudo."""
    src_dir = tmp_path / "repo"
    src_dir.mkdir()
    yml = src_dir / "mypai.yml"
    yml.write_text(
        sctl._yaml_dump(
            {
                "schema_version": 1,
                "name": "mypai",
                "engine": "bwrap",
                "profiles": {"gui": {"capabilities": {"wayland": True, "x11": True}}},
                "wrapper": [
                    "omp",
                    {"antigravity": {"profile": "gui", "default_args": ["--no-sandbox"]}},
                ],
                "desktop": [{"id": "mypai-test", "name": "Test", "exec": "~/.local/bin/omp"}],
            }
        ),
        encoding="utf-8",
    )
    monkeypatch.setattr(sctl, "is_systemd_running", lambda: False)
    assert sctl.cmd_install(["mypai", "--no-git-config", "--new-config-from", str(src_dir)]) == 0

    bin_dir = isolated_home / ".local" / "bin"
    assert (bin_dir / "omp").is_file() and not (bin_dir / "omp").is_symlink()
    assert (bin_dir / "antigravity").is_file() and not (bin_dir / "antigravity").is_symlink()
    omp_wrapper = (bin_dir / "omp").read_text(encoding="utf-8")
    agy_wrapper = (bin_dir / "antigravity").read_text(encoding="utf-8")
    assert 'run mypai omp "$@"' in omp_wrapper
    assert 'run --profile gui mypai antigravity "$@"' in agy_wrapper
    assert (isolated_home / ".local" / "share" / "applications" / "mypai-test.desktop").is_file()

    # run/shell reject --sudo and --all-access
    assert sctl.main(["sandbox-ctl", "run", "--sudo", "mypai", "ls"]) == 1
    assert sctl.main(["sandbox-ctl", "shell", "--all-access", "mypai"]) == 1

    # hotrun matches wrapper entry and passes default_args + profile
    captured: dict[str, Any] = {}

    def fake_run_sandbox(cfg: Any, profile: Any, cmd: list[str], **kwargs: Any) -> int:
        captured["caps"] = sctl.format_sandbox_caps(profile)
        captured["cmd"] = cmd
        return 0

    monkeypatch.setattr(sctl, "run_sandbox", fake_run_sandbox)
    monkeypatch.setattr(sctl, "find_real_binary", lambda name: f"/opt/{name}")
    assert sctl.main(["sandbox-ctl", "hotrun", "--sudo", "mypai", "antigravity", "--help"]) == 0
    assert captured["cmd"] == ["/opt/antigravity", "--no-sandbox", "--help"]
    assert captured["caps"].startswith("hotrun,sudo,")
    assert "wayland" in captured["caps"]

    assert sctl.cmd_uninstall("mypai") == 0
    assert not (bin_dir / "omp").exists()
    assert not (bin_dir / "antigravity").exists()
    assert not (isolated_home / ".local" / "share" / "applications" / "mypai-test.desktop").exists()


def test_secret_parse_kpxc_spec_and_store_kpxc(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    assert sctl.SecretResolver.parse_kpxc_spec("kpxc://mypai/mypai@dagu.localhost") == (
        "mypai",
        "mypai",
        "dagu.localhost",
        "password",
    )
    assert sctl.SecretResolver.parse_kpxc_spec("mypai/alice@example.com") == (
        "mypai",
        "alice",
        "example.com",
        "password",
    )
    assert sctl.SecretResolver.parse_kpxc_spec("kpxc://browser/important/github.com:GH") == (
        "important",
        "",
        "github.com",
        "GH",
    )
    assert sctl.SecretResolver.parse_kpxc_spec("https://dagu.localhost") == (
        "",
        "",
        "dagu.localhost",
        "password",
    )

    calls: list[tuple[list[str], list[str], str, str]] = []
    cfg_file = tmp_path / "git-credential-keepassxc"

    def fake_run_kpxc(
        self: Any,
        base_args: list[str],
        sub_args: list[str],
        cred_input: str,
        target: str,
    ) -> Any:
        calls.append((base_args, sub_args, cred_input, target))

        class _Res:
            returncode = 0
            stdout = ""
            stderr = ""

        return _Res()

    resolver = sctl.SecretResolver(kpxc_socket="/tmp/fake.sock", kpxc_config=str(cfg_file))
    monkeypatch.setattr(sctl.SecretResolver, "find_socket", lambda self: "/tmp/fake.sock")
    monkeypatch.setattr(sctl.SecretResolver, "ensure_caller_whitelisted", lambda self, p: None)
    monkeypatch.setattr(sctl.SecretResolver, "_run_kpxc", fake_run_kpxc)

    group, user, host = resolver.store_kpxc("kpxc://mypai/mypai@dagu.localhost", "s3cr3t")
    assert (group, user, host) == ("mypai", "mypai", "dagu.localhost")
    assert len(calls) == 1
    _, sub_args, cred_input, target = calls[0]
    assert sub_args == ["store", "--group", "mypai", "--create-in", "mypai"]
    assert "host=dagu.localhost\n" in cred_input
    assert "username=mypai\n" in cred_input
    assert "password=s3cr3t\n" in cred_input
    assert target == "dagu.localhost"

    # Reject custom :field on store
    with pytest.raises(RuntimeError, match="custom field"):
        resolver.store_kpxc("kpxc://mypai/mypai@dagu.localhost:API_KEY", "s3cr3t")


def test_host_seeds_preserve_overwrite_and_flags(tmp_path: Path) -> None:
    """Verify host_seeds parsing, preserve vs overwrite semantics, and --no-seeds / --refresh-seeds."""
    host_dir = tmp_path / "host"
    sb_dir = tmp_path / "sandbox"
    (host_dir / ".config").mkdir(parents=True)
    sb_dir.mkdir(parents=True)

    (host_dir / ".gitconfig").write_text("[user]\nname = Host\n", encoding="utf-8")
    (host_dir / ".config" / "mimeapps.list").write_text(
        "[Default Applications]\nx-scheme-handler/https=librewolf.desktop\n", encoding="utf-8"
    )

    cfg = sctl.parse_yaml_config(
        {
            "schema_version": 1,
            "name": "demo",
            "host_seeds": [
                ".gitconfig",
                {"path": ".config/mimeapps.list", "overwrite": True},
            ],
        },
        "demo",
    )
    assert [(s.path, s.overwrite) for s in cfg.host_seeds] == [
        (".gitconfig", False),
        (".config/mimeapps.list", True),
    ]

    # Pre-existing sandbox files: .gitconfig should be preserved, mimeapps.list overwritten
    (sb_dir / ".gitconfig").write_text("[user]\nname = Sandbox\n", encoding="utf-8")
    (sb_dir / ".config").mkdir(parents=True)
    (sb_dir / ".config" / "mimeapps.list").write_text("stale\n", encoding="utf-8")

    # --no-seeds skips everything
    assert sctl.apply_host_seeds(cfg, sb_dir, no_seeds=True, host_home_dir=host_dir) == []
    assert "stale" in (sb_dir / ".config" / "mimeapps.list").read_text(encoding="utf-8")

    # Normal apply: preserves .gitconfig, overwrites mimeapps.list
    copied = sctl.apply_host_seeds(cfg, sb_dir, host_home_dir=host_dir)
    assert copied == [".config/mimeapps.list"]
    assert "Sandbox" in (sb_dir / ".gitconfig").read_text(encoding="utf-8")
    assert "librewolf.desktop" in (sb_dir / ".config" / "mimeapps.list").read_text(encoding="utf-8")

    # --refresh-seeds overwrites even overwrite=False entries
    refreshed = sctl.apply_host_seeds(cfg, sb_dir, refresh_seeds=True, host_home_dir=host_dir)
    assert refreshed == [".gitconfig", ".config/mimeapps.list"]
    assert "Host" in (sb_dir / ".gitconfig").read_text(encoding="utf-8")

    # Reject path traversal
    with pytest.raises(ValueError, match="relative"):
        sctl.parse_yaml_config({"name": "bad", "host_seeds": ["../etc/passwd"]}, "bad")


def test_run_sandbox_secrets_never_on_cmdline_and_pipe_flag(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Bug #1 & --pipe: secrets passed via env + value-less --setenv=K (systemd) or inherited env (bwrap)."""
    monkeypatch.setenv("MY_TEST_SECRET", "top_secret_999")
    cfg = sctl.parse_yaml_config(
        {
            "name": "secapp",
            "engine": "systemd",
            "general": {"secrets": {"API_KEY": "env://MY_TEST_SECRET"}},
        },
        "secapp",
    )
    prof = sctl.build_effective_profile(cfg)

    seen: list[tuple[list[str], dict[str, str]]] = []

    def fake_run(cmd: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
        seen.append((list(cmd), dict(kwargs.get("env") or {})))
        return subprocess.CompletedProcess(cmd, 0)

    monkeypatch.setattr(sctl, "is_systemd_running", lambda: True)
    monkeypatch.setattr(sctl.subprocess, "run", fake_run)

    # Systemd engine with pipe_mode=True
    assert sctl.run_sandbox(cfg, prof, ["/usr/bin/true"], pipe_mode=True) == 0
    sd_cmd, sd_env = seen[-1]
    assert "--pipe" in sd_cmd
    assert "--pty" not in sd_cmd
    assert "--setenv=API_KEY" in sd_cmd
    assert all("top_secret_999" not in tok for tok in sd_cmd)
    assert sd_env["API_KEY"] == "top_secret_999"

    # bwrap engine
    prof.engine = "bwrap"
    monkeypatch.setattr(
        sctl.shutil, "which", lambda name: "/usr/bin/bwrap" if name == "bwrap" else None
    )
    assert sctl.run_sandbox(cfg, prof, ["/usr/bin/true"]) == 0
    bw_cmd, bw_env = seen[-1]
    assert all("top_secret_999" not in tok for tok in bw_cmd)
    assert bw_env["API_KEY"] == "top_secret_999"


def test_bwrap_expose_sockets_creates_parent_dir_and_optional_mounts(
    isolated_home: Path,
) -> None:
    """Bug #2 + optional/network mounts: bwrap emits --dir before socket bind and honors network: false."""
    cfg = sctl.parse_yaml_config(
        {
            "schema_version": 2,
            "name": "sockapp",
            "general": {
                "capabilities": {"network": False, "xdg_runtime": True},
                "mounts": {
                    "extra": [
                        {
                            "src": "/tmp/never_created_dir",
                            "dst": "opt_dst",
                            "ro": True,
                            "create": False,
                            "optional": True,
                        }
                    ]
                },
                "helpers": ["h1"],
            },
            "helpers": {
                "h1": {
                    "cmd": "/usr/bin/true",
                    "expose_sockets": [
                        {
                            "src": "$XDG_RUNTIME_DIR/mypai/bridge.sock",
                            "dst": "$XDG_RUNTIME_DIR/mypai/bridge.sock",
                            "ro": False,
                        }
                    ],
                }
            },
        },
        "sockapp",
    )
    prof = sctl.build_effective_profile(cfg)
    bw = sctl.build_bwrap_args(prof, str(isolated_home), cfg.private_basepath)
    assert "--share-net" not in bw
    sock_dst = f"{isolated_home.parent / 'run'}/mypai/bridge.sock"
    sock_dir = f"{isolated_home.parent / 'run'}/mypai"
    dir_idx = bw.index("--dir")
    assert bw[dir_idx + 1] == sock_dir
    bind_idx = bw.index(sock_dst)
    assert dir_idx < bind_idx
    assert bw[bind_idx - 1] == "--bind-try"
    assert bw[bind_idx + 1] == sock_dst
    assert "--ro-bind-try" in bw
    assert not Path("/tmp/never_created_dir").exists()

    sd = sctl.build_systemd_properties(prof, str(isolated_home), cfg.private_basepath)
    assert "PrivateNetwork=yes" in sd
    assert f"BindReadOnlyPaths=-/tmp/never_created_dir:{isolated_home}/opt_dst" in sd


def test_v1_sidecar_secrets_resolved_and_exported(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Bug #3: SidecarConfig.secrets generates secrets unit and per-sidecar 0600 env file."""
    monkeypatch.setenv("SC_TEST_SECRET", "sidecar_tok_42")
    raw = {
        "schema_version": 1,
        "name": "legacyapp",
        "service": {
            "enabled": True,
            "cmd": "/usr/bin/sleep",
            "args": ["60"],
            "sidecars": [
                {
                    "name": "worker",
                    "cmd": "/usr/bin/true",
                    "secrets": {"WORKER_TOKEN": "env://SC_TEST_SECRET"},
                }
            ],
        },
    }
    yml = isolated_home / ".config" / "systemd" / "user" / "legacyapp.yml"
    yml.parent.mkdir(parents=True, exist_ok=True)
    yml.write_text(sctl._yaml_dump(raw), encoding="utf-8")

    cfg = sctl.load_config("legacyapp")
    sctl.write_units_and_desktops(cfg)
    svc_text = (yml.parent / "legacyapp.service").read_text(encoding="utf-8")
    assert "Requires=legacyapp-secrets.service" in svc_text
    assert "legacyapp-sidecar-worker.env" in svc_text
    assert (yml.parent / "legacyapp-secrets.service").is_file()

    assert sctl.cmd_secret_export("legacyapp") == 0
    sc_env = isolated_home.parent / "run" / "sandbox-ctl" / "legacyapp-sidecar-worker.env"
    assert sc_env.is_file()
    assert 'WORKER_TOKEN="sidecar_tok_42"' in sc_env.read_text(encoding="utf-8")


def test_secret_resolver_boot_wait_unlock_non_tty(
    isolated_home: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    """Bug #4: wait_unlock_s polls socket appearance and retries locked DB even without DISPLAY/TTY."""
    sock = isolated_home / "delayed-kpxc.sock"
    cfg_file = isolated_home / ".config" / "sandbox-ctl" / "git-credential-keepassxc"
    monkeypatch.delenv("DISPLAY", raising=False)
    monkeypatch.delenv("WAYLAND_DISPLAY", raising=False)
    monkeypatch.delenv("SANDBOX_SECRET_NO_UNLOCK", raising=False)

    sock_checks = {"n": 0}

    def fake_is_socket(path: str) -> bool:
        if path != str(sock):
            return False
        sock_checks["n"] += 1
        return sock_checks["n"] >= 2

    run_calls = {"n": 0}

    def fake_run(cmd: list[str], **kwargs: Any) -> subprocess.CompletedProcess[str]:
        run_calls["n"] += 1
        if run_calls["n"] <= 2:
            return subprocess.CompletedProcess(
                cmd,
                1,
                stdout="",
                stderr="ERRO Request get-database-groups failed, Datenbank nicht geöffnet (code: DatabaseNotOpened)",
            )
        return subprocess.CompletedProcess(
            cmd, 0, stdout=json.dumps({"password": "unlocked_ok"}), stderr=""
        )

    monkeypatch.setattr(sctl, "_is_socket", fake_is_socket)
    monkeypatch.setattr(sctl.subprocess, "run", fake_run)
    monkeypatch.setattr(sctl.time, "sleep", lambda _s: None)

    resolver = sctl.SecretResolver(
        kpxc_socket=str(sock),
        kpxc_config=str(cfg_file),
        wait_unlock_s=5.0,
        poll_interval_s=0.05,
    )
    res = resolver.resolve_map({"TOKEN": "kpxc://mypai/mypai@demo.localhost"})
    assert res == {"TOKEN": "unlocked_ok"}
    assert sock_checks["n"] >= 2
    assert run_calls["n"] == 3


def test_v2_strict_validation_and_scoped_helpers(isolated_home: Path) -> None:
    """Verify v2 rejects singular service/isolated_helper/sidecars/unknown helpers and scopes helper sockets."""
    with pytest.raises(ValueError, match="singular 'service:'"):
        sctl.parse_yaml_config(
            {"schema_version": 2, "name": "x", "service": {"enabled": True}}, "x"
        )
    with pytest.raises(ValueError, match="singular 'isolated_helper:'"):
        sctl.parse_yaml_config(
            {"schema_version": 2, "name": "x", "isolated_helper": {"enabled": True}}, "x"
        )
    with pytest.raises(ValueError, match="sidecars"):
        sctl.parse_yaml_config(
            {
                "schema_version": 2,
                "name": "x",
                "services": {"s1": {"cmd": "/bin/true", "sidecars": [{"name": "sc"}]}},
            },
            "x",
        )
    with pytest.raises(ValueError, match="unknown helper"):
        sctl.parse_yaml_config(
            {
                "schema_version": 2,
                "name": "x",
                "services": {"s1": {"cmd": "/bin/true", "helpers": ["missing"]}},
            },
            "x",
        )

    raw_v2 = {
        "schema_version": 2,
        "name": "mypai",
        "persistent_home": "~/.local/sandbox/custom-mypai",
        "slices": {
            "mypai": {"description": "MyPAI Root"},
            "mypai-io": {"description": "MyPAI I/O", "cpu_weight": 200},
            "mypai-workflows": {"cpu_weight": 50, "memory_high": "4G", "memory_max": "8G"},
        },
        "targets": {
            "mypai": {
                "description": "MyPAI Stack",
                "wants": ["mypai-io.target", "mypai-workflows.target"],
                "startup_delay": "60s",
            },
            "mypai-io": {"part_of": ["mypai.target"]},
            "mypai-workflows": {"part_of": ["mypai.target"]},
        },
        "general": {
            "capabilities": {"dbus": False, "xdg_runtime": True},
            "env": {"BASE": "1"},
            "secrets": {"GW_TOK": "env://GW_TOK_VAL"},
        },
        "helpers": {
            "mypai-desktop-bridge": {
                "cmd": "/usr/bin/python3",
                "args": ["bridge.py"],
                "slice": "mypai-io",
                "expose_sockets": [
                    {
                        "src": "$XDG_RUNTIME_DIR/mypai/desktop-bridge.sock",
                        "dst": "$XDG_RUNTIME_DIR/mypai/desktop-bridge.sock",
                    }
                ],
                "unit": {"part_of": ["mypai-io.target"], "wanted_by": ["mypai-io.target"]},
                "systemd": {"runtime_directory": "mypai", "runtime_directory_preserve": True},
            },
            "mypai-dbus-secrets-proxy": {
                "cmd": "/usr/bin/xdg-dbus-proxy",
                "args": ["--filter"],
                "slice": "mypai-io",
                "expose_sockets": [
                    {
                        "src": "$XDG_RUNTIME_DIR/mypai/dbus-secrets.sock",
                        "dst": "$XDG_RUNTIME_DIR/mypai/dbus-secrets.sock",
                    }
                ],
                "unit": {"part_of": ["mypai-io.target"], "wanted_by": ["mypai-io.target"]},
                "systemd": {"runtime_directory": "mypai", "runtime_directory_preserve": True},
            },
        },
        "services": {
            "mypai-gateway": {
                "cmd": "$HOME/.local/bin/mypai-principal-gateway",
                "slice": "mypai-io.slice",
                "helpers": ["mypai-desktop-bridge"],
                "unit": {
                    "after": ["mypai-signal-cli.service"],
                    "wants": ["mypai-signal-cli.service"],
                    "part_of": ["mypai-io.target"],
                    "wanted_by": ["mypai-io.target"],
                },
                "systemd": {
                    "restart": "always",
                    "restart_sec": 5,
                    "protect_proc": "invisible",
                    "restrict_namespaces": True,
                    "restrict_suidsgid": True,
                    "exec_start_pre": ["-/usr/bin/true"],
                    "exec_stop_post": ["-/usr/bin/true"],
                },
            },
            "mypai-dagu": {
                "cmd": "/usr/bin/dagu",
                "args": ["start-all"],
                "slice": "mypai-workflows.slice",
                "helpers": ["mypai-dbus-secrets-proxy"],
                "secrets": {"GW_TOK": None},
                "unit": {
                    "part_of": ["mypai-workflows.target"],
                    "wanted_by": ["mypai-workflows.target"],
                },
                "systemd": {
                    "success_exit_status": [3, 4],
                    "restart_force_exit_status": "3 4",
                },
            },
        },
        "profiles": {
            "headless-agy": {
                "helpers": ["mypai-dbus-secrets-proxy"],
                "env": {
                    "DBUS_SESSION_BUS_ADDRESS": "unix:path=$XDG_RUNTIME_DIR/mypai/dbus-secrets.sock"
                },
            }
        },
    }
    cfg = sctl.parse_yaml_config(raw_v2, "mypai")

    # Scoped helper socket isolation
    prof_default = sctl.build_effective_profile(cfg)
    assert prof_default.persistent_home == str(isolated_home / ".local/sandbox/custom-mypai")
    assert prof_default.expose_sockets == []

    prof_gw = sctl.build_effective_profile(cfg, service_name="mypai-gateway")
    assert [Path(s.dst).name for s in prof_gw.expose_sockets] == ["desktop-bridge.sock"]

    prof_dagu = sctl.build_effective_profile(cfg, service_name="mypai-dagu")
    assert [Path(s.dst).name for s in prof_dagu.expose_sockets] == ["dbus-secrets.sock"]
    assert prof_dagu.secrets == {}

    prof_agy = sctl.build_effective_profile(cfg, profile_name="headless-agy")
    assert [Path(s.dst).name for s in prof_agy.expose_sockets] == ["dbus-secrets.sock"]

    # Render & write all units + verify manifest cleanup
    written = sctl.write_units_and_desktops(cfg)
    u_dir = isolated_home / ".config" / "systemd" / "user"
    expected_units = {
        "mypai.slice",
        "mypai-io.slice",
        "mypai-workflows.slice",
        "mypai.target",
        "mypai.timer",
        "mypai-io.target",
        "mypai-workflows.target",
        "mypai-desktop-bridge.service",
        "mypai-dbus-secrets-proxy.service",
        "mypai-gateway.service",
        "mypai-gateway-secrets.service",
        "mypai-dagu.service",
    }
    assert expected_units.issubset(set(written))
    assert "mypai-dagu-secrets.service" not in written

    io_slice = (u_dir / "mypai-io.slice").read_text(encoding="utf-8")
    assert "CPUWeight=200" in io_slice
    wf_slice = (u_dir / "mypai-workflows.slice").read_text(encoding="utf-8")
    assert "MemoryHigh=4G" in wf_slice and "MemoryMax=8G" in wf_slice

    timer_text = (u_dir / "mypai.timer").read_text(encoding="utf-8")
    assert "OnActiveSec=60s" in timer_text and "Unit=mypai.target" in timer_text

    gw_unit = (u_dir / "mypai-gateway.service").read_text(encoding="utf-8")
    assert "Slice=mypai-io.slice" in gw_unit
    assert "Wants=mypai-desktop-bridge.service" in gw_unit
    assert "PartOf=mypai-io.target" in gw_unit
    assert "WantedBy=mypai-io.target" in gw_unit
    assert "ProtectProc=invisible" in gw_unit
    assert "RestrictNamespaces=yes" in gw_unit
    assert "RestrictSUIDSGID=yes" in gw_unit
    assert "Requires=mypai-gateway-secrets.service" in gw_unit
    assert "EnvironmentFile=%t/sandbox-ctl/mypai-gateway.env" in gw_unit
    assert "dbus-secrets.sock" not in gw_unit

    gw_sec = (u_dir / "mypai-gateway-secrets.service").read_text(encoding="utf-8")
    assert "--service mypai-gateway" in gw_sec
    assert "--wait-unlock 120" in gw_sec

    dagu_unit = (u_dir / "mypai-dagu.service").read_text(encoding="utf-8")
    assert "SuccessExitStatus=3 4" in dagu_unit
    assert "RestartForceExitStatus=3 4" in dagu_unit
    assert "desktop-bridge.sock" not in dagu_unit
    assert "dbus-secrets.sock" in dagu_unit

    hlp_unit = (u_dir / "mypai-desktop-bridge.service").read_text(encoding="utf-8")
    assert "RuntimeDirectory=mypai" in hlp_unit
    assert "RuntimeDirectoryPreserve=yes" in hlp_unit

    # Removing a service cleans up stale generated unit files via manifest
    del cfg.services["mypai-dagu"]
    sctl.write_units_and_desktops(cfg)
    assert not (u_dir / "mypai-dagu.service").exists()
    assert (u_dir / "mypai-gateway.service").exists()

    # Uninstall cleans up everything
    yml_file = u_dir / "mypai.yml"
    yml_file.write_text(sctl._yaml_dump(raw_v2), encoding="utf-8")
    sctl.write_units_and_desktops(sctl.load_config("mypai"))
    assert sctl.cmd_uninstall("mypai") == 0
    for uname in expected_units:
        assert not (u_dir / uname).exists()


def test_explicit_target_unit_and_secret_export_reuse(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    sctl = load_sandbox_ctl()
    home = tmp_path / "home"
    xdg_run = tmp_path / "run"
    u_dir = home / ".config" / "systemd" / "user"
    u_dir.mkdir(parents=True)
    xdg_run.mkdir(parents=True)
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(home / ".config"))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(xdg_run))

    # 1. `sandbox-ctl restart mypai.target` must pass `mypai.target` (never `mypai.target.service`)
    calls: list[list[str]] = []

    class _FakeRes:
        returncode = 0

    def _fake_run(cmd: list[str], **_kwargs: Any) -> _FakeRes:
        calls.append(cmd)
        return _FakeRes()

    monkeypatch.setattr(sctl.subprocess, "run", _fake_run)
    assert sctl.main(["sandbox-ctl", "restart", "mypai.target"]) == 0
    assert calls[-1] == ["systemctl", "--user", "restart", "mypai.target"]

    # 2. `cmd_secret_export` reuses valid 0600 RAM env file, refreshes on --refresh, and dedups --all
    raw_v2 = {
        "schema_version": 2,
        "general": {"secrets": {"TOK": "kpxc://mypai/tok.localhost"}},
        "helpers": {
            "h1": {
                "enabled": True,
                "cmd": "/usr/bin/true",
                "secrets": {"TOK": "kpxc://mypai/tok.localhost"},
            }
        },
        "services": {
            "s1": {
                "enabled": True,
                "cmd": "/usr/bin/true",
                "secrets": {"EXTRA": "kpxc://mypai/extra.localhost"},
            }
        },
    }
    (u_dir / "demo.yml").write_text(sctl._yaml_dump(raw_v2), encoding="utf-8")

    lookups: list[str] = []

    def _fake_kpxc(self: Any, spec: str) -> str:
        lookups.append(spec)
        return f"val-{len(lookups)}"

    monkeypatch.setattr(sctl.SecretResolver, "_resolve_kpxc", _fake_kpxc)

    # First --all resolves each unique kpxc:// URI only once (deduped across h1 and s1)
    assert sctl.cmd_secret_export(["demo", "--all"]) == 0
    assert lookups == ["mypai/tok.localhost", "mypai/extra.localhost"]

    # Second run without --refresh reuses existing 0600 RAM files (0 KeePassXC calls!)
    lookups.clear()
    assert sctl.cmd_secret_export(["demo", "--service", "s1"]) == 0
    assert sctl.cmd_secret_export(["demo", "--helper", "h1"]) == 0
    assert lookups == []

    # --refresh forces re-resolution from KeePassXC
    assert sctl.cmd_secret_export(["demo", "--service", "s1", "--refresh"]) == 0
    assert len(lookups) == 2
