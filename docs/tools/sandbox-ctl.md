# Generalized Sandbox & systemd Transient Launcher

## For Agents: Session Self-Check (read this first)

One command tells you where you are:

```bash
echo "sandbox=${SANDBOX:-none} name=${SANDBOX_NAME:-} engine=${SANDBOX_ENGINE:-} caps=${SANDBOX_CAPS:-}"
```

- **Set** → you run inside sandbox `<name>`, engine `systemd` (transient unit) or `bwrap`. `$HOME` IS the persistent sandbox home (host path `~/.local/sandbox/<name>`): host `~/.config` and `~/.local` are invisible. Workspace: `~/agent-private/<name>`; shared mounts land at `$HOME/agent-shared`, `/data/download` (`mounts.extra`).
- **Unset** → plain host shell, no sandbox restrictions apply to you.

Identify the session mode & grants directly from **`$SANDBOX_CAPS`** (comma-separated tokens, e.g. `shell,xdg_runtime,audio,hardware,pid_share,user_podman` or `hotshell,sudo,ssh_auth,dbus,systemd,...`), or from the visual emoji suffix of `$SANDBOX_NAME`:

| Suffix | Started by | Grants beyond a default session |
| :--- | :--- | :--- |
| (none) | `run` / `shell` | hardened defaults |
| 🟣 | `hotrun` / `hotshell` | `systemctl --user`, DBus, SSH agent, rootless Podman, nested `bwrap`, KVM, KeePassXC socket |
| ⚡ | `hotrun --sudo` / `hotshell --sudo` | `sudo` / `pkexec` → host PID 1 via Polkit (desktop password dialog) |
| 🎨 | `--gui` | Wayland/X11, audio, DRI/GPU, IPC |
| 🚨 | `hotrun --all-access` / `hotshell --all-access` | host `$HOME` read/write at `~/real_home`, host `/run/user/<id>` (containment intentionally bypassed) |

Can / cannot in a sandboxed session:

- **Filesystem**: write only inside `$HOME` and mounted workspaces. Host files are writable *only* under 🚨 (`~/real_home`).
- **`sudo`/`pkexec`**: exit 1 (fail-closed) unless ⚡. In-container setuid is kernel-blocked; escalation runs a host transient unit, so it prompts on the desktop — never assume passwordless root, and never retry in a loop.
- **`systemctl --user` start/stop/restart**: not in default sessions (`DISABLE_SYSTEMD=true`, no user daemon socket); available under 🟣/🎨. Manage services from the host with `sandbox-ctl status|logs <app>`. Introspect state inside any sandbox via `journalctl --user`, `ps`, `/proc`, `pgrep`.
- **Git over SSH**: works by default (`SSH_AUTH_SOCK` forwarded).
- **GUI/audio/GPU**: off in default and plain hotshell; needs 🎨. Polkit password dialogs do *not* need it.
- **Nested containers**: `bwrap` works out of the box; `podman` talks to the host rootless socket under 🟣 (no device nodes, no capability relaxations).

Full behaviour, config keys and engine differences follow below.

---

`sandbox-ctl` is a flexible, generalized wrapper for running any command-line or graphical binary inside a hardened container or namespace sandbox on Linux. 

By default, it runs the application inside a native **systemd user transient service (`systemd-run`)** for cgroups confinement, resource limiting, and systemd security controls. If systemd is not reachable or if configured to do so, it falls back to a **Bubblewrap (`bwrap`)** sandbox.

In addition it can run the same transient service setup as named systemd service.

---

## Features

