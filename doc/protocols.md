# Protocol and environment notes

Verified facts for the protocols and system interfaces zwaylocky uses, recorded from the
headers/XML/standard library installed on this NixOS machine (2026-12-23). Items that still
need a live check are listed at the end.

Sources:

* `/nix/store/03i9m8ll9caywrm5p9kwzw3axmhbd53a-wayland-protocols-1.50/share/wayland-protocols/staging/ext-session-lock/ext-session-lock-v1.xml`
* `/nix/store/584i3ib8b2wspv3w2mmf0bk3nmg94dac-wayland-scanner-1.26.0/share/wayland/wayland.xml`
* `/nix/store/xis1hbiys3hvswy166r05lsiffzvqz6f-linux-pam-1.7.3/include/security/{pam_appl.h,_pam_types.h}`
* `/etc/pam.d/swaylock`, `~/.local/bin/swaylock-blur`, `~/.config/sway/config`
* `sway 1.12` / `wlroots 0.20.3` / `swaylock 1.8.6` / `ly 1.5.0` on the machine

## `ext-session-lock-v1` (staging, version 1)

Wire name `ext_session_lock_v1`; interfaces `ext_session_lock_manager_v1`,
`ext_session_lock_v1`, `ext_session_lock_surface_v1`; each version 1.

### Opcodes (request/event indices in XML order)

| Interface | Requests | Events |
|---|---|---|
| `ext_session_lock_manager_v1` | `destroy=0` (destructor), `lock=1` (new_id `ext_session_lock_v1`) | — |
| `ext_session_lock_v1` | `destroy=0` (destructor), `get_lock_surface=1` (new_id `ext_session_lock_surface_v1`, `surface` object, `output` object), `unlock_and_destroy=2` (destructor) | `locked=0`, `finished=1` |
| `ext_session_lock_surface_v1` | `destroy=0` (destructor), `ack_configure=1` (`serial` uint) | `configure=0` (`serial` uint, `width` uint, `height` uint) |

Protocol errors (`ext_session_lock_v1.error`): `invalid_destroy=0`, `invalid_unlock=1`,
`role=2`, `duplicate_output=3`, `already_constructed=4`.
Lock-surface errors: `commit_before_first_ack=0`, `null_buffer=1`, `dimensions_mismatch=2`,
`invalid_serial=3`.

### Semantics (from the XML description)

* `lock` creates the lock object; compositor responds with either `locked` or `finished`.
  `finished` is sent immediately if the compositor decides not to grant the lock (for example
  another `ext_session_lock_v1` already exists). On `finished`, the client calls `destroy`
  if it never got `locked`, or `unlock_and_destroy` if it did, and exits.
* `locked` means the session is locked: the compositor stops rendering/input to normal
  clients and blanks all outputs with opaque color. It must not be sent until a new locked
  frame (session lock surface or compositor blanking) has been presented on every output.
  Clients should create lock surfaces for all outputs immediately on lock creation; the
  compositor may wait briefly for them to avoid intermediate blank frames.
* While locked, only lock surfaces (and privileged compositor surfaces like IME/shell) are
  rendered. Keyboard/pointer focus handling for lock surfaces is compositor policy; a
  reasonable implementation focuses the first lock surface and changes focus on click.
* `get_lock_surface` requires a `wl_surface` with no role and no buffer attached/committed;
  committing/attaching a buffer before the first `configure` is a protocol error, as is more
  than one lock surface per output. Lock surfaces "won't be displayed unless the lock is
  successful and the `locked` event is sent".
* On `get_lock_surface`, the compositor immediately sends the first `configure`; the client
  must `ack_configure(serial)` before attaching/committing its first buffer. Committing a
  null buffer at any time is a protocol error; buffer dimensions must match the acked
  configure dimensions (scaled buffer size with `wl_surface.set_buffer_scale` must match
  logical configure size × scale).
* `unlock_and_destroy` is only valid after `locked`; it requests unlock and destroys the lock
  object. A client that exits immediately after unlocking must do a `wl_display.sync` to
  ensure the compositor processes the request before the connection closes.
* **Crash policy**: if the client dies while the session is locked, the compositor must not
  unlock; it may continue showing the last lock surfaces or a solid color, and the session
  may remain permanently locked depending on compositor policy. Compositors may allow a new
  client to take over. (This is why signals/SIGPIPE are ignored while locked and tests run in
  nested sway first.)
* The client is expected to create lock surfaces for new outputs as they are advertised and
  should destroy lock surfaces for removed outputs (recommended). Destroying an active lock
  surface before unlock makes the compositor fall back to a solid color.
