# Milestones

Each milestone ends with a visible check on the developer machine (NixOS + sway), and every
UI milestone additionally ends with **inspected rendered pixels** — a preview PNG or a live
screenshot that was actually opened and reviewed (see "Testing and visual verification" in
`doc/plan.md`). A green test suite without visual inspection does not count as done.

Working rules: every std API is verified against the installed std source or a probe before it
is used; `doc/zig-0.17.md` records verified patterns; `tools/zig_probe.zig` is runnable with
`zig test tools/zig_probe.zig`; `zig fmt --check` passes on touched files before a commit.
Development uses the fast Debug path (`zig build`, `zig build test`); `nix build .` and
release-mode builds are release checkpoints only, not part of the day-to-day loop.

| Milestone | Deliverable | Acceptance check | Status |
|---|---|---|---|
| M0 | Repository, build pipeline, NixOS dev setup and docs | `zig build`, `zig build test --summary all`, `zig build run -- --version`, `zig fmt --check`, `zig test tools/zig_probe.zig`, `nix build .` succeed; git repo initialized | **done** |
| M1 | Wayland transport + `ext-session-lock-v1` lock lifecycle | Nested sway locks with solid-color lock surfaces on every output; `--ready-fd` emits only after `locked`; second instance denied via `finished`; hotplug handled; nested tests pass | **planned** |
| M2 | Cairo/Pango ly UI + keyboard input + offscreen preview | Rendered panel (logo, clock/date, user@host, password bullets+cursor, caps/layout/hints) matches preview; typing/editing works in nested sway; preview PNGs inspected | **planned** |
| M3 | Async PAM authentication + unlock | Nested sway: wrong password shows error + attempts, right password unlocks via `unlock_and_destroy`+sync; UI stays responsive; password buffers zeroed | **planned** |
| M4 | Visual verification phase + ZON config + ly polish | Preview matrix (states × sizes × scales × config variants) rendered, pixel-checked and **visually inspected**; `doc/preview.png` approved by user; image background, toggles, key repeat, hotplug/scale verified in nested sway | **planned** |
| M5 | Drop-in `swaylock-blur` replacement, packaging, v0.1.0 | Real session: `Super+Escape`, wrong/right password, swayidle chain (power-off after `locked`), before-sleep, already-locked guard; `nix build .`; README/AGENTS/CHANGELOG; tag v0.1.0 | **planned** |

## M0 — Repository, build pipeline, NixOS dev setup and docs (done)

Deliverables:

* `git init` with local identity (matching the sibling repos); MIT `LICENSE`; `.gitignore`
  (`.zig-cache/`, `zig-out/`, `result*`, `*.tmp.html`).
* Zig 0.17.1 scaffold: `build.zig` (single executable + test step, pkg-config discovery with
  `/nix/store` fallback for Pango/Cairo/GLib/xkbcommon/PAM), `build.zig.zon` (name
  `zwaylocky`, fingerprint `0xfe3bada0ff43926e`, `minimum_zig_version = "0.17.1"`, no
  dependencies), `src/main.zig` bootstrap CLI (`--help`, `--version`).
* `flake.nix`: `packages.default` via `zigStdenv.mkDerivation` + `zig.hook` + `pkg-config`,
  `buildInputs` pango/cairo/glib/libxkbcommon/pam, `-Doptimize=ReleaseSafe`/ReleaseSafe tests;
  `devShells.default` with zig, pkg-config, pango, cairo, glib, libxkbcommon, pam,
  wayland-protocols; `nixosModules.default` with `programs.zwaylocky.{enable,package}` and
  `security.pam.services.zwaylocky = {}`. `flake.lock` copied from the sibling projects (same
  nixpkgs pin).
* Docs: `doc/plan.md` (vision, goals, decisions D1–D17, architecture, testing/visual
  verification, risks), `doc/milestones.md`, `doc/protocols.md` (verified
  `ext-session-lock-v1`, Wayland core, PAM, sway/NixOS facts), `doc/zig-0.17.md` and
  `tools/zig_probe.zig` (shared from i3status-zig), `doc/README.md`, `AGENTS.md`, `README.md`,
  `CHANGELOG.md`.

