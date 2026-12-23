# zwaylocky

A lightweight, **ly-inspired** Wayland screen locker for **sway**, written in Zig 0.17. It
locks through `ext-session-lock-v1`, renders a centered text-mode panel (hard-edged
double-line box, block ASCII-art logo, clock/date, `user@host`, masked password field, status
lines, key hints) over a Catppuccin Mocha background or an optional blurred PNG, and
authenticates with PAM asynchronously.

![zwaylocky preview](doc/preview.png)

## Features

* **Secure session lock**: `ext-session-lock-v1` only (no layer-shell fallback), a lock
  surface per output, `configure`/`ack_configure` ordering, `locked`/`finished` handling,
  output hotplug and integer output scaling, `unlock_and_destroy` + `wl_display.sync` before
  exit, and termination signals ignored while locked (a stray SIGTERM/SIGPIPE cannot strand or
  prematurely tear down a locked session).
* **ly-inspired TUI panel**: hard-edged double-line Cairo frame on a monospace grid, block
  ASCII-art `zwaylocky` logo (rendered as crisp Cairo squares; scales down to fit narrow
  outputs), clock + date, `user@host`, `Password:` field with `•` bullets and block cursor,
  error line + failed-attempt count, Caps Lock warning, active keyboard-layout name and
  footer key hints (`Enter unlock · Esc clear`). All elements are config toggles.
* **Catppuccin Mocha defaults**: `#1e1e2e` base, `#181825` panel, blue border/clock,
  mauve logo, red errors, yellow warnings — matching the bar and the old
  `swaylock -c 1e1e2e` fallback. Font/colors are configurable in ZON.
* **Solid or PNG background**: solid theme color by default; `-i/--image PATH` loads a PNG via
  Cairo with `fill` / `fit` / `stretch` / `center` scaling and an optional dim overlay; a bad
  image falls back to solid. No built-in screenshot/blur: the `contrib/zwaylocky-blur` wrapper
  keeps the grim + ImageMagick blur + already-locked guard workflow.
* **Async PAM authentication**: libpam via extern declarations on a detached worker thread
  with a pipe wakeup, so a slow PAM module never freezes the UI. Own `zwaylocky` PAM service
  (override with `--pam-service`, e.g. `swaylock`); friendly failures/attempts; fixed-size
  password buffers zeroed with volatile writes; nothing secret is logged.
* **Drop-in for swayidle/power-off chains**: `-f/--daemonize` returns the parent 0 only after
  the compositor confirms `locked`; `--ready-fd FD` writes a newline at the same point, so
  `swayidle ... 'zwaylocky-blur && swaymsg "output * power off"'` and `before-sleep` are safe.
* **NixOS first-class**: flake package (ReleaseSafe), devShell with all dev libraries,
  NixOS module (`programs.zwaylocky.enable` installs the package and defines
  `security.pam.services.zwaylocky = {}`).
* **No third-party Zig dependencies**: raw Wayland, wl_shm, Cairo/Pango, xkbcommon and libpam
  are system libraries via `extern "c"` declarations (same pkg-config + `/nix/store` fallback
  discovery as i3status-zig).

## Usage

```sh
zwaylocky                                  # lock now (foreground; exits on unlock)
zwaylocky -f                              # daemonize; parent exits 0 only after locked
zwaylocky --pam-service swaylock          # use an existing PAM service
zwaylocky -i ~/.cache/bg.png -s fill      # PNG wallpaper + scaling
zwaylocky -c 1e1e2e                       # solid background override
zwaylocky -C ~/.config/zwaylocky/config.zon
zwaylocky --help | --version
```

Lock options: `-f/--daemonize`, `--ready-fd FD`, `-i/--image PATH`, `-s/--scaling
fill|fit|stretch|center`, `-c/--color HEX`, `-C/--config PATH`, `--pam-service NAME`, `-d/--debug`,
`-h/--help`, `-v/--version`. `--pam-confdir DIR` is a testing aid using `pam_start_confdir`.

Developer options (no Wayland or PAM needed):

```sh
zwaylocky --preview out.png --preview-size 1920x1080 --preview-scale 1 --preview-state idle
# states: idle | typing | checking | failed | caps | minimal
```

The preview uses the exact same Cairo/Pango renderer as the live lock surfaces.

### Configuration

ZON at `$XDG_CONFIG_HOME/zwaylocky/config.zon` or `~/.config/zwaylocky/config.zon`; CLI flags
override it. Defaults are baked in, so the file is optional:

