# Changelog

## v0.1.4 — 2026-12-23

- Fix clock/date staleness after system suspend: clock tick scheduling now uses the wall
  clock (`Io.Clock.real`) instead of the monotonic clock, which pauses during suspend. On
  wake the next loop iteration (within the existing ≤1 s poll cap) sees the elapsed minute
  and re-renders immediately instead of waiting up to a minute.

## v0.1.3 — 2026-12-23

- Reset the lock screen to the fresh unlock state immediately after confirming any non-unlock
  action (`suspend`, `shutdown`, `logout`, `reboot`): clears password/error/auth state, re-enables
  input and moves the selector back to `Unlock`. Waking from suspend now shows the ready unlock
  screen instead of the stale suspend screen/status. Removed the now-unused action-status UI
  state; failed actions surface as an error on the unlock screen.

## v0.1.2 — 2026-12-23

- Remove the space before the colon in the labels (`Login:`, `Password:` instead of
  `Login :`, `Password :`; lowercase follows the same `login:`/`password:`).
- Remove the failed-attempt counter from authentication errors (`Authentication Failed`
  instead of `Authentication Failed — Attempt 2`) and drop the unused `show_attempts` option.
- `Mod+Space` (Super+Space) cycles the keyboard layout while locked via sway's
  `input * xkb_switch_layout next`, updating the bottom layout indicator.

## v0.1.1 — 2026-12-23

- Configurable body font size: `.font` is the Pango family/style and `.font_size` (default
  `11.0` pt) sets the size for date/action/login/password/status/layout; cell metrics and the
  block-ASCII clock scale with it (panel ≈ 495×283 px at 11 pt).
- Password mask now uses one `*` per character on explicit cell positions plus an aligned
  Cairo block cursor, fixing the cursor drift from cumulative glyph-advance rounding.
- Client-side key repeat from `wl_keyboard.repeat_info` (sway: 40 Hz / 250 ms) fixes holding
  Backspace not deleting continuously; Enter/Esc/arrow keys never repeat.
- Docs, previews and checks updated (31 unit tests, 18-image visual matrix).

## v0.1.0 — 2026-12-23

- `ext-session-lock-v1` Wayland screen locker with raw Wayland protocol client (no libwayland),
  per-output lock surfaces, configure/ack ordering, double-buffered ARGB8888 wl_shm buffers,
  output hotplug and integer scaling, `locked`/`finished` handling, `unlock_and_destroy` +
  sync, and termination signals ignored while locked.
- Redesigned ly-inspired Cairo/Pango panel matching the user mockup: centered single-line
  box; big block-ASCII clock (Cairo-square digits, same style as the old zwaylocky logo, with
  large Pango fallback for unsupported formats); date (`%Y-%m-%d`) beneath; centered
  `< action >` selector; fixed non-editable `login : user@host` row; `password :` bullets +
  cursor shown only in unlock mode (reserved row keeps the panel size stable); reserved
  bottom row with status messages (`Checking…`, PAM errors/attempts, Caps Lock warning,
  action status) on the left and the keyboard-layout indicator on the right, vertically
  centered together (no key hints, no separate status row), with equal full-line spacing
  between login, password and this bottom row. `ui.uppercase` (default true) renders every
  word in Title Case (`Login :`, `Shutdown`, `Caps Lock Is On`, `English (US)`); false renders
  everything lowercase (`login :`, `shutdown`, `caps lock is on`, `english (us)`).
  Spacing tuned from visual feedback: restored full-line spacing around the action selector,
  login and password rows, restored tight clock→date gap, 1.25× block clock, centered action
  label with padded chevrons, 660×371 px panel.
- Action selector: `unlock`, `suspend`, `shutdown`, `logout`, `reboot` cycled with Left/Right,
  confirmed with Enter (repeats ignored). Unlock submits PAM; the other actions hide the
  password row and run the existing power-menu commands (`systemctl suspend`,
  `systemctl poweroff`, `swaymsg exit`, `systemctl reboot`). Esc returns to unlock; typing is
  ignored outside unlock.
- ZON configuration (`theme` without logo/field, `ui` toggles including `show_login`, padding,
  `padding_x` default 2, `panel_width` default 55 cells (≈660×371 px at 1080p),
  `selector_width` default 42 cells (centered action label, padded chevrons), `uppercase`
  (default true) to switch all labels/actions/statuses/layout between Title Case and lowercase,
  font, clock/date formats,
  background image/scaling/dim, `pam_service`/`pam_confdir`) with CLI overrides and validation.
- PNG wallpaper background via Cairo (`fill`/`fit`/`stretch`/`center`, dim overlay, solid
  fallback); `-i`, `-s`, `-c` flags.
- Async libpam authentication on a worker thread + pipe wakeup, own `zwaylocky` PAM service
  (override `--pam-service`, `--pam-confdir` testing aid), friendly failure/attempt reporting,
  zeroed fixed password buffers, no secret logging.
- xkbcommon input using the compositor keymap: UTF-8 text, Backspace, Enter/KP_Enter, Escape,
  Left/Right action selection, Ctrl+U/Ctrl+W, Caps Lock state, active layout name, compositor
  key-repeat events. The keymap fd is mapped with `mmap` (its shared file offset is at EOF on
  real sway, so `read()` returns 0 and would leave the lock screen deaf); regression test
  added. `tools/nested_check.sh` never uses global `pgrep`/`pkill` and only kills its own
  nested sway PID.
- Drop-in workflow: `-f/--daemonize` returns 0 only after `locked`, `--ready-fd` writes a
  newline at that point; `contrib/zwaylocky-blur` keeps the grim + ImageMagick blur +
  already-locked guard workflow; sway/swayidle snippets in README.
- Developer/testing: `--preview` offscreen PNG renderer (states unlock/typing/checking/failed/
  caps/suspend/shutdown/logout/reboot/minimal), `tools/visual_check.sh` (18-image matrix +
  pixel/layout checks), `tools/nested_check.sh` (safe nested-sway live test + screenshot),
  `--pam-confdir` unlock testing with `pam_permit.so`; 31 unit tests. Nested live tests also
  verified action cycling and safe logout execution.
- Nix: flake package (ReleaseSafe), devShell, NixOS module (`programs.zwaylocky.enable` +
  `security.pam.services.zwaylocky`), pinned `flake.lock`; `nix build .` passes.
- Docs: plan, milestones, verified protocol/environment notes, Zig 0.17 notes, AGENTS.md,
  README with preview screenshot (`doc/preview.png`), CHANGELOG.