Acceptance checks (2026-12-23): `zig build` (Debug, via `/nix/store` fallback since pkg-config
is not on the host PATH), `./zig-out/bin/zwaylocky --version` → `zwaylocky 0.1.0`,
`./zig-out/bin/zwaylocky --help`, `zig build test --summary all` (1/1 tests passed),
`zig fmt --check src build.zig tools`, `zig test tools/zig_probe.zig` (8/8 passed),
`nix build .` release checkpoint.

Status: done. Git repository initialized with the bootstrap commit; no remote created yet.

## M1 — Wayland transport and `ext-session-lock-v1` lock lifecycle

Deliverables:

* `src/wayland.zig`: raw Wayland wire client with object map, buffered outgoing messages and
  nonblocking incoming dispatch; registry bind/unbind; `wl_compositor`, `wl_shm`,
  `wl_seat`/`wl_keyboard`/`wl_pointer`, `wl_output` (geometry/mode/done/scale/name),
  `wl_callback` sync; `ext_session_lock_manager_v1`, `ext_session_lock_v1`,
  `ext_session_lock_surface_v1` requests/events per `doc/protocols.md`.
* `src/lock.zig`: bind globals; roundtrip for outputs; call `lock`; create a `wl_surface` +
  `get_lock_surface` for every output immediately; wait for first `configure`, `ack_configure`,
  create ARGB8888 wl_shm buffer at logical size × integer scale (memfd + mmap + shm pool),
  attach/commit; handle `locked` (write ready-fd, signal daemonize parent) and `finished`
  before/after locked; `unlock_and_destroy` + `wl_display.sync` on exit; ignore SIGPIPE and
  TERM/INT/HUP while locked; double-buffer + `wl_buffer.release` flow control; output
  hotplug add/remove.
* Minimal solid-color rendering to prove lock surfaces (real renderer lands in M2).
* `tools/nested-sway.config` + helper to run a nested sway safely; debug unlock hook (e.g.
  test-only key/timer) only until M3 replaces it with PAM.

Acceptance:

* In nested sway: `zwaylocky --ready-fd 3 3>ready.txt` locks the nested session; `ready.txt`
  contains `\n` only after `locked`; every nested output is blanked and shows the solid theme
  color; a second instance exits non-zero after `finished`; killing the first client leaves
  the nested session locked (protocol check), recovered by tearing down nested sway.
* Output hotplug (nested `swaymsg create_output` if available, or documented test) does not
  crash; scale/mode changes re-render.
* Screenshot of the nested session captured (`grim`, or host grim + crop) and inspected to
  confirm the solid lock surface covers the output.
* Unit tests for wire encoding (headers, padding, registry bind, lock requests/events);
  `zig test tools/zig_probe.zig` extended with fork/pipe/poll/memfd checks.

Status: planned.

## M2 — Cairo/Pango ly UI, keyboard input and offscreen preview

Deliverables:

* `src/config.zig`: ZON config skeleton + defaults for theme/font/logo/toggles/clock formats
  (full polish in M4); CLI `-C/--config`, `--preview*`.
* `src/ui.zig`: pure state: UTF-8 password buffer (append/backspace/clear/word delete/max 256
  bytes), attempts/error/caps/layout flags, clock formatting via libc `strftime` + tick
  scheduling, cell-grid panel geometry (auto width from widest row, centering, padding,
  `panel_width` override), preview-state simulation.
* `src/xkb.zig`: compositor keymap loading, modifiers/group updates, UTF-8 text, keysyms for
  Backspace/Return/KP_Enter/Escape, Caps Lock via `Lock` modifier, active layout name from
  `xkb_keymap_layout_get_name`.