* `locked` cannot be followed by `destroy` (protocol error); use `unlock_and_destroy`.

### Lock-surface configure notes for implementation

* `configure` carries `serial`, `width`, `height` in surface-local coordinates. Ack the
  serial before first commit. Do not attach/commit anything to the lock surface before acking.
* Use the configured logical size; allocate a wl_shm buffer of `width*scale × height*scale`
  and set `wl_surface.set_buffer_scale(scale)` (integer output scale). Buffer format
  `WL_SHM_FORMAT_ARGB8888` (0); Cairo `FORMAT_ARGB32` matches little-endian ARGB8888 memory
  layout on x86_64/aarch64.
* If configure dimensions change (output mode/scale change), ack and reallocate buffers;
  `dimensions_mismatch` is a protocol error.

## Wayland core (wayland.xml 1.26.0)

Request/event opcodes (index in XML order; verified from the installed `wayland.xml`):

| Interface | Version | Requests | Events |
|---|---|---|---|
| `wl_display` | 1 | `sync=0`, `get_registry=1` | `error=0`, `delete_id=1` |
| `wl_registry` | 1 | `bind=0` | `global=0`, `global_remove=1` |
| `wl_callback` | 1 | — | `done=0` |
| `wl_compositor` | 7 | `create_surface=0`, `create_region=1`, `release=2` | — |
| `wl_shm` | 3 | `create_pool=0`, `release=1` | `format=0` |
| `wl_shm_pool` | 3 | `create_buffer=0`, `destroy=1`, `resize=2` | — |
| `wl_buffer` | 1 | `destroy=0` | `release=0` |
| `wl_surface` | 7 | `destroy=0`, `attach=1`, `damage=2`, `frame=3`, `set_opaque_region=4`, `set_input_region=5`, `commit=6`, `set_buffer_transform=7`, `set_buffer_scale=8`, `damage_buffer=9`, `offset=10`, `get_release=11` | `enter=0`, `leave=1`, `preferred_buffer_scale=2`, `preferred_buffer_transform=3` |
| `wl_output` | 4 | `release=0` | `geometry=0`, `mode=1`, `done=2`, `scale=3`, `name=4`, `description=5` |
| `wl_seat` | 11 | `get_pointer=0`, `get_keyboard=1`, `get_touch=2`, `release=3` | `capabilities=0`, `name=1` |
| `wl_keyboard` | 11 | `release=0` | `keymap=0`, `enter=1`, `leave=2`, `key=3`, `modifiers=4`, `repeat_info=5` |
| `wl_pointer` | 11 | `set_cursor=0`, `release=1` | `enter=0`, `leave=1`, `motion=2`, `button=3`, `axis=4`, `frame=5`, … |
| `wl_region` | 7 | `destroy=0`, `add=1`, `subtract=2` | — |

* `wl_shm.format`: `argb8888=0`, `xrgb8888=1` (other values exist; only these are needed).
* `wl_keyboard.keymap_format`: `no_keymap=0`, `xkb_v1=1` (text v1, NUL-terminated keymap
  string, sent over an fd; mmap size bytes, copy text, close fd).
* `wl_keyboard.key_state`: `released=0`, `pressed=1`, `repeated=2`. Handle only `pressed`
  (`repeated` is optional; our own repeat timer uses `repeat_info`: rate keys/s, delay ms).
* `wl_seat.capability`: pointer=1, keyboard=2, touch=4. Bind a version ≤ what the compositor
  advertises; v4 is enough for `repeat_info` and `wl_output` v4 enough for scale/name.
* Wire format: header = u32 object id, u32 `(size << 16) | opcode` where size includes the
  8-byte header; all little-endian; strings/arrays = u32 length (string length includes NUL)
  + payload padded to 4 bytes; fds pass via `SCM_RIGHTS` ancillary data.
* Client-side event loop without libwayland: keep outgoing requests in a buffer and flush
  before blocking; poll display fd (+ auth pipe) with a timeout; read available bytes
  nonblocking into an input buffer; dispatch complete messages from the buffer; never block
  reading the display when UI work is pending. Requests must be flushed before waiting.
* `wl_display.sync` → `wl_callback.done`: use for roundtrips (registry globals/outputs ready,
  and after `unlock_and_destroy` before exit).
* `wl_surface.set_buffer_scale(scale)` applies to the surface's buffer (integer scale). With
  a scale-1 compositor it is a no-op; scale 2 allocates a 2× buffer and renders with Cairo
  `cairo_scale(2,2)` for crisp text.

