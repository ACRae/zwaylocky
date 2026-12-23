# AGENTS.md

Instructions for anyone (human or AI) working in this repository.

## Purpose

**zwaylocky** is a ly-inspired Wayland screen locker for **sway**, written in Zig 0.17. It
replaces the `swaylock` + `swaylock-blur` setup on this NixOS + sway machine with a centered,
hard-edged TUI panel over a solid Catppuccin Mocha background or optional blurred PNG:
big block-ASCII clock (Cairo squares), date, `< action >` selector (unlock, suspend, shutdown,
logout, reboot), fixed `login : user@host`, a `password :` row shown only in unlock mode,
bottom row with status messages left (Caps Lock/checking/errors/action status) and the
keyboard-layout indicator right, vertically centered on one line (no key hints). It locks via
`ext-session-lock-v1` and authenticates via PAM on a worker thread.

The North Star:

* **Secure**: `ext-session-lock-v1` only (no layer-shell fallback); compositor guarantees
  the session stays locked if the client dies; never unlock without PAM success; zero
  password memory; never log secrets.
* **Looks like ly, natively on Wayland**: centered single-line box; `font`/`font_size`
  (default 11 pt) for body text; `ui.uppercase` toggles
  Title Case vs lowercase for labels/actions/statuses/layout; big block-ASCII clock
  drawn as Cairo squares (same style as the old zwaylocky logo), everything else Pango text
  rendered directly on the Wayland surface; `< action >` selector (same commands as the
  existing power-menu); fixed login row; password only on unlock; footer hints + layout
  indicator; Catppuccin Mocha palette; crisp at integer output scales; toggles/sizes
  configurable in ZON.
* **Drop-in for the existing lock workflow**: solid `#1e1e2e` default, optional PNG image
  (`-i`, `-s`, dim), `-f/--daemonize` + `--ready-fd` that return only after `locked` so
  `swayidle ... 'zwaylocky-blur && swaymsg "output * power off"'` and `before-sleep` stay
  safe; `contrib/zwaylocky-blur` keeps the grim + magick blur + already-locked guard.
* **Fast and small**: Zig core, no third-party Zig dependencies; only system
  Pango/Cairo/GLib, libxkbcommon and libpam linked via extern declarations (same discovery
  approach as i3status-zig).
* **NixOS first-class**: flake package (ReleaseSafe), devShell, NixOS module
  (`programs.zwaylocky.enable` installs the package and defines the `zwaylocky` PAM service).
* **Verified by eye**: every UI milestone renders offscreen PNG previews and live
  nested-sway screenshots that are actually opened and inspected — not just unit tests.
  M4 is a dedicated visual verification and polish phase.

Non-goals v1: X11/i3/other compositors, layer-shell fallback locking, GTK/libwayland,
fingerprint/face auth, user switching, built-in screenshot/blur capture, fractional scaling,
IME/Compose, animations, themes/asset files. See `doc/plan.md` for the full list.

## Read first

* `doc/plan.md` — vision, goals, environment survey, decisions D1–D17, architecture, event
  loop, panel layout, security, testing and visual verification, risks.
* `doc/milestones.md` — roadmap M0–M5, deliverables and acceptance checks. **Current state:
  M0–M5 done; v0.1.0 released at https://github.com/ACRae/zwaylocky (real-session acceptance to
  be confirmed after NixOS install).**
* `doc/protocols.md` — verified `ext-session-lock-v1`, Wayland core, PAM, xkbcommon,
  Cairo/Pango and sway/NixOS facts, plus items to verify live.
* `doc/zig-0.17.md` — verified Zig 0.17 patterns, traps, build conventions (shared with
  i3status-zig/zingthingtray).

## Repository layout

All modules below exist and are unit-tested (M0–M4 done, M5 implemented):