* `src/render.zig`: Cairo/Pango renderer on a monospace cell grid: solid background, double-
  line box frame as hard-edged Cairo rectangles, block ASCII-art `zwaylocky` logo, clock/date,
  `user@host`, `Password:` + `•` bullets + block cursor, `Checking…`/error/attempt line,
  Caps Lock warning, footer key hints + layout indicator, Catppuccin Mocha palette; offscreen
  `--preview PATH [--preview-size WxH] [--preview-scale N] [--preview-state STATE]` PNG output.
* Keyboard wiring in `lock.zig`/`main.zig`: wl_keyboard keymap/key/modifiers events feed
  `xkb.zig` → `ui.zig`; every state change marks surfaces dirty and redraws.
* `tools/visual_check.sh`: renders the preview matrix, runs automated pixel/layout checks.

Acceptance:

* `zig build test --summary all` covers ui/config/keys/layout/clock/background math and
  preview states.
* In nested sway: the panel renders centered with logo, clock, user@host and all footer
  elements; typing shows bullets, cursor advances, Backspace/UTF-8/Esc/Ctrl+U/Ctrl+W behave;
  Caps Lock warning appears/disappears; layout indicator follows the active layout; clock
  updates on the minute boundary.
* **Visual check**: preview PNGs (`idle`, `typing`, `checking`, `failed`, `caps`, `minimal`,
  1920×1080@1x) and a nested-sway screenshot are opened and inspected for logo alignment,
  frame, spacing, contrast and centering; issues fixed before leaving M2. Screenshots are
  printed/shown to the user for feedback.

Status: planned.

## M3 — Async PAM authentication and unlock

Deliverables:

* `src/pam.zig`: libpam extern declarations (`pam_start`, `pam_authenticate`, `pam_end`,
  `struct pam_conv`/`pam_message`/`pam_response`), conversation callback (echo-off → password,
  echo-on → username, error/info ignored), return-code → user message mapping, `/etc/pam.d/
  <service>` pre-check with a friendly hint (`--pam-service swaylock` or the NixOS module).
* Worker thread per attempt with a fixed zeroed password copy; result over a pipe polled in
  the main loop; main thread zeroes copies, increments attempts, sets error text, redraws;
  on `PAM_SUCCESS`: `unlock_and_destroy` + `wl_display.sync` roundtrip, destroy surfaces,
  exit 0. Input disabled while `checking`; visible field cleared on submit; empty submit
  ignored. `prctl(PR_SET_DUMPABLE, 0)` hardening considered/added.
* Debug: no password/PAM-response logging.

Acceptance:

* In nested sway with `--pam-service swaylock` (or `zwaylocky` if the module is enabled):
  wrong password shows `Authentication failed — attempt N` while the clock/UI stays
  responsive during a slow attempt; correct password unlocks the nested session; Enter during
  `checking` is ignored; empty Enter does not call PAM; process exits 0 after unlock; no
  password bytes in stderr/logs or core dumps.
* Unit tests: conversation callback responses, message mapping, buffer zeroing, state
  transitions (checking → failed/success, attempts, input disable).
* **Visual check**: `checking` and `failed` preview states and a nested-sway screenshot of a
  wrong-password attempt are opened and inspected; text fits the panel, colors match the
  theme, nothing clips.

Status: planned.

## M4 — Visual verification phase, ZON config and ly polish

This milestone is the dedicated testing-and-visual phase: render every state and size,
inspect the actual pixels, fix what looks wrong, and get user sign-off on the look.

Deliverables:

* Full `src/config.zig`: ZON config with all fields and defaults (palette, font, logo,
  toggles, clock/date formats, background image/scaling/dim, pam_service, panel_width),
  validation/diagnostics, CLI precedence; example config in README.
* `src/background.zig`: PNG via Cairo (`cairo_image_surface_create_from_png`), scaling modes
  fill/fit/stretch/center, dim overlay, error fallback to solid; unit-tested rectangle math.