## PAM (Linux-PAM 1.7.3)

Header: `/nix/store/xis1hbiys3hvswy166r05lsiffzvqz6f-linux-pam-1.7.3/include/security/`.

```c
int pam_start(const char *service_name, const char *user,
              const struct pam_conv *pam_conversation, pam_handle_t **pamh);
int pam_authenticate(pam_handle_t *pamh, int flags);
int pam_acct_mgmt(pam_handle_t *pamh, int flags);
int pam_end(pam_handle_t *pamh, int pam_status);

struct pam_message { int msg_style; const char *msg; };
struct pam_response { char *resp; int resp_retcode; };
struct pam_conv {
    int (*conv)(int num_msg, const struct pam_message **msg,
                struct pam_response **resp, void *appdata_ptr);
    void *appdata_ptr;
};
```

* Message styles: `PAM_PROMPT_ECHO_OFF=1`, `PAM_PROMPT_ECHO_ON=2`, `PAM_ERROR_MSG=3`,
  `PAM_TEXT_INFO=4`.
* Return codes: `PAM_SUCCESS=0`, `PAM_OPEN_ERR=1`, `PAM_SYMBOL_ERR=2`, `PAM_SERVICE_ERR=3`,
  `PAM_SYSTEM_ERR=4`, `PAM_BUF_ERR=5`, `PAM_PERM_DENIED=6`, `PAM_AUTH_ERR=7`,
  `PAM_CRED_INSUFFICIENT=8`, `PAM_AUTHINFO_UNAVAIL=9`, `PAM_USER_UNKNOWN=10`,
  `PAM_MAXTRIES=11`, `PAM_NEW_AUTHTOK_REQD=12`, `PAM_ACCT_EXPIRED=13`, `PAM_SESSION_ERR=14`,
  `PAM_CRED_EXPIRED=16`, `PAM_NO_MODULE_DATA=18`, `PAM_CONV_ERR=19`, `PAM_AUTHTOK_ERR=20`,
  `PAM_AUTHTOK_RECOVERY_ERR=21`, `PAM_AUTHTOK_LOCK_BUSY=22`,
  `PAM_AUTHTOK_DISABLE_AGING=23`, `PAM_TRY_AGAIN=24`, `PAM_IGNORE=25`, `PAM_ABORT=26`.
* Flags: `PAM_SILENT=0x8000`, `PAM_DISALLOW_NULL_AUTHTOK=0x0001`; `pam_authenticate` flags `0`
  (or `PAM_DISALLOW_NULL_AUTHTOK`; we ignore empty input before PAM anyway).
* Conversation contract: the application's `conv` allocates an array of `num_msg`
  `pam_response` entries and for each `PAM_PROMPT_ECHO_OFF` (password) / `PAM_PROMPT_ECHO_ON`
  (username) an `strdup` response; `PAM_ERROR_MSG`/`PAM_TEXT_INFO` get a response with
  `resp = NULL`; `resp_retcode = 0`. PAM (`pam_end`/module code) frees the response array and
  strings with `free()`; on allocation failure free partial results and return `PAM_CONV_ERR`.
  `appdata_ptr` points at our per-attempt `{ username, password }` struct.
* Only `pam_authenticate` is needed for unlocking (matches swaylock; no session/credential
  setup, no account phase).
* On this machine `/etc/pam.d/swaylock` (generated by NixOS `programs.sway`, via
  `nixos/modules/programs/wayland/wayland-session.nix`: `pam.services.swaylock = { };`)
  contains:
  * `auth sufficient pam_unix.so likeauth try_first_pass`
  * `auth required pam_deny.so`
  * `account required pam_unix.so`
  * `password sufficient pam_unix.so nullok`
  * `session required pam_env.so …`, `pam_unix.so`, `pam_limits.so`
  No `zwaylocky` service exists yet; the NixOS module defines
  `security.pam.services.zwaylocky = { };` which generates the same standard rules.
* PAM can block (pam_unix failure delay, remote modules): perform `pam_start`/
  `pam_authenticate`/`pam_end` on a worker thread; never on the Wayland/UI main thread.

## xkbcommon

* Compositor keymap (`wl_keyboard.keymap`, format 1 = text v1) →
  `xkb_context_new(0)`, `xkb_keymap_new_from_string(ctx, text, 1, 0)`,
  `xkb_state_new(keymap)`. Keycode passed to xkbcommon = Wayland keycode (evdev code) + 8.