- **Persistent Relocated HOME and protected /run/user/**: Maps the persistent sandbox home directory (`$HOME/.local/sandbox/<app_name>`) as the user's real `$HOME` inside the sandbox across all execution modes (`exec`, `run`, `shell`, `service`, and install/uninstall hooks). The application cannot see or access real `~/.local` or `~/.config` because `$HOME` IS the persistent sandbox directory.
- **Dual Direct Calling Modes**: Supports being called directly as a manager/orchestrator or called transparently as a symlink named after the target application.
- **Configurable Environment File**: Automatically sources and exports variables from `~/.config/systemd/user/<app_name>.env` before execution.
- **Dual Execution Engines**: Supports systemd transient service execution (`systemd-run`), Bubblewrap confinement (`bwrap`), or automatic engine detection and fallback.
- **Sandboxed Hook Execution**: Executes `LAUNCHER_INSTALL_CMDS` and `LAUNCHER_UNINSTALL_CMDS` inside the sandbox environment so package managers (`bun`, `uv`, `npm`) install strictly inside the isolated sandbox home.
- **Named systemd Service**: The same sandboxed unit configuration can be installed as a persistent, named systemd user service (`<app_name>.service`) with restart supervision, sidecar processes, journal logging and login autostart. See [Named systemd Service](#named-systemd-service).
- **Graphic, Audio & IPC Controls**: Securely forwards X11, Wayland, Pipewire, PulseAudio, DBus, and systemd user daemon sockets into systemd and bubblewrap environments.
- **SSH Agent Forwarding**: Forwards the host's `SSH_AUTH_SOCK` socket for Git operations.
- **Generic GUI / Desktop Lifecycle**: Automatically creates standard desktop entries (`.desktop` files) and menus for graphical applications during installation.
- **Sandbox Environment Indicators**: Automatically injects `SANDBOX_NAME="<app_name>"`, `SANDBOX_ENGINE="<engine>"`, `SANDBOX="<app_name>"`, and `SANDBOX_CAPS="<mode>,<flags...>"` (comma-separated session mode, `sudo`/`all_access`, and enabled capabilities) into all container sessions, making it easy for agents, scripts, and shell prompts (`zsh`, `bash`) to detect the active sandbox and its exact capabilities without parsing emojis.
- **Nested Bubblewrap Support (Default)**: Runs nested `bwrap` containers inside the sandbox out of the box without any special flags or relaxed capabilities (`openat2(2)` unblocked via `RestrictSUIDSGID=no`).
- **User Podman Integration**: Secure rootless Podman execution via host socket forwarding (`$XDG_RUNTIME_DIR/podman/podman.sock`) and automatic `containers.conf` configuration, retaining full defense-in-depth isolation without exposing host kernel devices or relaxing capability bounding.

---

## Usage Styles

The launcher supports two distinct calling modes:

### Style A: Direct Orchestrator Mode (Central Launcher)

When executed directly as `sandbox-ctl` you must specify the subcommand and the target application. This is the mode used to install, uninstall, destroy, configure, or run shell/custom commands:

```bash
# Setup sandbox, service files, wrappers, and sandboxed install hooks for opencode
sandbox-ctl install opencode

# Run a binary inside the sandbox (matches wrapper entries & applies --profile if set)
sandbox-ctl run [--profile <name>] [--gui] [--mount ...] [--secret ...] opencode <binary> [args...]

# Run an elevated command inside the sandbox
sandbox-ctl hotrun [--profile <name>] [--gui] [--sudo] [--all-access] [--mount ...] [--secret ...] opencode <binary> [args...]

# Run an interactive login shell ($SHELL -l) in the opencode sandbox
sandbox-ctl shell [--profile <name>] [--gui] [--mount ...] [--secret ...] opencode

# Run an elevated hot shell with SSH agent forwarding, DBus/systemd, KeePassXC browser socket enabled,
# KVM access (if permitted), and SANDBOX_NAME="<app_name> 🟣"
# Pass --gui for Wayland/GPU (🎨), --sudo for Polkit desktop root escalation (⚡), or --all-access (🚨)
sandbox-ctl hotshell [--profile <name>] [--gui] [--sudo] [--all-access] [--mount ...] [--secret ...] opencode

# Open the environment configuration file for opencode
sandbox-ctl edit opencode

# Display service file and environment configuration
sandbox-ctl cat opencode

# Run sandbox self-test diagnostics and engine checks
sandbox-ctl selftest opencode

# Service Control Commands:
sandbox-ctl start opencode
sandbox-ctl stop opencode
sandbox-ctl restart opencode
sandbox-ctl status opencode
sandbox-ctl enable opencode
sandbox-ctl disable opencode
sandbox-ctl logs opencode
# Remove launcher files and run sandboxed uninstall hooks (preserves persistent data)
sandbox-ctl uninstall opencode

# Delete the persistent data/directories for opencode
sandbox-ctl destroy opencode

# Manage host system configurations (e.g. Polkit sliding-window rule for sudo):
sandbox-ctl system sandbox-sudo.rules install
sandbox-ctl system sandbox-sudo.rules status
sandbox-ctl system sandbox-sudo.rules cat
sandbox-ctl system sandbox-sudo.rules uninstall
```

### Style B: Symlink Mode (Transparent Wrapper)

When you call the launcher via a symlink (e.g. `~/.local/bin/opencode -> sandbox-ctl`), the script operates as a **transparent proxy**.

- **Current Workdir Resolution**: 
  - If CWD is under host `$HOME/.local/sandbox/<app_name>`, it maps to `$HOME` or `$HOME/<subpath>` inside the sandbox.
  - If CWD is under host `$HOME`, it maps to `$HOME/<subpath>` inside the sandbox.
  - If CWD is under an explicitly mounted workspace (`work_dir`) or extra mount (`LAUNCHER_EXTRA_MOUNTS`), it is mapped 1:1 inside the sandbox.
- **Direct Argument Propagation**: All arguments are passed directly to the original binary inside the sandbox.
- E.g., calling `opencode --version` runs `opencode --version` inside the sandbox, and calling `git commit` runs `git commit` inside the sandbox.

---

## Sandbox Administration & Lifecycle

### `scriptcopy` (alias `install-script` / `copy-script`)

Copies the `sandbox-ctl` executable script itself to `~/.local/bin/sandbox-ctl` and sets executable permissions without setting up a sandbox, initializing environment configuration files, or creating systemd service files. Use this command when you want to make `sandbox-ctl` globally available in your user `PATH`.


### `system <target> <install|uninstall|status|cat>`

Manages host system configurations required for advanced features such as Polkit rules:

- **Target `sandbox-sudo.rules`**: Installs or removes `/etc/polkit-1/rules.d/40-sandbox-sudo.rules` to configure the 5-minute sliding window in-memory authorization cache for sandbox privilege escalation (`sudo` and `pkexec`).
- **Actions**:
  - `install`: Writes the Polkit rule file to `/etc/polkit-1/rules.d/40-sandbox-sudo.rules` (elevating via sudo/pkexec if needed).
  - `uninstall`: Removes the Polkit rule file from `/etc/polkit-1/rules.d/40-sandbox-sudo.rules`.
  - `status`: Checks if the Polkit rule file is installed on disk.
  - `cat`: Prints the JavaScript source code of the Polkit rule.
### `install [--no-seeds] [--refresh-seeds] [--new-config] [--new-config-from <path>] [--no-start]`

Sets up:

- the persistent sandbox home directory (`~/.local/sandbox/<app_name>`)
- the workspace (`~/agent-private/<app_name>`)
- creates/copies the configuration file (`~/.config/systemd/user/<app_name>.yml`), establishes wrapper symlinks in `~/.local/bin/`, generates the systemd user service unit file, and creates desktop entries.
- `--new-config-from <path>` accepts a directory path (e.g. `--new-config-from ./`) and searches for `<dir>/<app_name>.yml`, or accepts an explicit file path.
- Automatically inserts/updates `install_source` and exports `LAUNCHER_INSTALL_SOURCE` across hook scripts, container sessions, and sidecar processes.
- **Host Seeds (`host_seeds`):** Copies configured relative files from host `$HOME` into the sandbox home (default: `[".gitconfig"]`). Entries can be bare relative paths (copy if missing, preserving sandbox edits) or `{ path: .config/mimeapps.list, overwrite: true }` (refresh from host on every install). Pass `--no-seeds` (`--no-git-config` alias) to skip seeding or `--refresh-seeds` to overwrite all seeded files from the host.
- **Sandboxed Install Hooks**: Executes all commands listed in `hooks.install` sequentially **inside the sandbox**. Commands execute from first to last (logging warnings if an individual command fails) seeing only the sandboxed filesystem and environment.
- Use `--no-start` to register files without automatically enabling/starting the service (if `service.enabled: true` is configured).

### Named systemd Service

Beyond ephemeral `systemd-run` transient units, `sandbox-ctl` installs a persistent named unit for long-running applications:

```
~/.config/systemd/user/<app_name>.service   # generated by install and on every edit
~/.config/systemd/user/<app_name>.env       # sourced via EnvironmentFile=-%h/...
```

- **Same confinement as transient units**: the unit body carries the identical sandbox property set (bind mounts, `Environment=`, hardening flags) built for the systemd engine, run from the workspace directory (`~/agent-private/<app_name>`), with `WantedBy=default.target`.
- **Main process**: `ExecStart` = `LAUNCHER_SERVICE_CMD` + `LAUNCHER_SERVICE_ARGS` (default `sleep 10`).
- **Sidecars**: `LAUNCHER_SIDECARS="main-gateway indexer"` lists extra processes started beside the main command inside one unit. Per sidecar (`<NAME>` = entry uppercased, `-`/`.` → `_`) override with `LAUNCHER_SIDECAR_<NAME>_CMD`, `_ARGS`, `_ENV_REMOVE` (space-separated keys dropped via `env -u`), `_ENV_OVERRIDE` (`KEY=VALUE`). The wrapper spawns all of them, kills main + sidecars on exit (`trap … EXIT`), and exits when the first one dies (`wait -n`) so systemd restarts the group.
- **Supervision**: `Restart=always` with backoff (60 s → 300 s over 5 steps), rate-limited by `StartLimitIntervalSec=40`/`StartLimitBurst=4`; `KillMode=mixed`, `SIGTERM`, `TimeoutStopSec=30`.
- **Logging**: stdout/stderr to the user journal under `SyslogIdentifier=<app_name>`; read with `sandbox-ctl logs <app_name> [journalctl args…]`.
- **GUI in a static unit**: `LAUNCHER_SERVICE_GUI=true` embeds fixed Wayland/X11 sockets (`wayland-0`, `/tmp/.X11-unix`, `DISPLAY`) in the unit; per-session `.mutter-Xwaylandauth.*` files can never be embedded statically.
- **Lifecycle**: `install` generates the unit, reloads systemd, and (when `LAUNCHER_SERVICE_ENABLED=true`) enables + starts it — `--no-start` registers without starting. `edit` regenerates the unit and restarts an active service to apply env changes. Control with `start`, `stop`, `restart`, `status`, `enable` (login autostart), `disable`, `logs`; `uninstall` stops, disables and removes the unit file.

```bash
# Long-running gateway + sidecar inside one sandboxed unit
cat >>~/.config/systemd/user/myapp.env <<'EOF'
LAUNCHER_SERVICE_ENABLED="true"
LAUNCHER_SERVICE_CMD="myapp"
LAUNCHER_SERVICE_ARGS="gateway --foreground"
LAUNCHER_SIDECARS="metrics-exporter"
LAUNCHER_SIDECAR_METRICS_EXPORTER_CMD="metrics-exporter"
LAUNCHER_SIDECAR_METRICS_EXPORTER_ENV_REMOVE="MYAPP_TOKEN"
EOF
sandbox-ctl edit myapp          # regenerate unit + restart service
sandbox-ctl logs myapp --since 10m
```

### `uninstall`

Stops, disables, and removes the systemd user service file, launcher symlink `~/.local/bin/<app_name>`, and desktop entries.

- **Sandboxed Uninstall Hooks**: Executes all commands listed in `LAUNCHER_UNINSTALL_CMDS` sequentially **inside the sandbox** to clean up installed modules or tools before removing configuration. Persistent data directories and environment files are preserved.

### `destroy`

Permanently deletes the persistent sandbox home directory (`~/.local/sandbox/<app_name>`).
- **Safety**: The workspace directory (`~/agent-private/<app_name>`) is **never** touched or deleted by this command.

### `edit`

Opens the environment configuration file `~/.config/systemd/user/<app_name>.env` in the editor specified by your `$EDITOR` environment variable (defaults to `nano` if unset). If systemd is running and the service is active, restarts the service upon editor exit to apply the updated environment.

### `cat`

Prints the systemd service unit file and environment configuration file contents.

### `selftest`

Runs automated sanity checks and diagnostic tests for the application:

1. **Config & Service File Audits**: Verifies that environment files and systemd service unit files exist and checks for raw/unresolved specifier strings (`%h`, `%H`, etc.).
2. **Systemd Service Unit Status**: Queries and displays the systemd user service unit status via `systemctl --user status`.
3. **Engine Diagnostic Execution**: Executes inline container diagnostics for **both execution engines** (`bwrap` and `systemd` if reachable):
   - Working directory (`PWD`) and `UID`
   - Real `$HOME` resolution (`HOME=$HOME`)
   - Persistent home leak check (verifying `$HOME/.local/sandbox/<app_name>` does NOT exist inside the sandbox)
   - `PATH` directory existence checks
   - Key environment variables (`SHELL`, `XDG_RUNTIME_DIR`, `SSH_AUTH_SOCK`, `DISPLAY`, `WAYLAND_DISPLAY`)
   - Unresolved specifier check in runtime environment (`env | grep -E "%[hHtSEuUbB]"`)


### `shell`

Spawns an interactive shell (`${SHELL:-/bin/bash} -l`) inside the sandbox under standard hardened restrictions. If arguments are provided after `<app_name>`, they are passed directly to the shell (e.g. `sandbox-ctl shell opencode -c "cargo test"`).

### `hotshell`

Spawns an interactive shell with elevated hot privileges and runtime access overrides:

- **SSH Agent Auto-Discovery & Forwarding**: Automatically discovers host SSH agent sockets across candidate paths (`gcr/ssh`, `keyring/ssh`, `gnupg/S.gpg-agent.ssh`, `ssh-agent.socket`, `/tmp/agent.*`) and sets `DISABLE_SSH_AUTH="false"`. In Bubblewrap, automatically creates the parent socket directory before binding.
- **Systemd & DBus Access**: Overrides `DISABLE_DBUS="false"` and `DISABLE_SYSTEMD="false"`, bind-mounting `$XDG_RUNTIME_DIR/bus` and `$XDG_RUNTIME_DIR/systemd` so `systemctl --user` commands can reach the user daemon.
- **KVM Access**: Automatically bind-mounts `/dev/kvm` into the sandbox if `/dev/kvm` exists and is readable/writable by the current user.
- **User Podman Access**: Automatically overrides `DISABLE_USER_PODMAN="false"`, bind-mounting host rootless Podman socket (`$XDG_RUNTIME_DIR/podman/podman.sock`) and ensuring default `containers.conf` is configured.
- **KeePassXC Browser Socket Integration**: Overrides `DISABLE_KEEPASSXC_BROWSER_SOCKET="false"`, bind-mounting host KeePassXC encrypted BrowserServer socket (`${XDG_RUNTIME_DIR}/app/org.keepassxc.KeePassXC/org.keepassxc.KeePassXC.BrowserServer` and `${XDG_RUNTIME_DIR}/org.keepassxc.KeePassXC.BrowserServer`) into the container and exporting `KEEPASSXC_BROWSER_SOCKET_PATH` if present on host.
- **Composite Indicators**: Dynamic prompt indicator reflecting active capability flags:

  | Mode | CLI Switch | Indicator (`SANDBOX_NAME`) |
  | :--- | :--- | :--- |
  | Default Hot Shell | `hotshell <app>` | `<app_name> 🟣` |
  | Hot Shell + Sudo | `hotshell --sudo <app>` | `<app_name> 🟣⚡` |
  | Hot Shell + GUI | `hotshell --gui <app>` | `<app_name> 🟣🎨` |
  | Hot Shell + GUI + Sudo | `hotshell --gui --sudo <app>` | `<app_name> 🟣🎨⚡` |
  | All-Access Hot Shell | `hotshell --all-access <app>` | `<app_name> 🚨` |
  | All-Access + Sudo | `hotshell --all-access --sudo <app>` | `<app_name> 🚨⚡` |
  | All-Access + GUI + Sudo | `hotshell --all-access --gui --sudo <app>` | `<app_name> 🚨🎨⚡` |

- **`--gui` Option (Opt-in Wayland & Desktop Integration)**:
  - **Syntax**: `sandbox-ctl hotshell --gui <app_name> [args...]`
  - **Behavior**: Activates Wayland and X11/Xwayland display forwarding (`$WAYLAND_DISPLAY`, `$DISPLAY`, `$XAUTHORITY`), audio (Pipewire/PulseAudio), DRI/GPU acceleration device nodes, and shared IPC inside the shell. If an X11 `DISPLAY` is detected, runs `xhost +si:localuser:root` so root-escalated GUI applications can render to the host Xwayland display.
  - **Security Model**: By default, `hotshell` keeps Wayland, X11, and GPU access disabled to preserve isolation of clipboard, input buffers, and graphical IPC unless `--gui` is explicitly requested. Note that Polkit authentication prompts are rendered directly on the host by GNOME Shell and **do not require `--gui`**.
  - **Syntax**: `sandbox-ctl hotshell --sudo <app_name> [args...]`
  - **Behavior**: Enables host privilege escalation within the container session (`SANDBOX_SUDO_ENABLED="true"`). Commands executed via `sudo` or `pkexec` inside the sandbox communicate with host PID 1 via the System D-Bus socket (`/run/dbus/system_bus_socket`), triggering the native GNOME Shell modal password dialog on your desktop.
  - **Safety**: Privilege escalation fails closed with an explanatory error unless `--sudo` or `--admin` is specified at session startup.
- **`--all-access` Option & Containment Circumvention**:
  - **Syntax**: `sandbox-ctl hotshell --all-access <app_name> [args...]`
  - **Unified Elevated Debugging**: Exposes both the real host filesystem (`~/real_home`) and the host user runtime daemon sockets (`/run/user/<id>`).
  - **Runtime Access Behavior**: Ignores `DISABLE_XDG_RUNTIME=true`, eliminates the `tmpfs` isolation layer over `$XDG_RUNTIME_DIR`, and directly bind-mounts the host user's `/run/user/<id>` read/write into the sandbox.
  - **Host Filesystem Access**: Mounts host `$HOME` read/write at `~/real_home` and creates a convenience symlink at `~/real_<username>`, exporting `$REAL_HOME="$HOME/real_home"`. Automatically maps host working directories outside the sandbox container home into `~/real_home/<subpath>`.
  - **Security Warning**: `--all-access` is an **intentional circumvention** of sandbox containment. Any modifications performed under `~/real_home` directly mutate host files, and unconfined access to `/run/user/<id>` exposes user daemon IPC endpoints without sandbox isolation.
- **Visual Alert**: Sets `SANDBOX_NAME="<app_name> 🚨"` and emits an alert banner on terminal startup.

### `guishell`

Spawns an interactive shell configured for graphical and hardware-accelerated applications:

- **Display & Audio Overrides**: Automatically forces `DISABLE_WAYLAND="false"`, `DISABLE_X11="false"`, `DISABLE_AUDIO="false"`, `DISABLE_HARDWARE="false"`, `DISABLE_IPC_SHARE="false"`, `DISABLE_XDG_RUNTIME="false"`, and `DISABLE_DBUS="false"`.
- **Indicator**: Sets `SANDBOX_NAME="<app_name> 🎨"`.

### `sudo` & `pkexec` (Desktop GUI Privilege Escalation)

Inside unprivileged container sandboxes, traditional in-container `sudo` and `pkexec` binaries fail because user namespaces map the host root (UID 0) to `nobody` (UID 65534) and systemd drops capabilities with `NoNewPrivileges=yes`. Direct in-container setuid escalation is blocked by the Linux kernel.

`sandbox-ctl` solves this by routing container `sudo` and `pkexec` directly to host PID 1 via the System D-Bus socket (`/run/dbus/system_bus_socket`), invoking transient execution through Polkit (`org.freedesktop.systemd1.manage-units`):

- **Integrated Dispatch**: `sandbox-ctl` implements `cmd_sudo()` internally. The container's `$HOME/.local/bin/sudo` and `$HOME/.local/bin/pkexec` are direct relative symlinks to `sandbox-ctl`.
- **Fail-Closed Security**: `sudo` commands fail immediately with exit code 1 unless `SANDBOX_SUDO_ENABLED="true"` has been set by launching with `hotshell --sudo <app_name>`.
- **Native Desktop GUI Prompt**: Polkit queries the active desktop session, prompting the host GNOME Shell authentication agent to display its native modal password dialog. The container does not need Wayland access or GPU devices for this dialog to appear.
- **Infinite Dialog Timeout**: Sets `SYSTEMD_BUS_TIMEOUT="infinity"`, preventing the default 25-second `libsystemd` client timeout. Like `pamac`, the desktop dialog stays on screen and the calling script waits indefinitely until you approve or cancel.
- **Cgroup & Unit Steering**: Automatically runs transient units under dedicated slice `--slice="sandbox-sudo.slice"` and names units with prefix `--unit="sandbox-sudo-<timestamp>.service"` for precise Polkit rule matching and resource grouping.
- **Full Shell & Pipeline Fidelity**:
  - Automatically selects `--pty` when attached to an interactive terminal, and `--pipe` when stdout/stdin are redirected or piped.
  - Preserves working directory (`--same-dir`) and forwards terminal environment (`TERM`, `DISPLAY`, `WAYLAND_DISPLAY`, `XAUTHORITY`).
  - Strict option boundary: Parses `-u <user>`, `-n` (non-interactive), `-i`/`-s` (root login shell), `-v` (validate), `-k` (reset timestamp), and `--`. Once the command name is reached, all subsequent flags (such as `-u` in `sudo id -u`) pass directly to the target executable.

#### In-Memory Sliding-Window Authorization Cache

By default, Polkit associates temporary authorizations (`auth_admin_keep`) strictly with the caller's process subject (`unix-process:PID`). Because each CLI command runs under an ephemeral newly-spawned PID that terminates upon command exit, Polkit's default cache expires immediately when the process dies.

To achieve seamless, continuous developer workflows without prompting on every command, `sandbox-ctl` provides an in-memory sliding-window Polkit rule managed via:

```bash
sandbox-ctl system sandbox-sudo.rules install
sandbox-ctl system sandbox-sudo.rules status
sandbox-ctl system sandbox-sudo.rules cat
sandbox-ctl system sandbox-sudo.rules uninstall
```

##### How the Sliding Window Rule Works:
1. **Zero Disk Footprint**: Maintains an in-memory dictionary resident in `polkitd` RAM (`sandbox_sudo_cache[sessionKey]`). Nothing is written to `/run/sudo/ts` or disk.
2. **Sliding Window (5 Minutes from Last Access)**:
   - When a command succeeds, the expiration time is reset to `now + 5 minutes` from **that exact moment**.
   - As long as no single idle gap exceeds 5 minutes, you can run commands continuously without any password prompts.
   - If 5 minutes pass with no root commands, the window closes and the next command prompts for your password again.
3. **Multi-Session Compatibility**: Keys sessions by `user@seat` (for physical console `seat0` sessions) and falls back to `user@session` (for systemd user manager sessions, tmux, IDE terminals, and OMP runners where `seat` is unassigned).
4. **Screen-Lock Resilience**:
   - If you lock your screen while within the active 5-minute sliding window, background scripts or builds continue executing root commands seamlessly without being blocked.
   - If the window is expired while the screen is locked, `systemd-run` waits patiently until you unlock your screen, at which point the GNOME Shell dialog appears immediately.

## Execution Engines & Engine Differences

`sandbox-ctl` supports two execution engines configured via `LAUNCHER_ENGINE`:

| Feature / Aspect | Systemd Engine (`LAUNCHER_ENGINE="systemd"`) | Bubblewrap Engine (`LAUNCHER_ENGINE="bwrap"`) |
| :--- | :--- | :--- |
| **Execution Tool** | `systemd-run --user` (transient scopes/services) | `bwrap` (Bubblewrap container executable) |
| **Prerequisites** | Systemd user daemon socket reachable | `bwrap` binary installed in PATH |
| **Persistent HOME** | Host `$HOME/.local/sandbox/<app>` -> `$HOME` | Host `$HOME/.local/sandbox/<app>` -> `$HOME` |
| **Path Mounts** | `BindPaths` systemd properties | `--bind` Bubblewrap arguments |
| **Environment Exports** | `Environment=` systemd properties | `--setenv` Bubblewrap arguments |
| **Background Services** | Registered as native systemd user units | Executed under systemd service or wrapper |
| **Resource Limits** | Native cgroups v2 containment | Managed by parent process tree / namespaces |
| **Logging** | Systemd journal (`journalctl --user`) | Stdout/Stderr streaming |

### Nested Bubblewrap (`bwrap`)

Nested `bwrap` execution works out of the box in default sandboxes across both `systemd` and `bwrap` engines:

- **Systemd Engine**: In systemd transient units, `RestrictSUIDSGID=no` is set so systemd does not install a seccomp BPF filter on `openat2(2)`. Bubblewrap relies on `openat2(..., RESOLVE_IN_ROOT)` for path verification and executes cleanly without requiring elevated capabilities or unconfined privileges.
- **Bubblewrap Engine**: Outer `bwrap` containers preserve unprivileged user namespace nesting (`CLONE_NEWUSER`), allowing inner `bwrap` containers to create unprivileged sandboxes transparently.

### Engine Selection (`LAUNCHER_ENGINE`)
- `"auto"` (Default): Uses systemd if the systemd user manager socket is reachable; otherwise automatically falls back to `bwrap`.
- `"systemd"`: Forces execution through systemd (`systemd-run`). Fails if systemd user socket is unreachable.
- `"bwrap"`: Forces execution through Bubblewrap containers directly, bypassing systemd.

### Environment Identifiers & Shell Prompt Integration

`sandbox-ctl` automatically injects identity environment variables into every sandboxed session:

- **`SANDBOX_NAME`**: Set to the target application name (e.g. `opencode`), or overridden to `<app_name> 🟣` in `hotshell`, `<app_name> 🚨` in `hotshell --all-access`, and `<app_name> 🎨` in `guishell`.
- **`SANDBOX_ENGINE`**: Set to the active engine (`systemd` or `bwrap`).
- **`SANDBOX`**: Set to the target application name (`opencode`).

You can customize your `zsh` or `bash` prompt inside the sandbox to display the active sandbox indicator:

**Zsh (`~/.zshrc`)**:
```zsh
if [[ -n "$SANDBOX_NAME" ]]; then
    PROMPT="%F{cyan}[$SANDBOX_NAME]%f $PROMPT"
fi
```

**Bash (`~/.bashrc`)**:
```bash
if [ -n "$SANDBOX_NAME" ]; then
    PS1="[$SANDBOX_NAME] $PS1"
fi
```

---

## Schema v2 (Multi-Service, Layered Slices/Targets & Scoped Helpers)

Setting `schema_version: 2` in `<app_name>.yml` enables multi-unit declarative sandboxes with layered resource envelopes, delayed startup targets, and least-privilege helper socket scoping. Strict v2 rejects singular `service:`, `isolated_helper:`, and `sidecars:` (declare each daemon under `services:` and each host companion under `helpers:`).

- **`persistent_home`:** Optional override for the default `~/.local/sandbox/<app_name>` directory (for example `persistent_home: ~/.local/sandbox/signal-cli`).
- **`slices:`:** Declares systemd user `.slice` resource envelopes (`description`, `cpu_weight`, `memory_high`, `memory_max`, `tasks_max`, `io_weight`).
- **`targets:` & `startup_delay`:** Declares `.target` groupings (`description`, `wants`, `requires`, `after`, `before`, `part_of`, `wanted_by`). Setting `startup_delay` (e.g. `startup_delay: 60s`) generates `<target>.timer` (`OnActiveSec=<delay>`) enabled at login so KeePassXC unlocks first, while manual `systemctl --user start <target>.target` remains instant.
- **`helpers:` & opt-in consumer `helpers: [...]`:** Declares unsandboxed host companion services with `expose_sockets` (`[{src, dst, ro}]`). Helper sockets are bind-mounted **only** into `general`, `services.<name>`, or `profiles.<name>` entries that explicitly opt in via `helpers: [<helper-name>]`.
- **`services:`:** Declares independent `<service>.service` units (replacing v1 `sidecars:`), each supporting `enabled`, `description`, `cmd`, `args`, `workdir`, `slice`, `helpers`, `capabilities`, `mounts`, `env`, `env_files`, `secrets`, `secrets_wait_unlock`, `unit`, and `systemd`.
- **`unit:` & `systemd:` knobs:**

  - `unit:` sets explicit `[Unit]` / `[Install]` ordering and limits (`after`, `before`, `wants`, `requires`, `part_of`, `binds_to`, `wanted_by`, `start_limit_interval_sec`, `start_limit_burst`).
  - `systemd:` sets `[Service]` lifecycle and hardening knobs (`type`, `restart`, `restart_sec`, `restart_max_delay_sec`, `restart_steps`, `timeout_start_sec`, `timeout_stop_sec`, `kill_mode`, `kill_signal`, `success_exit_status`, `restart_force_exit_status`, `exec_start_pre`, `exec_stop_post`, `memory_high`, `memory_max`, `cpu_weight`, `runtime_directory`, `runtime_directory_preserve`, `protect_proc`, `restrict_namespaces`, `restrict_suidsgid`, `memory_deny_write_execute`, `system_call_architectures`, `umask`, `syslog_identifier`).

- **`env_files`:** Accepts a list of host paths (with optional leading `-` or `{path, optional: true}` dicts) merged additively across `general`, `services`, `helpers`, and `profiles`.
- **`capabilities.network` & optional `mounts.extra`:** `capabilities.network` defaults to `true`; setting `false` isolates networking (`PrivateNetwork=yes` / `--unshare-net`). `mounts.extra` accepts `{src, dst, ro, create, optional}` maps where `optional: true` skips missing host paths and `create` controls whether missing host directories are auto-created.
- **CLI & secret runtime behavior (`--pipe`/`--pty`, `--wait-unlock`, RAM-only tmpfs reuse, explicit unit names):**

  - `run`, `hotrun`, `shell`, `hotshell`, and `guishell` auto-select `systemd-run --pty` when stdin and stdout are both TTYs and `--pipe` otherwise, with explicit `--pipe` / `--pty` overrides.
  - Service control commands (`start`, `stop`, `restart`, `status`, `enable`, `disable`) pass explicit systemd unit names ending in `.target`, `.service`, `.timer`, `.slice`, or `.socket` directly to `systemctl --user` without appending `.service` (e.g. `sandbox-ctl restart mypai.target`).
  - `secrets_wait_unlock` (default `120` s) and `secret-run` / `secret-export --wait-unlock <sec>` poll the KeePassXC BrowserServer socket until unlocked.
  - Transient `systemd-run` commands pass secrets via valueless `--setenv=KEY` and the child process environment (never on the command line), while persistent units receive RAM-only `0600` `EnvironmentFile=%t/sandbox-ctl/<unit>.env`.
  - `sandbox-ctl secret-export` reuses an existing `0600` RAM-only `%t/sandbox-ctl/<unit>.env` file when its keys match (avoiding redundant KeePassXC lookups on service restarts); pass `--refresh` to force re-resolution, or `--all [--refresh]` on v2 manifests to resolve and export every enabled helper and service in one deduplicated session.

---

## Configuration (`.env` file)

Each application's environment configuration file is stored on the host at:
`~/.config/systemd/user/<app_name>.env`

Sourcing this file automatically loads and exports variables into the sandbox environment.

### Configuration Options Reference

- **`LAUNCHER_ENGINE`** (Default: `"auto"`)
  Configures the execution engine (`auto`, `systemd`, or `bwrap`).

- **`DISABLE_XDG_RUNTIME`** (Default: `"false"`)
  Disables binding the host's `$XDG_RUNTIME_DIR` entirely (deactivates Wayland, Pipewire, PulseAudio, DBus).

- **`DISABLE_SSH_AUTH`** (Default: `"false"`)
  Disables forwarding the host's SSH agent socket (`SSH_AUTH_SOCK`).

- **`DISABLE_WAYLAND`** (Default: `"false"`)
  Disables forwarding Wayland compositor sockets.

- **`DISABLE_X11`** (Default: `"false"`)
  Disables forwarding X11/Xwayland display variables (`DISPLAY`, `XAUTHORITY`), `/tmp/.X11-unix`, and Mutter Xwayland auth files.

- **`DISABLE_AUDIO`** (Default: `"false"`)
  Disables forwarding PulseAudio/Pipewire sockets.

- **`DISABLE_DBUS`** (Default: `"false"`)
  Disables forwarding the DBus session socket.

- **`DISABLE_SYSTEMD`** (Default: `"true"`)
  Disables forwarding the systemd user manager socket directory (`$XDG_RUNTIME_DIR/systemd`). When set to `"false"`, enables `systemctl --user` commands inside the sandbox to communicate with the host's systemd user daemon. Automatically forced to `"true"` whenever `DISABLE_DBUS` is set to `"true"`.

- **`DISABLE_KEEPASSXC_BROWSER_SOCKET`** (Default: `"true"`)
  Disables forwarding the host's KeePassXC encrypted BrowserServer socket (`${XDG_RUNTIME_DIR}/app/org.keepassxc.KeePassXC/org.keepassxc.KeePassXC.BrowserServer` / `${XDG_RUNTIME_DIR}/org.keepassxc.KeePassXC.BrowserServer`). When set to `"false"`, mounts the socket and exports `KEEPASSXC_BROWSER_SOCKET_PATH` inside the container if present on the host. Overridden to `"false"` in `hotshell`. Sandboxes do not receive host single-instance lock files or unencrypted CLI sockets. See [KeePassXC Secret Retrieval & Socket Integration](#keepassxc-secret-retrieval-socket-integration) for configuration and usage.

- **`DISABLE_USER_PODMAN`** (Default: `"true"`)
  Disables forwarding the host's rootless Podman socket (`$XDG_RUNTIME_DIR/podman/podman.sock`). When set to `"false"`, `sandbox-ctl` bind-mounts the socket into the container, exports `CONTAINER_HOST="unix://$XDG_RUNTIME_DIR/podman/podman.sock"`, and auto-creates a working `$HOME/.config/containers/containers.conf` with `remote = true` if no configuration exists. This enables standard `podman run`, `podman build`, and `podman ps` inside the sandbox without weakening the container's strict security boundaries (`NoNewPrivileges=yes`, empty `CapabilityBoundingSet`, `ProtectControlGroups=yes`). Automatically overridden to `"false"` in `hotshell`.

- **`DISABLE_IPC_SHARE`** (Default: `"true"`)
  Disables host IPC namespace sharing (set to `"false"` for GPU/ROCm hardware IPC access).

- **`DISABLE_PID_SHARE`** (Default: `"true"`)
  Disables host PID namespace sharing.

- **`DISABLE_HARDWARE`** (Default: `"false"`)
  Disables access to host hardware and DRI/GPU devices (`PrivateDevices=yes` / `--dev /dev`).

- **`LAUNCHER_PRIVATE_BASEPATH`** (Default: `"$HOME/agent-private"`)
  Configures host base directory for private workspaces.

- **`LAUNCHER_PRIVATE_MOUNTS`** (Default: `""`)
  Space-separated list of relative directories under `LAUNCHER_PRIVATE_BASEPATH` to bind-mount.

- **`LAUNCHER_SANDBOX_MOUNTS`** (Default: `""`)
  Space-separated list of other sandboxes to expose (`sandbox_name/subpath`). Host `~/.local/sandbox/sandbox_name/subpath` is mounted directly to `~/.subpath` inside the sandbox (e.g., `deep-research/.cache/deep-research-profiles` mounts to `~/.cache/deep-research-profiles` inside the container).

- **`LAUNCHER_EXTRA_MOUNTS`** (Default: `"$HOME/agent-shared:agent-shared /data/download:download"`)
  Space-separated list of `host-path:sandbox-path` mount specifications. Relative sandbox paths map under `$HOME`.

- **`LAUNCHER_GUI`** (Default: `"false"`)
  Enables desktop entry launcher (`.desktop` file) creation under `~/.local/share/applications/`.

- **`LAUNCHER_GUI_NAME`**, **`LAUNCHER_GUI_COMMENT`**, **`LAUNCHER_GUI_ICON`**, **`LAUNCHER_GUI_CATEGORIES`**, **`LAUNCHER_GUI_TERMINAL`**
  Customize display properties for the generated desktop entry.

- **`LAUNCHER_SERVICE_ENABLED`** (Default: `"false"`)
  Enables background systemd user service.

- **`LAUNCHER_SERVICE_GUI`** (Default: `"false"`)
  Set to `"true"` to allow fixed Wayland/X11 socket forwarding (`wayland-0`, `/tmp/.X11-unix`, `DISPLAY`) in the generated background systemd service unit. Ephemeral per-session `.mutter-Xwaylandauth.*` files are never embedded in static `.service` files.

- **`LAUNCHER_SERVICE_CMD`** (Default: `"sleep"`), **`LAUNCHER_SERVICE_ARGS`** (Default: `"10"`)
  The main background service command and arguments.
  *Example service test configuration*:
  ```bash
  LAUNCHER_SERVICE_CMD="bash"
  LAUNCHER_SERVICE_ARGS='-c "export; exec sleep infinity"'
  ```

- **`LAUNCHER_SIDECARS`** (Default: `"sleep"`)
  Space- or semicolon-separated list of background sidecar processes to monitor with the main service. Per-sidecar tuning via `LAUNCHER_SIDECAR_<NAME>_CMD`, `_ARGS`, `_ENV_REMOVE`, `_ENV_OVERRIDE` (`<NAME>` = entry uppercased, `-`/`.` → `_`). See [Named systemd Service](#named-systemd-service).

- **`LAUNCHER_EXPORTS`** (Default: `()`)
  Bash array containing key-value environment variable exports (e.g. `'KEY=VALUE'`) injected into all execution modes.

- **`LAUNCHER_INSTALL_CMDS`** (Default: `()`)
  Bash array of commands executed **inside the sandbox** during `install`. Must be idempotent. Runs sequentially from first to last.

- **`LAUNCHER_UNINSTALL_CMDS`** (Default: `()`)
  Bash array of commands executed **inside the sandbox** during `uninstall` to clean up installed tools or packages.

---

## KeePassXC Secret Retrieval & Socket Integration

`sandbox-ctl` speaks the encrypted **KeePassXC Browser Integration protocol natively in Python via `PyNaCl` (`nacl.public`)** over KeePassXC's `BrowserServer` UNIX domain socket — no `git-credential-keepassxc` binary, no external helper wrapper, and no DBus Secret Service (`org.freedesktop.secrets`) daemon conflicts.

- **Association state**: Stored as `0600` JSON at `~/.config/sandbox-ctl/keepassxc-association.json` (supports multiple paired databases in one file; override path via `KPXC_CONFIG`).
- **Connection reuse & deduplication**: A single `SecretResolver` session opens one Curve25519-encrypted socket, verifies the database association once (`test-associate`), reuses that connection across every `resolve()` call, and caches resolved URIs in memory.
- **Locked database handling**: When KeePassXC returns `errorCode: "1"` (database locked/not opened), `sandbox-ctl` sends `triggerUnlock: "true"` when interactive (unless `SANDBOX_SECRET_NO_UNLOCK=1`) or polls with `--wait-unlock <sec>` until the database unlocks.

### 1. Socket Forwarding (`DISABLE_KEEPASSXC_BROWSER_SOCKET`)

- **Forwarded Endpoint**: Only the encrypted Native Messaging BrowserServer UNIX domain socket (`${XDG_RUNTIME_DIR}/app/org.keepassxc.KeePassXC/org.keepassxc.KeePassXC.BrowserServer` or `${XDG_RUNTIME_DIR}/org.keepassxc.KeePassXC.BrowserServer`) is forwarded into the sandbox.
- **Excluded Endpoints**: Generic `/tmp/keepassxc-*.socket` and lock files are never mounted, preventing sandbox processes from issuing unauthenticated CLI commands or database lock/unlock actions.
- **Activation**:

  - `hotshell` automatically overrides `DISABLE_KEEPASSXC_BROWSER_SOCKET="false"`.
  - In standard execution modes, enable by setting `DISABLE_KEEPASSXC_BROWSER_SOCKET="false"` in `~/.config/systemd/user/<app_name>.env`.
  - When mounted, `sandbox-ctl` automatically exports `KEEPASSXC_BROWSER_SOCKET_PATH` inside the container.

### 2. Native Secret Management (`sandbox-ctl secret`)

`sandbox-ctl secret` manages KeePassXC association, lookups, and storing entries directly over the host KeePassXC BrowserServer socket (requires `python-pynacl` / `PyNaCl`, no `git-credential-keepassxc` needed):

```bash
# Associate sandbox-ctl with KeePassXC (saves 0600 ~/.config/sandbox-ctl/keepassxc-association.json)
sandbox-ctl secret setup

# Check socket connectivity and live association status
sandbox-ctl secret status

# Add/update an entry via native set-login (with optional random secret generation)
sandbox-ctl secret add "kpxc://mypai/mypai@dagu.localhost" --generate

# Get entry password, username, TOTP, or custom KPH: attribute
sandbox-ctl secret get "kpxc://mypai/mypai@dagu.localhost"
sandbox-ctl secret get "kpxc://browser/important/github.com:test"

# Inspect group hierarchy, export to shell, or run a command with in-memory secrets
sandbox-ctl secret groups
eval "$(sandbox-ctl secret export TOKEN="kpxc://mypai/mypai@dagu.localhost")"
sandbox-ctl secret run --secret TOKEN="kpxc://mypai/mypai@dagu.localhost" -- env

# Pre-populate or refresh RAM-only 0600 %t/sandbox-ctl/<unit>.env files for a v2 manifest
sandbox-ctl secret-export mypai --all
sandbox-ctl secret-export mypai --all --refresh
```

#### URI Scheme Specification: `kpxc://[<group>/][<user>@]<target>[:<field>]`

- **Target**: URL, host, or entry title (e.g. `github.com`, `mypai@dagu.localhost`, `https://api.openai.com`).
- **Hierarchical Groups**: Supports nested paths (e.g. `kpxc://browser/important/github.com:test`). The parser extracts the leaf group (`important`) and matches case-insensitively against KeePassXC's entry group (exact or trailing `/<group>` suffix).
- **Fields**:

  - `password` (default if omitted)
  - `username` (alias `login`)
  - `url`
  - `totp` (queries `get-totp` by entry UUID and returns current TOTP code)
  - Custom attributes from `stringFields` (e.g. `:test` or `:KPH: test`)

### 3. KeePassXC Security Policy & Custom Attributes (`KPH: `)

KeePassXC's browser integration enforces security restrictions to prevent malicious clients or browser extensions from exfiltrating arbitrary entry metadata:

1. **Browser Integration Setting**:

   - In KeePassXC, open **Tools** → **Settings** → **Browser Integration** → **Advanced**.
   - Ensure **Return advanced string fields which start with "KPH: "** is enabled.

2. **Attribute Naming Convention**:

   - Custom string attributes inside an entry's **Advanced** tab must be prefixed with `KPH: `, for example:

     - Field Name: `KPH: test` (or `KPH: api_key`)
     - Field Value: `<secret-value>`

   - Attributes without `KPH: ` are withheld by KeePassXC and will return `Field not found`.
   - `sandbox-ctl secret` normalizes field lookups so both `:test` and `:KPH: test` successfully match `KPH: test`.

3. **Desktop Notifications**:

   - KeePassXC emits a desktop notification (or authorization dialog if configured) whenever an external client queries credentials via the socket.


---

## Podman Integration

To run OCI container workflows (`podman run`, `podman build`, `podman ps`) inside the sandbox without weakening sandbox containment:

- **Architecture**: Uses the client-server remote mode communicating over the host's rootless Podman UNIX socket (`$XDG_RUNTIME_DIR/podman/podman.sock`).
- **Hardening Preservation**: Because container management executes on the host via the host's rootless systemd service, the sandbox process requires no host device nodes (`/dev/fuse`, `/dev/net/tun`), no capability bounding overrides, and no `NoNewPrivileges=no` relaxations.
- **Enabling**:
  - In `~/.config/systemd/user/<app_name>.env`, set `DISABLE_USER_PODMAN="false"`.
  - Or launch via `sandbox-ctl hotshell <app_name>`, which automatically activates user Podman access.
- **Automatic Configuration**: `sandbox-ctl` automatically creates `$HOME/.config/containers/containers.conf` inside the sandbox persistent home if no configuration exists, enabling bare `podman` commands to operate immediately without manual `--remote` flags.
