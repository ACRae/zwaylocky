# zwaylocky

A lightweight, **ly-inspired** Wayland screen locker for **sway**, written in Zig 0.17. It
locks through `ext-session-lock-v1` and renders a centered panel directly on Wayland with
Cairo/Pango: a big block-ASCII clock, date, `< action >` selector (unlock, suspend, shutdown,
logout, reboot), fixed `login: user@host`, a `password:` row shown only in unlock mode,
status/error line, and footer hints + keyboard-layout indicator. Background is Catppuccin
Mocha by default or an optional blurred PNG. Authentication uses PAM asynchronously.

![zwaylocky preview](doc/preview.png)

## Features

* **Secure session lock**: `ext-session-lock-v1` only (no layer-shell fallback), a lock
  surface per output, `configure`/`ack_configure` ordering, `locked`/`finished` handling,
  output hotplug and integer output scaling, `unlock_and_destroy` + `wl_display.sync` before
  exit, and termination signals ignored while locked (a stray SIGTERM/SIGPIPE cannot strand or
  prematurely tear down a locked session).
* **ly-inspired layout**:
  * centered single-line box sized from `panel_width` cells (≈495×283 px at the default
    `font_size = 11` on 1080p); big **block-ASCII clock** (Cairo square
    glyphs for `0`–`9`, colon and spaces — same style as the old `zwaylocky` logo, falling
    back to large Pango text for unsupported formats), with date (`%Y-%m-%d`) centered
    directly beneath at the original tight spacing;
  * `ui.uppercase` (default `true`) switches all labels, actions, statuses and the layout
    indicator between **Title Case** (`Login:`, `Password:`, `Unlock`, `Shutdown`,
    `Caps Lock Is On`, `English (US)`) and **lowercase** (`login:`, `password:`, `unlock`,
    `shutdown`, `caps lock is on`, `english (us)`);
  * centered `< action >` selector cycled with **←/→** (action label centered on screen,
    chevrons padded in from the sides): `unlock` → `suspend` → `shutdown` → `logout` →
    `reboot`; Enter confirms;
  * fixed, non-editable `login: acrae@nixos` row;
  * `password:` row (one aligned `*` per character + block cursor) shown **only when unlock
    is selected**; other actions hide it while keeping the panel size stable. Holding
    Backspace repeats using sway's `repeat_info` (40 Hz / 250 ms on this machine);
  * bottom row: status messages (`Caps Lock Is On`, `Checking…`, PAM errors) on the left and
    the active keyboard-layout indicator (`English (US)`) on the right, vertically centered on
    the same line. No key hints. Equal full-line vertical spacing separates login, password
    and this bottom row.
* **Actions** match the existing power-menu commands:
  * `unlock`: Enter submits the password through PAM; Esc/Ctrl+U clears; Ctrl+W deletes a word.
  * `suspend`: `systemctl suspend` (the lock stays active across suspend/resume).
  * `shutdown`: `systemctl poweroff`.
  * `logout`: `swaymsg exit`.
  * `reboot`: `systemctl reboot`.
  * Confirming a non-unlock action immediately resets the screen to a fresh `unlock` state
    (empty password, selector on `unlock`), so resuming from suspend shows the ready unlock
    screen instead of the action screen; a failed action is shown as an error on the unlock
    screen. Esc while a non-unlock action is selected returns to `unlock`; typing/Backspace
    are ignored outside unlock mode; repeated Enter/Esc events are ignored.
* **Catppuccin Mocha defaults**: `#1e1e2e` base, `#181825` panel, blue border/clock/cursor/
  layout `#89b4fa`, text `#cdd6f4`, muted `#7f849c`, red errors, yellow warnings. Font/colors
  are configurable in ZON.
* **Solid or PNG background**: solid theme color by default; `-i/--image PATH` loads a PNG via
  Cairo with `fill` / `fit` / `stretch` / `center` scaling and an optional dim overlay; a bad
  image falls back to solid. No built-in screenshot/blur: `contrib/zwaylocky-blur` keeps the
  grim + ImageMagick blur + already-locked guard workflow.
* **Configurable UI text size**: `font` sets the Pango family/style and `font_size` (default
  `11.0` pt) sets the body text size for date, action selector, login, password, status and
  layout indicator; the block-ASCII clock scales with the cell grid.
* **Async PAM authentication**: libpam via extern declarations on a detached worker thread
  with a pipe wakeup, so a slow PAM module never freezes the UI. Own `zwaylocky` PAM service
  (override with `--pam-service`, e.g. `swaylock`); friendly failure messages; fixed-size
  password buffers zeroed with volatile writes; nothing secret is logged.
* **Drop-in for swayidle/power-off chains**: `-f/--daemonize` returns the parent 0 only after
  the compositor confirms `locked`; `--ready-fd FD` writes a newline at the same point, so
  `swayidle ... 'zwaylocky-blur && swaymsg "output * power off"'` and `before-sleep` are safe.