```zig
.{
    .pam_service = "zwaylocky",
    .font = "JetBrainsMono Nerd Font 14", // must be monospace for the block logo
    .time_format = "%H:%M",
    .date_format = "%a %d/%m",
    .theme = .{
        .background = "#1e1e2e",
        .panel = "#181825",
        .border = "#89b4fa",
        .logo = "#cba6f7",
        .text = "#cdd6f4",
        .muted = "#7f849c",
        .field = "#313244",
        .error_color = "#f38ba8",
        .warning = "#f9e2af",
        .accent = "#89b4fa",
    },
    .background = .{
        .image = null,
        .scaling = .fill, // .fill | .fit | .stretch | .center
        .dim = 0.0,       // 0.0–0.95 black overlay over the image
    },
    .ui = .{
        .show_logo = true,
        .show_clock = true,
        .show_date = true,
        .show_user_host = true,
        .show_error = true,
        .show_attempts = true,
        .show_caps = true,
        .show_hints = true,
        .show_layout = true,
        .padding_x = 2,
        .padding_y = 1,
        .panel_width = 0, // total panel width in cells; 0 = auto
    },
    .logo = .{
        // Override the block ASCII art (any list of strings; use plain text for a
        // Pango-rendered logo), or set .show_logo = false.
    },
}
```

## Installation

### Nix flake

```sh
nix build .            # result/bin/zwaylocky
nix run .
```

As a NixOS module (installs the package and defines `security.pam.services.zwaylocky`, standard
`pam_unix` rules like `programs.sway` does for swaylock):

```nix
{
  inputs.zwaylocky.url = "github:ACRae/zwaylocky";

  # in /etc/nixos/configuration.nix (or an imported module):
  imports = [ inputs.zwaylocky.nixosModules.default ];
  programs.zwaylocky.enable = true;
}
```

Until the module is enabled on a machine, `swaylock`'s existing PAM service works for testing:
`zwaylocky --pam-service swaylock`.

### sway + blurred background wrapper

`contrib/zwaylocky-blur` mirrors the old `swaylock-blur` (pgrep guard, grim screenshot,
`magick -blur 0x10`, `zwaylocky -f -i ... -s fill`, `-c 1e1e2e` fallback) and forwards extra
arguments to zwaylocky:

```sh
install -Dm755 contrib/zwaylocky-blur ~/.local/bin/zwaylocky-blur
# optional: zwaylocky-blur --pam-service swaylock
```

In `~/.config/sway/config`:

```sh
bindsym $mod+Escape exec zwaylocky-blur
exec swayidle -w timeout 3600 'zwaylocky-blur && swaymsg "output * power off"' \
  resume 'swaymsg "output * power on"' timeout 5400 'systemctl --no-block suspend' \
  after-resume 'swaymsg "output * power on"' before-sleep 'zwaylocky-blur'
```

Requires `grim`, `imagemagick` (`magick`) and `procps` (`pgrep`) on the session PATH (your
existing sway `extraPackages` already has grim and imagemagick).

### From source

Requires Zig 0.17.1 plus system Pango/Cairo, libxkbcommon and libpam development libraries
(provided by `nix develop`).

```sh
zig build                          # Debug build (fast development loop)
zig build -Doptimize=ReleaseSafe   # release build
zig-out/bin/zwaylocky --version
zig build test --summary all       # unit tests
zig test tools/zig_probe.zig       # Zig 0.17 std API probe
```

## Testing and visual verification

* `zig build test --summary all` — 27 unit tests: config/ZON, password editing/UTF-8,
  clock/date + tick scheduling, preview states, row model, background scaling math,
  xkbcommon wrapper safety, PAM conversation/mapping/zeroing, Wayland wire encoding,
  palette and Cairo render layout/pixel assertions (font-dependent assertions are skipped
  automatically in font-less sandboxes).
* `tools/visual_check.sh` — renders the 15-image preview matrix (states × sizes × scales ×
  alternate theme/font × custom text logo × wallpaper fill/fit/center/dim) into
  `zig-out/preview/` and runs ImageMagick pixel/layout checks (dimensions, corner colors,
  centered panel bbox, state accent colors, wallpaper letterboxing). **Open and inspect the
  PNGs** after running: typography, logo alignment, frame, spacing and colors need eyes.
* `tools/nested_check.sh` — safe live check in a nested sway (never the real session): locks
  with `zwaylocky -f`, verifies ready-fd ordering and daemon parent exit 0, checks a second
  instance is denied, captures a host screenshot into `zig-out/live/nested-lock.png`, and
  cleans up.
* `--preview` / `--pam-confdir` support the same checks without risking the real session.
* Real-session acceptance (Super+Escape, unlock with your password, swayidle power-off chain,
  before-sleep) is the final manual check; see `doc/milestones.md` M5.

## Development

`doc/` is the source of truth: [doc/plan.md](doc/plan.md) (vision, decisions, architecture,
testing and visual verification), [doc/milestones.md](doc/milestones.md) (roadmap/status),
[doc/protocols.md](doc/protocols.md) (verified `ext-session-lock-v1`, Wayland, PAM, xkbcommon
and environment notes), [doc/zig-0.17.md](doc/zig-0.17.md) (verified Zig 0.17 patterns and
traps). [AGENTS.md](AGENTS.md) has the working rules and commands.

## License

MIT — see [LICENSE](LICENSE). The ly-inspired look is an original TUI design; no ly code or
assets are copied.
