# Project plan

## Vision

A small, fast Wayland screen locker for **sway** with a **ly-inspired TUI look**, written in
Zig 0.17 with no third-party Zig dependencies: a drop-in replacement for the `swaylock` +
`swaylock-blur` setup on this NixOS + sway machine. The lock screen is a centered, hard-edged
text panel (box frame, ASCII-art logo, clock/date, user@host, masked password field, status
lines and key hints) over a solid Catppuccin Mocha background or an optional blurred screenshot.
It locks through `ext-session-lock-v1` and authenticates through PAM asynchronously.

## Goals

1. **Secure session lock**: speak `ext-session-lock-v1` directly (the protocol swaylock 1.8
   uses), with a lock surface for every output, and never rely on layer-shell for locking.
2. **ly-inspired look**: centered text-mode panel with a hard-edged box frame, big block
   ASCII-art logo spelling `zwaylocky`, clock + date, `user@host`, masked password field with a
   cursor, error + failed-attempt line, Caps Lock warning, keyboard-layout indicator and a key
   hints footer. All on by default, all configurable.
3. **ly TUI typography**: monospace character-grid layout rendered with Cairo/Pango at the
   output's integer scale — crisp, hard-edged (no rounded rectangles, no shadows), Catppuccin
   Mocha palette matching the bar.
4. **Reliable authentication**: libpam (`pam_unix` by default) on a worker thread so a slow PAM
   module never freezes the UI; own PAM service `zwaylocky`, overridable with
   `--pam-service`; passwords never logged and buffers zeroed.
5. **Drop-in for the current lock workflow**: solid `#1e1e2e` background by default, optional
   PNG wallpaper (`-i/--image`, `-s/--scaling`, dim), and `-f/--daemonize` + `--ready-fd` that
   return **only after the compositor sends `locked`**. That ordering is what makes
   `swayidle ... 'zwaylocky-blur && swaymsg "output * power off"'` and `before-sleep` safe.
6. **Blurred screenshot workflow preserved**: a `zwaylocky-blur` wrapper (grim + ImageMagick,
   already-locked guard) replaces `swaylock-blur`; blur/screenshot capture stays outside the
   locker, so the client has no capture dependency.
7. **Configurable ZON config**: `~/.config/zwaylocky/config.zon` (same convention as
   i3status-zig): theme palette, font, logo lines, UI toggles, clock/date formats, background,
   scaling, dim, PAM service.
8. **NixOS first-class**: flake package (`zigStdenv` + `zig.hook`, ReleaseSafe), devShell, and a
   NixOS module (`programs.zwaylocky.enable`, installing the package and defining the
   `zwaylocky` PAM service); `zig build` Debug loop, `nix build .` only at release checkpoints.
9. **Verifiable by eye**: every UI milestone renders deterministic PNG previews and live
   nested-sway screenshots that are actually opened and inspected (see Testing and visual
   verification); M4 is a dedicated visual verification and polish phase.
10. **No third-party Zig dependencies**: only system Pango/Cairo/GLib, libxkbcommon and libpam
    linked, using the same pkg-config + Nix-store fallback discovery as i3status-zig.

## Non-goals (v1)

* X11/i3 support, non-Linux platforms, other compositors without `ext-session-lock-v1`.
* A general-purpose lockscreen framework, plugins, themes/asset files, animations, video.
* Fingerprint/face authentication, user switching, multi-user login (ly's job, not a locker's).
* Built-in screenshot/blur capture (kept in the `zwaylocky-blur` wrapper).
* Fractional scaling (`wp_fractional_scale_v1`), IME/Compose text input, touch gestures.
* Replacing `swayidle`, `grim`, or `magick`; changing the bar or display manager.
* A layer-shell fallback lock mode (insecure; rejected).

## Environment survey (2026-12-23)