```
src/main.zig        entry point, CLI parsing, config loading, preview, daemonize/ready-fd, PAM pre-check
src/config.zig      ZON config + defaults/validation: theme palette, font + font_size, UI toggles
                    (including uppercase), clock/date formats, background image/scaling/dim,
                    pam service/confdir, panel/selector width
src/ui.zig          pure UI state: password editing, action selector cycling/confirm, attempts/
                    error/caps/action status, clock formatting + tick scheduling, row model,
                    preview states
src/render.zig      Cairo/Pango renderer: background (solid/PNG+dim), single-line panel, block-
                    ASCII clock (Cairo squares), date, < action > selector, fixed login, unlock-
                    only password bullets+cursor, bottom status/layout row, preview PNG
src/background.zig  PNG scaling math (fill/fit/stretch/center) + dim alpha
src/wayland.zig     raw Wayland client: display/registry, wl_compositor, wl_shm, wl_seat/keyboard/
                    pointer, wl_output, ext_session_lock_manager_v1/lock/lock_surface, sync
src/lock.zig        lock state machine: per-output lock surfaces, configure/ack, shm buffers,
                    locked/finished, hotplug, unlock_and_destroy + sync, PAM worker poll loop,
                    action execution (systemctl/swaymsg), signal policy, daemon status
src/pam.zig         libpam extern wrapper, conversation callback, message mapping, job buffers,
                    detached auth worker + result pipe (`pam_start_confdir` for --pam-confdir)
src/xkb.zig         xkbcommon wrapper: keymap, state/modifiers, UTF-8 text, keysyms, Caps Lock,
                    active layout name
build.zig(+.zon)    build, pkg-config + /nix/store lib discovery, `zig build test`
flake.nix(.lock)    package (zigStdenv + zig.hook, ReleaseSafe), devShell, NixOS module
contrib/zwaylocky-blur  drop-in replacement for swaylock-blur (grim + magick + zwaylocky -f)
tools/zig_probe.zig    hermetic Zig 0.17 API probe (`zig test tools/zig_probe.zig`)
tools/visual_check.sh  render the 18-image preview matrix + ImageMagick pixel/layout checks
tools/nested_check.sh  safe nested-sway live lock check (ready-fd, denial, host screenshot)
tools/nested-sway.config  minimal sway config for nested tests
doc/                plan, milestones, protocols, zig-0.17, README, preview.png
```

## Commands

Requires Zig 0.17.1 plus system Pango/Cairo development libraries (PangoCairo, Pango, Cairo,
GObject, GLib), libxkbcommon and libpam. The flake devShell includes `zig`, `pkg-config`,
`pango`, `cairo`, `glib`, `libxkbcommon`, `pam`, `wayland-protocols`; plain `zig build` on this
NixOS machine falls back to discovering the 64-bit Nix store libs when `pkg-config` is not on
PATH (as i3status-zig does).

```sh
zig build                          # Debug build -> zig-out/bin/zwaylocky (development loop)
zig build run -- --version         # build and run
zig build test --summary all       # 31 unit tests (use --summary all to see counts)
zig test tools/zig_probe.zig       # verify Zig 0.17 std APIs used by the project
zig fmt --check src build.zig tools # must pass before committing

# Visual verification: renders zig-out/preview/*.png (18 images) + pixel/layout checks
./tools/visual_check.sh
# Safe live nested-sway test: lock, ready-fd, second-instance denial, host screenshot
./tools/nested_check.sh
# Render one preview by hand:
zig-out/bin/zwaylocky --preview out.png --preview-state unlock --preview-size 1920x1080
# states: unlock | typing | checking | failed | caps | suspend | shutdown | logout | reboot | minimal
```

`--pam-confdir DIR` (testing aid, `pam_start_confdir`) lets nested tests use a temporary PAM
service with `pam_permit.so` to verify the unlock path without knowing the user's password;
`--pam-service swaylock` works on this machine because `programs.sway` defines it. Config
theme key for the error color is `error_color` (Zig keyword `error` cannot be a field name).