* Modifier state: `xkb_state_update_mask(state, depressed, latched, locked, dep_layout,
  lat_layout, locked_layout)` from `wl_keyboard.modifiers` (serial, depressed, latched,
  locked, group). Caps Lock = `Lock` modifier active in locked mods:
  `xkb_state_mod_name_is_active(state, "Lock", XKB_STATE_MODS_LOCKED)` (check flags value
  against header before use; verified in M2).
* Text: `xkb_state_key_get_utf8(state, keycode, buf, size)` → UTF-8 bytes (control chars are
  returned for Backspace/Return/Escape; prefer keysyms for special keys).
  `xkb_state_key_get_one_sym(state, keycode)` → keysym; compare against `XKB_KEY_BackSpace
  0xff08`, `XKB_KEY_Return 0xff0d`, `XKB_KEY_KP_Enter 0xff8d`, `XKB_KEY_Escape 0xff1b`.
* Layout indicator: active layout index =
  `xkb_state_key_get_layout(state, keycode)` (or from `xkb_state_serialize_layout`);
  layout name = `xkb_keymap_layout_get_name(keymap, layout)`. Sway's keymap supplies the
  configured layout display names (e.g. `Portuguese`, `English (US)`); no hardcoded
  language-name table.

## Rendering (Cairo/Pango)

* i3status-zig already renders Wayland surfaces with raw wl_shm + Cairo + Pango via extern
  declarations (no C headers), linking `pangocairo-1.0`, `pango-1.0`, `cairo`,
  `gobject-2.0`, `glib-2.0`, `xkbcommon` (now plus `pam`), with pkg-config preferred and a
  `/nix/store` `.pc`/lib-marker fallback when pkg-config is not on PATH. zwaylocky copies that
  build discovery and text-rendering approach.
* `cairo_image_surface_create_for_data(mmap_ptr, CAIRO_FORMAT_ARGB32, w, h, stride)` wraps the
  wl_shm buffer (`stride = w*4`); draw, `cairo_surface_flush`, then attach/commit.
* PNG background: `cairo_image_surface_create_from_png(path)` (Cairo PNG support); check
  `cairo_surface_status` before use; scale with `cairo_scale`/pattern matrix for
  fill/fit/stretch/center; dim with a black rectangle of alpha `dim`.
* Pango cell metrics for the monospace grid: from the Pango context/font metrics
  (measured via Pango layout extents) drive padding/cell sizing; the block-ASCII clock uses
  Cairo squares at 1.5×cell width (auto-shrunk to fit); the single-line box frame is drawn as
  Cairo rectangles, independent of font glyph widths.
* Offscreen preview: create Cairo image surface of the requested pixel size, call the same
  renderer, `cairo_surface_write_to_png(path)`; no Wayland objects or PAM involved.

## Current machine integration facts

* sway 1.12 (`/run/current-system/sw/bin/sway`), wlroots 0.20.3 (`libwlroots` contains
  `wlr_session_lock_*` symbols). `swaylock 1.8.6` is installed; NixOS `programs.sway` pulls it
  in. `ly 1.5.0` is the display manager (visual reference only).
* `~/.local/bin/swaylock-blur`:
  * exits 0 if `pgrep -x swaylock` or `pgrep -x '.swaylock-wrapp'` matches;
  * `timeout 2 grim "$XDG_RUNTIME_DIR/swaylock-bg.png"`, then
    `magick "$img" -blur 0x10 "$img"`;
  * `exec swaylock -f -i "$img" -s fill` or fallback `exec swaylock -f -c 1e1e2e`.
* `~/.config/sway/config`:
  * `bindsym $mod+Escape exec swaylock-blur`
  * `exec swayidle -w timeout 3600 'swaylock-blur && swaymsg "output * power off"' resume
    'swaymsg "output * power on"' timeout 5400 'systemctl --no-block suspend' after-resume
    'swaymsg "output * power on"' before-sleep 'swaylock-blur'`
  * `-w` on swayidle means the timeout command is waited for; `swaylock -f` daemonizes after
    locking so the `&&` power-off runs once locked.
* swaybar config: Catppuccin Mocha, font `pango:JetBrainsMono Nerd Font 10.5`; single output
  `HDMI-A-1` 1920×1080 scale 1 (same machine survey as i3status-zig, 2026-12-19).
* NixOS classic `/etc/nixos` with flakes enabled, no home-manager; `/etc/nixos/modules/sway.nix`
  adds sway alongside KDE/ly; `extraPackages` includes grim, imagemagick, swayidle, swaylock,
  i3status-rust.
