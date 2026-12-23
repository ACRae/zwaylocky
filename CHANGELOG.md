# Changelog

## v0.1.0 — 2026-12-23 (pending real-session acceptance + tag)

- `ext-session-lock-v1` Wayland screen locker with raw Wayland protocol client (no libwayland),
  per-output lock surfaces, configure/ack ordering, double-buffered ARGB8888 wl_shm buffers,
  output hotplug and integer scaling, `locked`/`finished` handling, `unlock_and_destroy` +
  sync, and termination signals ignored while locked.
- ly-inspired Cairo/Pango TUI panel: hard-edged double-line frame, block ASCII-art
  `zwaylocky` logo (Cairo-square block grid, auto-scaled to fit narrow outputs), clock + date,
  `user@host`, masked password field with cursor, checking/error/attempt lines, Caps Lock
  warning, keyboard-layout indicator and footer hints; Catppuccin Mocha default palette.
- ZON configuration (`theme`, `ui` toggles, `font`, `logo`, clock/date formats, background
  image/scaling/dim, `pam_service`, `panel_width`) with CLI overrides and validation.
- PNG wallpaper background via Cairo (`fill`/`fit`/`stretch`/`center`, dim overlay, solid
  fallback); `-i`, `-s`, `-c` flags.
- Async libpam authentication on a worker thread + pipe wakeup, own `zwaylocky` PAM service
  (override `--pam-service`, `--pam-confdir` testing aid), friendly failure/attempt reporting,
  zeroed fixed password buffers, no secret logging.
- xkbcommon input using the compositor keymap: UTF-8 text, Backspace, Enter/KP_Enter, Esc,
  Ctrl+U/Ctrl+W, Caps Lock state, active layout name, compositor key-repeat events.
- Drop-in workflow: `-f/--daemonize` returns 0 only after `locked`, `--ready-fd` writes a
  newline at that point; `contrib/zwaylocky-blur` keeps the grim + ImageMagick blur +
  already-locked guard workflow; sway/swayidle snippets in README.
- Developer/testing: `--preview` offscreen PNG renderer (states/sizes/scales),
  `tools/visual_check.sh` (15-image matrix + pixel/layout checks), `tools/nested_check.sh`
  (safe nested-sway live test + screenshot), `--pam-confdir` unlock testing with
  `pam_permit.so`; 27 unit tests.
- Nix: flake package (ReleaseSafe), devShell, NixOS module (`programs.zwaylocky.enable` +
  `security.pam.services.zwaylocky`), pinned `flake.lock`; `nix build .` passes.
- Docs: plan, milestones, verified protocol/environment notes, Zig 0.17 notes, AGENTS.md,
  README with preview screenshot (`doc/preview.png`), CHANGELOG.