Use `zig build` (Debug) for everything during development (fast self-hosted backend); do
**not** run `nix build .` or release-mode builds in the normal loop. `nix build .` is a
release checkpoint only (M0, M5, packaging changes) and builds from the git tree: `git add`
new files before running it. `nix develop` provides pkg-config + all dev libraries.

Git / GitHub:

```sh
git status -sb
git log --oneline
```

Remote: `origin` = https://github.com/ACRae/zwaylocky (branch `master`, tag `v0.1.0`). If plain
`git push` fails with a stale nix-store `gh` credential helper, push for that command only:

```sh
git -c credential.helper= -c 'credential.https://github.com.helper=!gh auth git-credential' push
```

## Testing and visual verification (required)

The project has a first-class testing + visual phase (details in `doc/plan.md`):

* **Unit tests**: `zig build test --summary all` covers config/ZON, ui/password editing/
  layout/clock, background scaling math, key mapping, Wayland wire encoding, PAM conversation
  and message mapping. Use `std.testing.io` and `std.testing.allocator` in tests.
* **Offscreen preview**: `zwaylocky --preview PATH [--preview-size WxH] [--preview-scale N]
  [--preview-state idle|typing|checking|failed|caps|minimal]` renders the exact same
  Cairo/Pango UI to a PNG without Wayland or PAM. `tools/visual_check.sh` renders the matrix
  into `zig-out/preview/` and runs pixel/layout checks.