* Existing `~/.local/bin/power-menu` commands (reused by the lock screen's action selector):
  `swaymsg exit` (logout), `systemctl suspend`, `systemctl reboot`, `systemctl poweroff`.
* Zig 0.17.1 is the nixpkgs/system toolchain; `pkg-config` is not on the host PATH, so plain
  `zig build` relies on `build.zig`'s `/nix/store` discovery fallback.

## Verified live (nested sway, 2026-12-23)

* sway 1.12 inside the current session advertises `ext_session_lock_manager_v1`; the lock
  request + immediate per-output `get_lock_surface` sequence works, `configure` arrives after
  the first commit request (`1920x1005@1` fullscreen nested output and `943x1031@1` tiled
  window observed), `ack_configure` before first buffer commit is accepted, and the panel is
  rendered on the lock surface (screenshot captured from the host session with `grim` and
  inspected). `locked` is delivered after the locked frame is presented (ready-fd gets `\n`
  only then; `-f` parent exits 0 only then).
* A second `zwaylocky` instance inside the locked nested session receives `finished` before
  `locked`, prints `session lock denied (another locker may be active)` and exits 1 without
  hanging; works for foreground and `-f` invocations.
* SIGTERM while locked is ignored (process survives); Wayland EOF when the nested compositor
  is killed exits without unlocking (compositor owns recovery; session gone with nested sway).
* PAM worker thread/pipe flow verified live: wrong password via `wtype` (virtual keyboard)
  returns `PAM_AUTH_ERR = 7` asynchronously and shows `Authentication failed — attempt 1`;
  Esc clears the field; a temp `--pam-confdir` service with `pam_permit.so` authenticates,
  sends `unlock_and_destroy`, syncs and exits 0 while the nested sway session stays alive.
* `wl_keyboard.keymap`/`modifiers`/`key` (pressed and repeated) work; the real sway keymap
  yields layout name `English (US)` (`xkb_keymap_layout_get_name`), shown in the footer.
  The keymap fd must be `mmap`ed (not `read`): on the real session its shared file offset was
  at EOF, so `read()` returned 0 and input silently stopped working until fixed (verified
  live: layout `Portuguese` with `xkb_layout "pt,us"`, key `a` → `a`, Return keysym 65293).
  wtype's virtual keyboard keymap reloads the seat keymap with an empty layout name, so the
  indicator disappears during synthetic input (physical keyboard keeps it).
* `wl_seat` capabilities create pointer+keyboard; pointer enter hides the cursor via
  `wl_pointer.set_cursor(serial, NULL, 0, 0)`.
* `--preview` renders the same Cairo/Pango code at 1920x1080@1x, 800x600@1x and 1280x720@2x;
  `background.fill`/`fit`/`center`, dim overlay, alternate palette/font/seconds-clock and all
  preview states (unlock/typing/checking/failed/caps/suspend/shutdown/logout/reboot/minimal)
  were rendered and visually inspected; 18 PNGs + pixel/layout assertions pass
  (`tools/visual_check.sh`). 30 unit tests cover the keymap-EOF mmap fix as well. The
  redesigned layout (block-ASCII clock, date, `< action >` selector, fixed login,
  unlock-only password, footer hints/layout) was verified live in
  nested sway: arrow-key action cycling hides the password row on non-unlock actions, and
  the safe logout test (`swaymsg exit`) exited only the nested sway while the outer session
  stayed alive.
* `pam_start_confdir` argument order verified from the header: `(service, user, conv,
  confdir, pamh)`; `pam_permit.so` at
  `/nix/store/...-linux-pam-1.7.3/lib/security/pam_permit.so` works from a temp confdir.

## Remaining live checks (real session / M5)

* Real 1920x1080 sway session: `Super+Escape` / `zwaylocky-blur`, right password unlocks,
  `swayidle` power-off chain ordering and `before-sleep`, resume/unlock (and optionally the
  suspend/logout/reboot selector actions). Requires the user present (password) and enabling
  the NixOS module or `--pam-service swaylock`.
* Caps Lock live indicator with a physical keyboard (preview/unit-tested, synthetic
  `wtype -k Caps_Lock` did not toggle the lock state in the nested test).
* Output hotplug/scale change during a real lock (code paths implemented; not exercised with
  a second output/scale change on this single-output machine).
* `repeat_info` values under sway (events parsed; repeat comes from compositor `state=2`).