* **NixOS first-class**: flake package (ReleaseSafe), devShell with all dev libraries, NixOS
  module (`programs.zwaylocky.enable` installs the package and defines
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

Controls: `←/→` cycle the action selector; `Enter` unlocks (unlock mode) or confirms the
selected action; `Esc` returns to unlock or clears the password/error in unlock mode;
`Mod+Space` (Super+Space) cycles the active keyboard layout via sway
(`input * xkb_switch_layout next`), updating the bottom indicator; printable UTF-8 types the
password in unlock mode, Backspace deletes a codepoint (hold to repeat), Ctrl+U clears,
Ctrl+W deletes a word.

Developer options (no Wayland or PAM needed):

```sh
zwaylocky --preview out.png --preview-size 1920x1080 --preview-scale 1 --preview-state unlock
# states: unlock | typing | checking | failed | caps | suspend | shutdown | logout | reboot | minimal
```

The preview uses the exact same Cairo/Pango renderer as the live lock surfaces.

### Configuration

ZON at `$XDG_CONFIG_HOME/zwaylocky/config.zon` or `~/.config/zwaylocky/config.zon`; CLI flags
override it. Defaults are baked in, so the file is optional:

```zig
.{
    .pam_service = "zwaylocky",
    .font = "JetBrainsMono Nerd Font", // monospace family/style; size comes from font_size
    .font_size = 11.0,                  // points, applies to date/action/login/password/status/layout
    .time_format = "%H:%M",
    .date_format = "%Y-%m-%d",
    .theme = .{
        .background = "#1e1e2e",
        .panel = "#181825",
        .border = "#89b4fa",
        .text = "#cdd6f4",
        .muted = "#7f849c",
        .error_color = "#f38ba8",
        .warning = "#f9e2af",
        .accent = "#89b4fa", // block-ASCII clock, cursor, layout indicator
    },
    .background = .{
        .image = null,
        .scaling = .fill, // .fill | .fit | .stretch | .center
        .dim = 0.0,       // 0.0–0.95 black overlay over the image
    },
    .ui = .{
        .show_clock = true,
        .show_date = true,
        .show_login = true,
        .show_error = true,
        .show_caps = true,
        .show_layout = true,
        .uppercase = true,   // true = Title Case (Login, Shutdown); false = lowercase (login, shutdown, english (us))
        .padding_x = 2,      // cells
        .padding_y = 1,      // lines
        .panel_width = 55,   // desired total panel width in cells; 0 = auto
        .selector_width = 42, // < action > row width in cells; 0 = content width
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

* `zig build test --summary all` — 31 unit tests: config/ZON, password editing/UTF-8,
  action selector cycling/confirmation, clock/date + tick scheduling, preview states, row
  model, background scaling math, xkbcommon wrapper safety, PAM conversation/mapping/zeroing,
  Wayland wire encoding, keymap-EOF mmap loading, palette and Cairo render layout/pixel
  assertions (font-dependent assertions are skipped automatically in font-less sandboxes).
* `tools/visual_check.sh` — renders the 18-image preview matrix (states including every
  action × sizes × scales × alternate theme/font/seconds-clock × wallpaper fill/fit/center/dim)
  into `zig-out/preview/` and runs ImageMagick pixel/layout checks (dimensions, corner colors,
  centered panel bbox and stable panel size across actions, action images differ, state accent
  colors, wallpaper letterboxing). **Open and inspect the PNGs** after running: clock glyph
  alignment, spacing, centering and colors need eyes.
* `tools/nested_check.sh` — safe live check in a nested sway (never the real session): locks
  with `zwaylocky -f`, verifies ready-fd ordering and daemon parent exit 0, checks a second
  instance is denied, captures a host screenshot into `zig-out/live/nested-lock.png`, and
  cleans up.
* `--preview` / `--pam-confdir` support the same checks without risking the real session.
  Nested live tests with `wtype` verified action cycling (unlock → suspend hides the password
  row) and a safe logout action (`swaymsg exit` exits only the nested sway).
* Real-session acceptance (Super+Escape, unlock with your password, swayidle power-off chain,
  before-sleep, optionally suspend/logout/reboot actions) is the final manual check; see
  `doc/milestones.md` M5.

## Development

`doc/` is the source of truth: [doc/plan.md](doc/plan.md) (vision, decisions, architecture,
testing and visual verification), [doc/milestones.md](doc/milestones.md) (roadmap/status),
[doc/protocols.md](doc/protocols.md) (verified `ext-session-lock-v1`, Wayland, PAM, xkbcommon
and environment notes), [doc/zig-0.17.md](doc/zig-0.17.md) (verified Zig 0.17 patterns and
traps). [AGENTS.md](AGENTS.md) has the working rules and commands.

## License

MIT — see [LICENSE](LICENSE). The ly-inspired look is an original TUI design; no ly code or
assets are copied.