* **Actually look at it**: every UI change/milestone must render preview PNGs and open/
  inspect them (image viewer, or the agent's image-reading tool). Check typography, block-
  ASCII clock alignment, frame, spacing, contrast, centering, clipping and each state (all
  actions + unlock/typing/checking/failed/caps). A green test suite alone is not done.
  `doc/preview.png` is committed for the README; visual review drove the mockup redesign
  (block-ASCII clock, date, `< action >` selector, fixed login, unlock-only password, footer
  hints/layout) and spacing fixes. Show screenshots to the user for final look sign-off.
* **Live nested-sway tests**: `./tools/nested_check.sh` (or manual nested sway) locks a
  nested session and captures a real host screenshot into `zig-out/live/nested-lock.png`;
  inspect it and compare against `--preview`. Verified in nested sway: locked surface,
  ready-fd ordering, `-f` parent exit, second-instance denial, SIGTERM ignored while locked,
  wrong password error via `wtype`, Esc clear, Left/Right action cycling (password row hides
  on non-unlock actions), safe logout action (`swaymsg exit` exits only the nested sway),
  `pam_permit` confdir unlock + clean exit. Never press Enter on suspend/shutdown/reboot in a
  live session unless you intend to suspend/power off/reboot it.
* **Never manage test lockers with global `pgrep`/`pkill`.** A previous test matched the real
  session's zwaylocky with `pgrep -n -x zwaylocky` and killed it while locked, leaving the
  session in sway's permanent blank/red lock fallback. `tools/nested_check.sh` now only kills
  the nested sway PID it started itself. Record PIDs explicitly (e.g. write `$$` before
  `exec zwaylocky` in a nested exec script) and never target the real session from a test.
* **Keymap fd gotcha**: compositor keymap memfds are at EOF; load with `mmap`, not `read()`
  (see `doc/zig-0.17.md` `Keymap fd is at EOF`). A dead keymap makes the lock screen ignore
  all keys while staying locked.
* **Real session only in M5**, with the user present, after nested tests and previews pass.
  Never kill a locked client on the real session; remember `ext-session-lock-v1` keeps the
  session locked if the client dies. Recovery: switch VT / restart the compositor. Real
  session acceptance (Super+Escape, right-password unlock, swayidle power-off chain,
  before-sleep) is still pending user confirmation.
* Test with `--pam-service swaylock` (exists on this machine via `programs.sway`) until
  `zwaylocky` PAM service is enabled through the NixOS module. `--pam-confdir DIR` is only a
  testing aid; the default PAM directory remains `/etc/pam.d`.

## Security rules

* `ext-session-lock-v1` only; never layer-shell fallback. Create lock surfaces for all
  outputs immediately, ack first `configure` before committing, never commit a null buffer,
  unlock only via `unlock_and_destroy` followed by `wl_display.sync`.
* Ignore SIGPIPE always; ignore SIGTERM/SIGINT/SIGHUP while locked (exiting leaves the session
  locked). Before `locked`, clean up with `destroy` (not unlock) and exit non-zero.
* Passwords in fixed 256-byte buffers, zeroed with volatile writes after submit/failure/exit;
  worker gets a copy that it zeroes after `pam_end`; no password/PAM response logging; consider
  `prctl(PR_SET_DUMPABLE, 0)`. Keep the post-lock event path panic/abort-free.

## Zig 0.17 rules (important)

Zig 0.16/0.17 moved I/O into `std.Io` and changed many APIs. **Do not write Zig from memory**
for I/O, allocation, containers, formatting, threads, processes or `build.zig`. Authority
order: installed std source (`zig env` → `.std_dir`) → probe with `zig test` →
`doc/zig-0.17.md` → release notes/guides → memory. Highlights:

* Entry point `pub fn main(init: std.process.Init) !void`; pass `init.io`; `init.gpa`
  (leak-checked), `init.arena`, `init.environ_map.get("NAME")`.
* Stdout `std.Io.File.stdout().writerStreaming(io, &buf)`; take `&fw.interface`; flush.
* Sockets `std.Io.net.UnixAddress.init(path).connect(io)` → `Stream`;
  `stream.reader/writer(io, &buf)`; `stream.socket.handle` for `std.posix.poll`; `stream.read` takes `[][]u8`.
* `std.Io.Mutex` (`lockUncancelable(io)`/`unlock(io)`), `io.sleep`, `Io.Clock`, `Io.Duration`.
* Processes `std.process.spawn(io, .{...})`, `child.wait(io)`; resolve executables before
  spawning (missing executable leaks a zombie).
* `std.zon.parse.fromSlice`, `std.json.parseFromSlice`, `std.json.Stringify`; `std.mem.print`;
  `gpa.print`/`dupeSentinel`; `ArrayList(T) = .empty` with allocator per call.
* `optimize` tags lowercase (`.debug`, `.safe`, `.fast`, `.small`); `run_cmd.addPassthruArgs()`;
  `b.addTest(.{ .root_module = exe.root_module })`.
* `align` is a keyword; `@intFromEnum`/`@enumFromInt` → `@backingInt`/`@fromBackingInt`;
  `zig fmt` rejects old `**` repetition and `errdefer |err|`; braces for unicode escapes
  `"\u{f026}"`; no `///` doc comment before `test`; `pam`/`xkb`/`cairo`/`pango` externs have no
  C header imports (declare `extern "c" fn` in Zig).
* See `doc/zig-0.17.md` for the full verified list, traps, and build/library discovery notes.

## Nix / flake notes

* `flake.nix` and `build.zig.zon` both carry `version` (currently `0.1.0`); when cutting a
  release, bump both, update `CHANGELOG.md`, commit, run `nix build .`, and tag. v0.1.0 is
  released (tag + GitHub release); real-session acceptance is confirmed by the user after
  installing from the flake/tag.
* `flake.lock` is pinned to the same nixpkgs rev as i3status-zig/zingthingtray; keep it in
  sync unless intentionally updating (test the devShell afterwards).
* The NixOS module defines `programs.zwaylocky.{enable,package}` and
  `security.pam.services.zwaylocky = { }` (standard `pam_unix` rules, like programs.sway's
  `pam.swaylock`). On this machine sway/swayidle config lives in `~/.config/sway/config`,
  system modules in `/etc/nixos/modules/`; changing those is an M5 step done with the user.
* `build.zig.zon` `.paths` must list newly packaged files/directories (e.g. `contrib` in M5)
  or Nix/zig package hashes will miss them.
