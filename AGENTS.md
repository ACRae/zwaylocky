# AGENTS.md

Instructions for anyone (human or AI) working in this repository.

## Purpose

**zwaylocky** is a ly-inspired Wayland screen locker for **sway**, written in Zig 0.17. It
replaces the `swaylock` + `swaylock-blur` setup on this NixOS + sway machine with a centered,
hard-edged TUI panel (box frame, block ASCII-art logo, clock/date, `user@host`, masked
password field, status lines, key hints) over a solid Catppuccin Mocha background or an
optional blurred PNG wallpaper. It locks via `ext-session-lock-v1` and authenticates via PAM
on a worker thread.

The North Star:

* **Secure**: `ext-session-lock-v1` only (no layer-shell fallback); compositor guarantees
  the session stays locked if the client dies; never unlock without PAM success; zero
  password memory; never log secrets.
* **Looks like ly, natively on Wayland**: centered monospace cell-grid TUI panel with
  hard-edged Cairo rectangles + Pango text; Catppuccin Mocha palette; crisp at integer
  output scales; every element configurable in ZON.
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
  M0 done; M1–M5 planned.**
* `doc/protocols.md` — verified `ext-session-lock-v1`, Wayland core, PAM, xkbcommon,
  Cairo/Pango and sway/NixOS facts, plus items to verify live.
* `doc/zig-0.17.md` — verified Zig 0.17 patterns, traps, build conventions (shared with
  i3status-zig/zingthingtray).

## Repository layout

M0 ships the scaffold; this is the target layout (the rest lands in M1–M5, keep the plan's
layout; if a decision changes it, update `doc/plan.md` first):

```
src/main.zig        entry point, CLI parsing, config loading, signals, daemonize/ready-fd, event loop
src/config.zig      ZON config + defaults: theme palette, font, logo, UI toggles, clock formats,
                    background image/scaling/dim, pam service, panel width
src/ui.zig          pure UI state + layout: password buffer editing, attempts/error/caps/layout,
                    clock formatting + tick scheduling, cell-grid panel geometry, preview states
src/render.zig      Cairo/Pango renderer: background, ly panel, box frame, logo, clock/date,
                    user@host, password bullets+cursor, status lines, footer, preview PNG
src/background.zig  PNG loading via Cairo + fill/fit/stretch/center scaling + dim math
src/wayland.zig     raw Wayland client: display/registry, wl_compositor, wl_shm, wl_seat/keyboard/
                    pointer, wl_output, ext_session_lock_manager_v1/lock/lock_surface, sync
src/lock.zig        lock state machine: per-output lock surfaces, configure/ack, shm buffers,
                    locked/finished, hotplug, unlock_and_destroy + sync, redraw dispatch
src/pam.zig         libpam extern wrapper, conversation callback, async auth worker + pipe
src/xkb.zig         xkbcommon wrapper: keymap, state/modifiers, UTF-8 text, keysyms, Caps Lock,
                    active layout name
build.zig(+.zon)    build, pkg-config + /nix/store lib discovery, `zig build test`
flake.nix(.lock)    package (zigStdenv + zig.hook, ReleaseSafe), devShell, NixOS module
contrib/zwaylocky-blur  drop-in replacement for swaylock-blur (M5)
tools/zig_probe.zig    hermetic Zig 0.17 API probe (`zig test tools/zig_probe.zig`)
tools/visual_check.sh  render preview matrix + pixel/layout checks (M2+)
tools/nested-sway.config  safe nested-sway test session (M1+)
doc/                plan, milestones, protocols, zig-0.17, README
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
zig build test --summary all       # unit tests (prints cached/ran; use --summary all to see)
zig test tools/zig_probe.zig       # verify Zig 0.17 std APIs used by the project
zig fmt --check src build.zig tools # must pass before committing
```

Use `zig build` (Debug) for everything during development (fast self-hosted backend); do
**not** run `nix build .` or release-mode builds in the normal loop. `nix build .` is a
release checkpoint only (M0, M5, packaging changes) and builds from the git tree: `git add`
new files before running it. `nix develop` provides pkg-config + all dev libraries.

Git / GitHub:

```sh
git status -sb
git log --oneline
```

No remote is configured yet. If pushing later to `ACRae/zwaylocky` and plain `git push` fails
with a stale nix-store `gh` credential helper, push for that command only:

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
  inspect them (image viewer, or the agent's image-reading tool). Check typography, ASCII
  logo alignment, double-line frame, spacing, contrast, centering, clipping and each state.
  A green test suite alone is not done. Show screenshots to the user when reviewing the look;
  M4 requires explicit user look sign-off and `doc/preview.png` for the README.
* **Live nested-sway tests**: run a nested sway (never the real session for unreviewed lock
  builds) and launch zwaylocky inside it; capture a real screenshot with `grim` (or host grim
  + `magick` crop) and inspect it; compare against `--preview`. Test unlock/error/checking/
  caps/layout/image/scale/already-locked states there first.
* **Real session only in M5**, with the user present, after nested tests and previews pass.
  Never kill a locked client on the real session; remember `ext-session-lock-v1` keeps the
  session locked if the client dies. Recovery: switch VT / restart the compositor.
* Test with `--pam-service swaylock` (exists on this machine via `programs.sway`) until
  `zwaylocky` PAM service is enabled through the NixOS module.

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

* `flake.nix` and `build.zig.zon` both carry `version`; when cutting a release, bump both,
  update `CHANGELOG.md`, commit, run `nix build .`, and tag.
* `flake.lock` is pinned to the same nixpkgs rev as i3status-zig/zingthingtray; keep it in
  sync unless intentionally updating (test the devShell afterwards).
* The NixOS module defines `programs.zwaylocky.{enable,package}` and
  `security.pam.services.zwaylocky = { }` (standard `pam_unix` rules, like programs.sway's
  `pam.swaylock`). On this machine sway/swayidle config lives in `~/.config/sway/config`,
  system modules in `/etc/nixos/modules/`; changing those is an M5 step done with the user.
* `build.zig.zon` `.paths` must list newly packaged files/directories (e.g. `contrib` in M5)
  or Nix/zig package hashes will miss them.