| Surface | Finding | Consequence |
|---|---|---|
| Compositor | sway 1.12, wlroots 0.20.3 (`libwlroots` ships session-lock support); single output `HDMI-A-1` 1920×1080 scale 1; swaybar Catppuccin Mocha, font `JetBrainsMono Nerd Font 10.5`. | Target sway 1.12 + `ext-session-lock-v1`; design for 1920×1080, handle any output size/scale. `ext_session_lock_manager_v1` advertisement is verified live in M1. |
| Current lock | `~/.local/bin/swaylock-blur`: `pgrep` guard, `grim` screenshot, `magick -blur 0x10`, then `swaylock -f -i img -s fill` (fallback `swaylock -f -c 1e1e2e`). | Keep a `zwaylocky-blur` wrapper; zwaylocky needs `-f`, `-i`, `-s`, `-c`. No in-process screenshot. |
| Lock triggers | sway `bindsym $mod+Escape exec swaylock-blur`; `swayidle -w timeout 3600 'swaylock-blur && swaymsg "output * power off"' ... before-sleep 'swaylock-blur'`; suspend after 5400 s. | `-f` parent must exit **after** `locked`; `before-sleep` must not hang; already-locked guard must avoid grim while locked/output off. |
| Authentication | `/etc/pam.d/swaylock` exists (NixOS `programs.sway` sets `pam.services.swaylock = {}`): `pam_unix` auth sufficient + `pam_deny`, standard account/session. No `zwaylocky` service yet. | Default `zwaylocky` PAM service from the NixOS module; `--pam-service swaylock` for testing before enabling the module. |
| Display manager | ly 1.5.0 installed (`/run/current-system/sw/bin/ly`), the visual reference (TUI box, monospace, centered panel). | Look inspiration only; no ly integration/session handling. |
| Toolchain | Zig 0.17.1 (nixpkgs matches); NixOS classic `/etc/nixos` with flakes, no home-manager; `flake.lock` pinned to the same nixpkgs rev as i3status-zig/zingthingtray. | Zig 0.17 discipline from `doc/zig-0.17.md`; Debug `zig build` loop; flake package/devShell/NixOS module. |
| Existing code patterns | i3status-zig: raw Wayland client + wl_shm + Cairo/Pango via externs, xkbcommon wrapper, ZON config, pkg-config + `/nix/store` lib discovery, `doc/zig-0.17.md` + `tools/zig_probe.zig`. | Reuse the proven patterns (ported/adapted, not imported). |
| Fonts/libs in store | Pango 1.58, Cairo 1.18, libxkbcommon 1.13, linux-pam 1.7.3 (with `pam.pc`), wayland-protocols 1.50 (`ext-session-lock-v1.xml`). | All link inputs available; no vendored code. |

## Requirements analysis

| # | Requirement | How zwaylocky meets it |
|---|---|---|
| 1 | Real session lock | `ext-session-lock-v1` lock + per-output lock surfaces; wait for `locked`; unlock only after PAM success via `unlock_and_destroy` + `wl_display.sync`. |
| 2 | ly-inspired screen | Centered TUI panel on a cell grid: double-line hard-edged box, `zwaylocky` block ASCII logo, clock + date, `user@host`, `Password:` + bullets + cursor, error/attempts, Caps Lock warning, layout indicator, key hints footer. |
| 3 | Readable background | Solid Catppuccin Mocha `#1e1e2e` default; optional PNG wallpaper with fill/fit/stretch/center scaling and dim overlay. |
| 4 | Correct lock ordering | `-f/--daemonize`: parent exits 0 only after `locked` (status pipe from child); `--ready-fd FD` writes `\n` on `locked`; failures before lock exit non-zero. |
| 5 | Suspension/power races | `locked` is only sent by the compositor after a locked frame is presented on all outputs; the wrapper chains power-off after that. `before-sleep` lock command returns then, and never hangs when already locked. |
| 6 | Async PAM | Worker thread owns a PAM handle per attempt; result returned over a pipe polled with the Wayland fd; UI shows `Checking…` and stays responsive. |
| 7 | Password hygiene | Fixed 256-byte buffer, UTF-8-aware append/backspace, zeroed with volatile writes after submit/failure/exit; never logged; empty submit ignored; input disabled while an attempt is in flight. |
| 8 | Configuration | ZON file with defaults; CLI overrides; every UI element and theme color is a toggle/field. |
| 9 | NixOS integration | Flake package, devShell, NixOS module (`programs.zwaylocky.enable` → package + `security.pam.services.zwaylocky = {}`); README snippet for sway/swayidle. |
| 10 | Testing + visual proof | Unit tests, hermetic Zig probe, offscreen `--preview` PNG matrix with automated pixel/layout checks, nested-sway live lock + screenshot inspection, dedicated M4 visual sign-off, real-session test in M5. |

## Decisions