* Polish: key repeat using `wl_keyboard.repeat_info`; clock second-tick when `%S` is present;
  output hotplug/scale changes verified; panel clamped/padded on small outputs; final
  Catppuccin Mocha palette/logo/font sizing; double-line frame; panel recenters when status
  lines appear/disappear.
* `tools/visual_check.sh`: full preview matrix — 1920×1080@1x (`idle`, `typing`, `checking`,
  `failed`, `caps`, `minimal`, image-bg fill), 1280×720@2x, 800×600@1x, alternate palette/font,
  all toggles on/off — with automated pixel/layout assertions (dimensions, background/panel/
  error/warning colors, centered panel bbox, non-blank content, image corners differ).
* Nested-sway live verification of the same matrix where practical (Caps Lock, layout switch,
  wrong password, image background, scale, output hotplug); capture screenshots.
* Commit the approved final preview PNG as `doc/preview.png` for the README.

Acceptance:

* All preview PNGs and captured nested-sway screenshots are **opened and visually inspected**
  (typography, ASCII logo alignment, box frame, spacing, colors, clipping, centering in every
  state and size); issues fixed and re-rendered; final images shown to the user for explicit
  look sign-off.
* Automated checks pass; `zig build test --summary all` covers config, ui, background, keys,
  clock, wire, pam logic.
* No visual regressions between `--preview` output and the live nested-sway surface (compare
  screenshots); image `fill`/`fit`/`stretch`/`center` + dim all inspected.

Status: planned.

## M5 — Drop-in swaylock replacement, packaging and v0.1.0

Deliverables:

* Full CLI in `src/main.zig`: `-f/--daemonize` (fork before Wayland; parent waits on status
  pipe and exits 0 only after `locked`, non-zero on failure), `--ready-fd FD`, `-i/--image`,
  `-s/--scaling`, `-c/--color`, `-C/--config`, `--pam-service`, `-d/--debug`, `-h/--help`,
  `-v/--version`; signal policy and exit codes finalized.
* `contrib/zwaylocky-blur`: drop-in replacement for `swaylock-blur` (pgrep -x zwaylocky guard,
  grim screenshot to `$XDG_RUNTIME_DIR/zwaylocky-bg.png`, magick blur, `zwaylocky -f -i img
  -s fill`, solid-color fallback); README snippet to switch sway config (`bindsym $mod+Escape
  exec zwaylocky-blur`) and swayidle timeout/before-sleep chains (no change needed to chain
  shape).
* NixOS module verified (evaluate/build; document adding the flake input/import and
  `programs.zwaylocky.enable = true` in `/etc/nixos`); `build.zig.zon` paths updated for
  `contrib`; README (features, preview screenshot, usage/CLI/config, install/NixOS/sway
  snippets, development), AGENTS.md final, CHANGELOG.md v0.1.0, doc/protocols.md updated with
  verified live facts.
* Release checkpoint: `zig fmt --check`, `zig build test --summary all`,
  `zig test tools/zig_probe.zig`, `nix build .` (ReleaseSafe; `zig build -Doptimize=ReleaseSafe`
  locally), tag `v0.1.0`.

Acceptance (with the user present, only after M1–M4 pass):

* Real sway session: `zwaylocky-blur` from `Super+Escape` locks, panel looks correct on the
  actual output, wrong password error/attempts, right password unlocks cleanly (exit 0).
* swayidle chain `timeout 3600 'zwaylocky-blur && swaymsg "output * power off"'` powers off
  only after `locked` was confirmed; `before-sleep 'zwaylocky-blur'` returns promptly;
  resume unlocks; invoking while already locked exits immediately without running grim
  (pgrep guard) or hanging; second instance is rejected via `finished`.
* `--ready-fd` notification and `-f` parent-exit ordering verified; `--pam-service` override
  works; `zwaylocky` PAM service works once enabled.
* `nix build .` succeeds; README preview image matches the inspected screen; user look
  sign-off recorded before tagging.

Status: planned.