| # | Decision | Alternatives | Rationale |
|---|---|---|---|
| D1 | Zig 0.17.1, no third-party Zig deps, Linux/sway only; link system Pango/Cairo/GLib, libxkbcommon and libpam with extern declarations (no C headers). | Rust/C; libwayland; GTK/gtk-layer-shell. | Matches i3status-zig/zingthingtray discipline; reuses proven raw Wayland + Pango/Cairo patterns; fast Debug builds. |
| D2 | Lock via `ext-session-lock-v1` only. No layer-shell fallback. | `zwlr_layer_shell_v1` fullscreen overlay; sway-specific IPC. | Compositor-enforced security: blanks all outputs before `locked`, blocks normal clients, keeps session locked if the client dies. Layer-shell can be covered/raced and is not a lock protocol. |
| D3 | Lock lifecycle: create lock + a lock surface per `wl_output` (present and hotplugged), ack first `configure` before any commit, attach buffers matching configured logical size × integer output scale; wait for `locked`; only then signal ready-fd/daemonize parent. Handle `finished` before `locked` as "already locked/denied" (exit non-zero), after `locked` as compositor ending lock; unlock only via `unlock_and_destroy`, followed by `wl_display.sync` before exit. | Single output; commit before ack; exit on TERM/SIGPIPE. | Protocol requirements (`ext-session-lock-v1.xml`); prevents races with suspend/power-off; avoids protocol errors. |
| D4 | Signal policy: SIGTERM/SIGINT/SIGHUP ignored while locked (exiting would leave the session locked); SIGPIPE ignored always; before `locked` a termination signal cleans up with `destroy` (not unlock) and exits non-zero; Wayland display error/EOF exits (compositor policy keeps lock). | Default signal termination. | A stray signal or closed pipe must never strand or prematurely tear down a locked session; `before-sleep`/`swayidle` robustness. |
| D5 | Rendering: raw Wayland + wl_shm ARGB8888 buffers + Cairo/Pango + xkbcommon; hard-edged Cairo rectangles for the panel frame on a monospace cell grid; Pango for all text/logo/box content; Cairo PNG loader for optional wallpaper. Integer output scale only. | Pure Zig bitmap-font renderer; GTK; pre-rendered atlas. | Agreed with user; crisp text at any scale, reuses i3status-zig's verified Pango/Cairo/Wayland code patterns; no GTK. |
| D6 | Look defaults (all ON): double-line box frame, block ASCII-art logo spelling `zwaylocky`, clock + date, `user@host`, `Password:` field with `•` bullets + block cursor, error line + failed-attempt count, Caps Lock warning, keyboard-layout indicator, footer hints (`Enter unlock · Esc clear`). All are ZON toggles. | Minimal password-only screen; logo off. | Agreed with user; ly-inspired TUI completeness with zero clutter (status lines only appear when relevant). |
| D7 | Theme: Catppuccin Mocha defaults matching the bar and the old `swaylock -c 1e1e2e`: background `#1e1e2e` (base), panel `#181825` (mantle), border `#89b4fa` (blue), logo/accent `#cba6f7` (mauve), text `#cdd6f4`, muted `#7f849c` (overlay1), field `#313244` (surface0), error `#f38ba8` (red), warning `#f9e2af` (yellow). Configurable palette. Default font `JetBrainsMono Nerd Font 14` (must be monospace for the ASCII logo/grid; Pango cell metrics derived from the loaded font). | ly classic blue; monochrome; hardcoded palette. | Agreed with user; matches desktop; palette/font overridable in config. |
| D8 | Background: solid theme color by default; `-i/--image PATH` loads a PNG via Cairo; `-s/--scaling fill|fit|stretch|center`; config/CLI dim overlay (`0.0`–`0.9`); load failure logs and falls back to solid. No built-in capture/blur. `contrib/zwaylocky-blur` replaces `swaylock-blur` (pgrep guard, grim, magick blur, `zwaylocky -f -i ... -s fill`, fallback `-c`). | Built-in grim/screencopy; always blurred background. | Agreed with user; keeps locker small and compositor-agnostic; preserves the existing blurred-screenshot workflow via the wrapper. |
| D9 | Authentication: libpam via extern declarations (`pam_start`, `pam_authenticate`, `pam_end`), `struct pam_conv` with conversation answering `PAM_PROMPT_ECHO_OFF` with the password and `PAM_PROMPT_ECHO_ON` with the username (other styles error/info ignored); auth runs on a detached worker thread per attempt with a fixed 256-byte password copy; result posted on a pipe (polled with Wayland fd); main thread clears/zeroes and unlocks on `PAM_SUCCESS`; failures map to a friendly message + attempt counter. Only `pam_authenticate` (no session/credential/account phase, matching swaylock). Empty password ignored by default. Input disabled while checking. | Forked helper, PAM via subprocess, synchronous PAM. | Verified PAM API/constants on this machine; worker thread keeps UI responsive; minimal privilege surface. |
| D10 | PAM service default `zwaylocky`; `--pam-service NAME` override. NixOS module sets `security.pam.services.zwaylocky = { }` (standard `pam_unix` rules, identical mechanism to `programs.sway`'s `pam.swaylock`). Pre-check `/etc/pam.d/<service>` (or PAM start error) for a friendly message suggesting `--pam-service swaylock` / enabling the module. | Reuse `swaylock` service by default. | Own service avoids depending on swaylock's package; `--pam-service swaylock` available for immediate live testing on this machine. |
| D11 | Input: compositor keymap from `wl_keyboard.keymap` → xkbcommon `xkb_keymap_new_from_string` (format 1 = text v1); keycode = evdev + 8; text via `xkb_state_key_get_utf8`, special keys via `xkb_state_key_get_one_sym` (Backspace, Return/KP_Enter, Escape); modifiers via `xkb_state_update_mask`; Caps Lock from the `Lock` modifier; layout name from `xkb_keymap_layout_get_name(active group)` (display name supplied by the keymap, no hardcoded mapping table). Editing: printable UTF-8 append (max 255 bytes), Backspace removes one codepoint, Esc or Ctrl+U clears the field, Ctrl+W deletes the last word, Enter submits; wlroots repeat events (`wl_keyboard.key` state 2) are handled, `repeat_info` parsed. | Hardcoded keymap; keycode tables; manual language mapping. | Respects the user's active layouts/modifiers without locale magic; verified protocol/xkb APIs recorded in `doc/protocols.md`. |
| D12 | Config: ZON parsed with `std.zon.parse.fromSlice` (same as i3status-zig), default path `$XDG_CONFIG_HOME/zwaylocky/config.zon` or `~/.config/zwaylocky/config.zon`, `-C/--config PATH`; CLI flags override config; invalid explicit config is an error. Fields: theme colors, font, logo lines/show_logo, UI toggles, time/date formats, background image/scaling/dim, pam_service, panel width override. | TOML/INI/JSON; CLI-only. | Native Zig parser, comments allowed, no deps, consistent with i3status-zig. |
| D13 | CLI: `-f/--daemonize`, `--ready-fd FD`, `-i/--image PATH`, `-s/--scaling fill|fit|stretch|center`, `-c/--color HEX`, `-C/--config PATH`, `--pam-service NAME`, `--pam-confdir DIR` (testing aid using `pam_start_confdir`), `-d/--debug`, `-h/--help`, `-v/--version`, plus developer flags `--preview PATH [--preview-size WxH] [--preview-scale N] [--preview-state STATE]` for offscreen PNG rendering without Wayland/PAM. Unknown/invalid args exit 2. | Minimal flags only; swaylock config-file compatibility. | Covers current swaylock-blur workflow and gives a fast visual test path plus end-to-end PAM unlock tests with a temp `pam_permit` service; no TOML/swaylock-config emulation. |
| D14 | Event loop: single-threaded poll over Wayland display fd + PAM result pipe + timeout to next clock tick/redraw; flush outgoing Wayland requests before poll; nonblocking reads; double-buffer per lock surface with `wl_buffer.release` flow control; redraw only on state change/auth result/output change/clock tick (next minute boundary, or every second if time format contains `%S`). | libwayland event loop; threads per surface; fixed tick. | Minimal, deterministic, idle-friendly; no locks on UI state; matches i3status-zig popup-loop experience. |
| D15 | Multi-output: one lock surface per `wl_output`, identical centered UI on each (shared password/status state), shared keyboard events; wl_output scale → `wl_surface.set_buffer_scale` + scaled Cairo buffer; hotplug add/remove during lock; output removed destroys its lock surface. | Primary-output only; mirror via single surface. | `ext-session-lock-v1` expects surfaces for advertised outputs; cheap to support from the start; single output today. |
| D16 | Nix: `flake.nix` with `nixpkgs` pinned to the same rev as the sibling projects; `packages.default` via `zigStdenv.mkDerivation` + `zig.hook` + `pkg-config`, `buildInputs` pango/cairo/glib/libxkbcommon/pam, `-Doptimize=ReleaseSafe`, tests in check phase; `devShells.default` with zig/pkg-config/libs + wayland-protocols; `nixosModules.default` exposing `programs.zwaylocky.{enable,package}` and defining `security.pam.services.zwaylocky = {}`. `build.zig` keeps pkg-config + `/nix/store` fallback discovery for plain `zig build`. | Separate packaging repo; home-manager module. | Matches existing projects; NixOS classic `/etc/nixos` setup (no home-manager); PAM service is the only OS integration needed. |
| D17 | Testing and visual verification (a first-class phase): `zig build test --summary all`, `zig test tools/zig_probe.zig`, `zig fmt --check`; offscreen `--preview` PNG harness rendering a state/size/config matrix; automated pixel/layout checks; **every UI milestone renders PNGs and the developer opens/inspects them**; nested-sway live lock + external screenshot (`grim`) inspected visually; final M4 visual sign-off reviewing screenshots with the user; real-session smoke test with the user only after nested tests pass; `nix build .` at release checkpoints. | Tests only, no screenshots; snapshot goldens only. | User explicitly asked for a testing phase that checks output and prints the screen to see it works and looks right; preview PNGs make UI review fast and reproducible, nested sway proves the real Wayland path, inspection catches typography/alignment issues tests cannot. |

## Architecture

Implemented layout (all modules below exist and are unit-tested):

```
src/main.zig        entry point: CLI parsing, config loading, signals, daemonize/ready-fd, event loop
src/config.zig      ZON config + defaults: theme palette, font, logo, UI toggles, clock formats,
                    background image/scaling/dim, pam service, panel width
src/ui.zig          pure UI state + layout: password buffer editing (UTF-8), attempts/error/caps/
                    layout flags, clock formatting + tick scheduling, cell-grid panel geometry,
                    simulated preview states (unit-tested, no Wayland/Cairo)
src/render.zig      Cairo/Pango renderer: full-screen background, ly panel, box frame, logo,
                    clock/date, user@host, password bullets+cursor, status lines, footer;
                    offscreen preview PNG output
src/background.zig  PNG loading via Cairo + fill/fit/stretch/center scaling + dim overlay math
src/wayland.zig     raw Wayland client: display/registry, wl_compositor, wl_shm, wl_seat/keyboard/
                    pointer, wl_output, ext_session_lock_manager_v1/lock/lock_surface,
                    wl_display sync; wire marshal/unmarshal + object map
src/lock.zig        lock state machine: bind globals, per-output lock surfaces, configure/ack,
                    shm buffers + release flow control, locked/finished, output hotplug,
                    unlock_and_destroy + sync, redraw dispatch
src/pam.zig         libpam extern wrapper, conversation callback, auth worker thread + result pipe
src/xkb.zig         xkbcommon wrapper: compositor keymap, state/modifiers, UTF-8 text, keysyms,
                    Caps Lock state, active layout name
build.zig(+.zon)    build, pkg-config + /nix/store lib discovery, `zig build test`
flake.nix(.lock)    package (zigStdenv + zig.hook, ReleaseSafe), devShell, NixOS module
contrib/zwaylocky-blur  wrapper replacing swaylock-blur (pgrep guard, grim + magick + zwaylocky -f)
tools/zig_probe.zig    hermetic Zig 0.17 API probe (`zig test tools/zig_probe.zig`)
tools/visual_check.sh  render the 15-image preview matrix and run pixel/layout checks
tools/nested_check.sh  safe nested-sway live lock check (ready-fd, denial, screenshot)
tools/nested-sway.config  minimal sway config for nested tests
contrib/zwaylocky-blur  drop-in replacement for swaylock-blur (grim + magick + zwaylocky -f)
doc/                plan, milestones, protocols, zig-0.17, README, preview.png
```

Keep the file layout in the plan; if a decision changes it, update `doc/plan.md` first.

### Data flow

```
sway compositor ──wl_display fd──▶ zwaylocky
   ▲                                  │
   │ lock.get_lock_surface(output)    │ wl_surface attach/commit (ARGB8888 wl_shm)
   │ configure/ack_configure          │
   │ locked / finished                ▼
   │                            ┌────────────┐   redraw    ┌──────────────┐
   └────────────────────────────│  lock.zig  │◀────────────│ render.zig   │
                                │ event loop │             │ (Cairo/Pango)│
                                └─────┬──────┘             └──────────────┘
                                      │ key events                 ▲
                                      ▼                            │ state
                                ┌────────────┐   edit/state  ┌────────────┐
                                │ xkb.zig    │──────────────▶│  ui.zig    │
                                └────────────┘               └────────────┘
                                      │ Enter
                                      ▼
                                ┌────────────┐  pipe wake   ┌────────────┐
                                │  pam.zig   │──────────────▶│  main loop │
                                │ worker th. │  success/err  └────────────┘
                                └────────────┘
```

### Event loop

* Parse CLI + load config (defaults + ZON + CLI overrides). On `-f`, create a status pipe and
  fork before touching Wayland or spawning threads; the child locks, the parent blocks reading
  one status byte and exits 0 only on "locked", non-zero on failure/EOF. In the child (and
  without `-f`): `setsid` when daemonized; connect `$WAYLAND_DISPLAY`; bind registry globals
  (`wl_compositor`, `wl_shm`, `wl_seat`, all `wl_output`s, `ext_session_lock_manager_v1`);
  roundtrip until outputs are known.
* Call `ext_session_lock_manager_v1.lock`; immediately create a `wl_surface` +
  `get_lock_surface` for every output. Wait for each first `configure`; ack it; allocate
  wl_shm buffer at configured logical size × integer output scale; render the initial UI
  (background + panel) and attach/commit. Do not commit before ack; do not attach a null
  buffer.
* When `ext_session_lock_v1.locked` arrives: write `\n` to `--ready-fd` if set; signal the
  daemonize parent (exit 0 there); mark locked. If `finished` arrives before `locked`: destroy
  and exit non-zero with an "already locked or denied" message.
* Poll loop: prepare outgoing flush; poll display fd (POLLIN) + PAM result pipe + timeout to
  the next clock tick / repeat; drain display input nonblocking and dispatch; drain auth pipe;
  update timers; render any dirty surfaces whose buffer is free; commit.
* Keys: xkbcommon translates the compositor keymap; ui.zig updates the password buffer;
  redraw every surface. Enter with non-empty buffer while idle: move password into a zeroed
  worker buffer, clear the visible field, set state `checking`, spawn the PAM worker; disable
  input during the attempt. Worker returns PAM status over the pipe; main thread zeroes the
  password copy; on success `unlock_and_destroy` + `wl_display.sync` roundtrip, destroy
  surfaces and exit 0; on failure increment attempts, set error text, re-enable input, redraw.
* `finished` after `locked`: `unlock_and_destroy`, sync, clean exit.
* Signals: ignore SIGPIPE; while unlocked/not-yet-locked, TERM/INT/HUP clean up and exit
  non-zero; once locked, ignore TERM/INT/HUP so the session is never stranded by a stray
  signal.

### ly-inspired panel layout

Default on 1920×1080, output scale 1, `JetBrainsMono Nerd Font 14`:

```
              ╔══════════════════════════════════════════════════╗
              ║                                                  ║
              ║        ███████╗██╗    ██╗ █████╗ ██╗   ██╗         ║
              ║        ╚══███╔╝██║    ██║██╔══██╗╚██╗ ██╔╝         ║
              ║          ███╔╝ ██║ █╗ ██║███████║ ╚████╔╝          ║
              ║         ███╔╝  ██║███╗██║██╔══██║  ╚██╔╝           ║
              ║        ███████╗╚███╔███╔╝██║  ██║   ██║            ║
              ║        ╚══════╝ ╚══╝╚══╝ ╚═╝  ╚═╝   ╚═╝            ║
              ║                  (full "zwaylocky" block logo)    ║
              ║                                                  ║
              ║                  14:32  Tue 23/12                ║
              ║                                                  ║
              ║                 acrae@nixos                      ║
              ║                                                  ║
              ║   Password: •••••••••█                           ║
              ║   Authentication failed — attempt 2              ║
              ║   Caps Lock is on                                ║
              ║                                                  ║
              ║   Enter unlock   Esc clear           PT          ║
              ╚══════════════════════════════════════════════════╝
```

* Panel centered horizontally and vertically on every output; width auto-sized to the widest
  row (logo lines, password field, hints) + padding, or `panel_width` in cells; double-line
  box frame drawn with hard-edged Cairo rectangles aligned to the monospace cell grid (crisp,
  font-independent); content laid out in cells using Pango font metrics (digit advance, line
  height). No rounded corners/shadows (matches hard-edged i3status-zig popups and ly's TUI).
* Logo: configurable `logo = &.{ "...", ... }` block ASCII-art lines; default spells
  `zwaylocky`; `show_logo = false` or `logo = &.{}` hides it. Text is rendered by Pango with
  the configured monospace font.
* Clock/date: time large/emphasized, date below; configurable `time_format` (default
  `%H:%M`) and `date_format` (default `%a %d/%m`, matching the bar's `%R`-style date);
  rendered with libc `strftime` (locale/timezone from the environment); tick on the next
  minute boundary (or every second when the format contains `%S`).
* User/host: `username@hostname` from `USER`/`LOGNAME` and `/proc/sys/kernel/hostname`.
* Password: `Password: ` label + one `•` per input codepoint + filled block cursor; hidden
  when empty (cursor only). Field uses surface0 background strip.
* Status area: error line (`Authentication failed — attempt N`, mapped PAM errors like
  `Too many attempts`, `Authentication service unavailable`) shown after failures; `Checking…`
  while PAM runs; `Caps Lock is on` warning whenever the xkb Lock modifier is active; layout
  indicator shows the active keymap layout name (e.g. `Portuguese`, `English (US)`) in the
  footer. Inactive lines reserve no space (panel recenters cleanly).
* Footer hints: `Enter unlock · Esc clear` in muted color + layout indicator right-aligned.
* Preview states (`--preview-state`): `idle`, `typing`, `checking`, `failed`, `caps`,
  `minimal`, so every visual state can be rendered and inspected without PAM/Wayland.

### Security model

* `ext-session-lock-v1` is the only lock mechanism; the compositor blanks all outputs before
  `locked` and keeps the session locked if zwaylocky dies (possibly permanently). Therefore:
  keep the event loop allocation-error/panic-free after locking, run the full nested-sway
  tests before any real-session lock, ignore termination signals while locked, ignore SIGPIPE,
  and never exit on failed redraws (log, keep surfaces up).
* No logging of passwords or PAM responses; password buffers are fixed-size, zeroed with
  volatile writes when cleared/submitted/failed/exited; only one auth attempt at a time;
  visible password field cleared immediately on submit; PAM worker gets a copy that it zeroes
  after `pam_end`. Consider `prctl(PR_SET_DUMPABLE, 0)` in M3 (no core dumps of the password
  buffer).
* PAM runs on a worker thread; the UI never blocks on `pam_authenticate` (which may sleep or
  talk to remote modules). The PAM conversation answers only echo-off/echo-on prompts and
  never prints or stores prompt text.
* Lock denial (`finished` before `locked`) is reported as an error; the wrapper's `pgrep`
  guard avoids screenshotting while locked.
* Wayland protocol errors / display EOF: log and exit; the compositor keeps the session
  locked. `unlock_and_destroy` is always followed by a sync roundtrip so the unlock request is
  processed before the client disappears.

## Testing and visual verification

The user explicitly asked for a testing phase that tests the code, checks the output, and
prints the screen so we can see it works and looks correct. This is a first-class deliverable,
not an afterthought. Status: unit tests, preview matrix (`tools/visual_check.sh`), visual
inspection of all states/sizes/configs/wallpapers, and live nested-sway lock/wrong-password/
denial/daemonize/unlock tests (`tools/nested_check.sh` + manual `wtype`) are implemented and
passing; only the real-session acceptance in M5 remains for the user to confirm.

### 1. Automated tests (every milestone)

* `zig build test --summary all` — unit tests with `std.testing.allocator`:
  * config: ZON defaults, overrides, toggles, invalid config diagnostics, palette parsing,
    CLI precedence;
  * ui: password buffer append/UTF-8 codepoint backspace/clear/word-delete/max length, bullet
    count, attempts/error transitions, caps/layout flags, clock formatting + next-tick
    scheduling, tick formatting, panel cell-grid geometry (centering, auto width, padding,
    panel_width override), preview-state setup;
  * background: fill/fit/stretch/center rectangles and dim math for several sizes/aspect
    ratios;
  * keys: mapping of keysyms/utf8/modifiers to edit actions (with fixed xkb results or a
    small test hook), caps-lock detection, layout-name formatting;
  * wayland wire: message header encoding (object id/opcode/size), string padding, registry
    bind payloads, ext-session-lock request/event layouts, wl_shm buffer parameters;
  * pam: conversation response construction for echo-off/echo-on/info/error, return-code to
    user-message mapping, zeroing helpers (no real PAM in unit tests);
  * render sanity in unit tests where possible (e.g. layout rectangles, color conversion).
* `zig test tools/zig_probe.zig` — shared hermetic Zig 0.17 API probe (extended in M1–M3 with
  verified APIs: fork/pipe/poll, memfd/shm, PAM link probe, xkbcommon, Cairo PNG).
* `zig fmt --check src build.zig tools` before every commit.

### 2. Offscreen screen rendering + pixel checks (`--preview`)

* `zwaylocky --preview PATH [--preview-size WxH] [--preview-scale N] [--preview-state STATE]`
  renders the exact same Cairo/Pango UI used live, without Wayland or PAM, to a PNG.
* `tools/visual_check.sh` renders the matrix into `zig-out/preview/`:
  * 1920×1080@1x: `idle`, `typing`, `checking`, `failed`, `caps`, `minimal` (no logo), and an
    image-background fill case (generated test PNG);
  * 1280×720@2x (2560×1440 buffer) and 800×600@1x small-screen cases;
  * config variants: alternate palette/font, logo disabled, all toggles enabled.
* Automated pixel/layout checks (in Zig tests and/or the script): PNG signature and exact
  dimensions, corner pixel equals theme background (or image), non-background bounding box is
  the panel and is centered ±1px, center pixel inside the panel, failed state contains
  error-color pixels, caps state contains warning-color pixels, `checking`/`failed` strings
  alter the panel height, no all-blank or clipped rows, image case corners differ from solid
  case. These catch regressions cheaply.
* **Visual inspection (required)**: open the PNGs (image viewer or the coding agent's image
  read capability), actually look at typography, logo alignment, box frame, spacing,
  contrast, centering and each state; fix issues and re-render. Record the inspected preview
  as `doc/preview.png` for the README (done; the first Pango block-glyph render was replaced
  with crisp Cairo block squares after visual review, and width-aware logo scaling was added
  after the 800x600 preview showed clipping). A green test suite without visual inspection
  does not count as done.

### 3. Live nested-sway testing (M1–M4)

* Run a nested sway inside the current session (`sway -c tools/nested-sway.config`, e.g. a
  windowed nested compositor; use a private `XDG_RUNTIME_DIR`/`WAYLAND_DISPLAY` if needed) so
  mistakes cannot lock the real session.
* Launch `zwaylocky --pam-service swaylock` (or the installed `zwaylocky` service later)
  inside it; verify `--ready-fd` writes only after `locked`, the nested output is blanked and
  the panel appears; take a real screenshot — `grim` inside the nested session, or from the
  host and crop the nested window with `magick` — and **open/inspect the screenshot**. Repeat
  for: empty field, typing bullets/cursor, Caps Lock on, wrong password → error + attempt
  count, checking state, correct password → unlock, second instance → denied (`finished`),
  image background `-i` fill, output resize/scale.
* Verify the nested compositor keeps the session locked when the client is killed (protocol
  behaviour) and that nested sway teardown recovers; never kill a lock client in the real
  session.
* Verify no `std.log`/stderr output contains password material.

### 4. Real-session acceptance (M5, with the user present)

* After the NixOS module (or `--pam-service swaylock`) is set up, test on the real sway session
  only once nested tests and previews pass and with the user ready: `Super+Escape` wrapper
  locks, typing unlocks, wrong password shows error, suspend/resume, `swayidle` 3600 s chain
  locks and powers off only after `locked`, `before-sleep` works, second invocation while
  locked is rejected without grim hanging, `--ready-fd` ordering, and output power-off/on.
* Real-session visual check: the panel is crisp at the actual 1920×1080 output; capture where
  possible in nested runs, and inspect the final preview PNGs with the user for sign-off
  before tagging v0.1.0.

### 5. Release checkpoints

* `nix build .` (ReleaseSafe) at M0/M5 and when packaging changes; `nix develop -c zig build
  test`; `nix flake check` if applicable. Nix builds from the git tree, so commit new files
  first.

## Risks and mitigations

| Risk | Mitigation |
|---|---|
| Client crash/panic while locked leaves the session locked (protocol: compositor must not unlock) | Keep the locked loop panic-free (bounded buffers, error handling instead of `try` aborts in event handlers), ignore signals while locked, test thoroughly in nested sway first, document recovery (switch VT / restart compositor). |
| Lock-screen race with suspend/power-off (`swayidle ... && swaymsg "output * power off"`) | `-f` parent exits only after `locked`; `--ready-fd` written on `locked`; documented ordering matches swaylock `-f`. |
| `swaylock-blur` wrapper hangs when already locked/output off | `zwaylocky-blur` keeps the `pgrep -x zwaylocky` guard; ext-session-lock `finished` path exits non-zero immediately; never run grim after lock confirmed. |
| Stray SIGTERM/SIGPIPE/kill while locked | Ignore TERM/INT/HUP while locked; ignore SIGPIPE globally; only unlock via PAM success or compositor `finished`. |
| PAM service missing / slow / blocking | Pre-check `/etc/pam.d/<service>` (friendly message pointing to `--pam-service swaylock` or the NixOS module); auth on worker thread with pipe; UI shows `Checking…`; only `pam_authenticate`. |
| Password leakage | Zeroed fixed buffers (volatile), copy only for the duration of one worker attempt, no logs, consider `PR_SET_DUMPABLE=0`; cleared field on submit. |
| Font missing or non-monospace breaks ASCII logo/box alignment | Frame drawn as Cairo rectangles on a font-metric cell grid; Pango family fallback; document monospace requirement; preview matrix with alternate font; config font override. |
| Wayland protocol errors (commit before ack, null buffer, dimension mismatch, duplicate output) | Follow `doc/protocols.md` from the XML; state machine tests for configure/ack/buffer sizing; nested-sway live tests in M1 before PAM work. |
| Output hotplug/scale changes during lock | Registry global add/remove handling and mode/scale change reconfiguration; integer scale only, documented; verified in nested sway M4. |
| Keymap/layout variations; Caps Lock; layout indicator labels | Use compositor keymap with xkbcommon (layout/modifiers respected); special keys via keysyms not layout-dependent bytes; layout name from keymap, no hardcoded mapping table; show layout indicator; tests with fake keymap states. |
| Image load/scale failure | Cairo PNG error status → log once and fall back to solid theme background; scaling math unit-tested; wrapper removes corrupt temp image. |
| Visual regressions undetected by tests | Dedicated M4 visual phase; `--preview` matrix + pixel checks; real screenshots inspected via image viewer/agent; final preview committed to README; user sign-off. |
| Nested-sway screenshots unavailable or capture locked screen fails | Preview PNG renders the same renderer offscreen (always available); host `grim` + crop of the nested window as fallback; live functional checks still run. |
| Locking yourself out during development | Only test in nested sway until M5; never run unreviewed lock builds in the real session; kill nested compositor (not real) to recover. |
| Fixed pixel sizing across DPI/scale | Render in logical units with Cairo scale factor; buffer scale from wl_output; preview matrix at 1x/2x/small; clamp/pad panel if it exceeds output (M4). |

## Future ideas (post-v1)

Fingerprint/face PAM modules, touch/pointer unlock affordances, fractional scaling
(`wp_fractional_scale_v1`), Compose/IME support, optional animated cursor/clock, built-in
screenshot blur via wlr-screencopy, swaylock-style per-output images/wallpapers.
