# zwaylocky

A lightweight, **ly-inspired** Wayland screen locker for **sway**, written in Zig 0.17. A
replacement for `swaylock` + a blurred-screenshot wrapper: it locks through
`ext-session-lock-v1`, renders a centered text-mode panel (hard-edged double-line box,
block ASCII-art logo, clock/date, `user@host`, masked password field, status lines, key
hints) over a Catppuccin Mocha background or an optional blurred PNG, and authenticates with
PAM asynchronously.

> **Status: M0 scaffold.** The plan, milestones, build pipeline, flake package/devShell and
> NixOS module are in place; locking, rendering, input and PAM land in M1–M5. See
> [doc/plan.md](doc/plan.md) and [doc/milestones.md](doc/milestones.md).

## Planned features (v0.1.0)

* Secure `ext-session-lock-v1` session locking with a lock surface per output, output
  hotplug/scale handling and compositor-confirmed `locked` ordering.
* ly-inspired look: centered monospace cell-grid panel with a hard-edged box frame, block
  ASCII-art `zwaylocky` logo, clock + date, `user@host`, `Password:` bullets + cursor,
  error/failed-attempt line, Caps Lock warning, keyboard-layout indicator and footer key
  hints. Every element is a ZON config toggle.
* Catppuccin Mocha palette by default (`#1e1e2e` background matching the old swaylock
  fallback), configurable colors/font/logo.
* Solid background or optional PNG wallpaper (`-i/--image`, `-s/--scaling
  fill|fit|stretch|center`, dim).
* Async PAM authentication on a worker thread, own `zwaylocky` PAM service (override with
  `--pam-service`), zeroed password buffers, friendly failure/attempt reporting.
* Drop-in workflow: `-f/--daemonize` and `--ready-fd` return only after `locked`, so
  `swayidle ... 'zwaylocky-blur && swaymsg "output * power off"'` and `before-sleep` stay
  safe; `contrib/zwaylocky-blur` keeps the grim + ImageMagick blur + already-locked guard.
* Nix flake: `packages.default` (ReleaseSafe), `devShells.default`, `nixosModules.default`
  (`programs.zwaylocky.enable` installs the package and defines the PAM service).
* No third-party Zig dependencies; raw Wayland, wl_shm, Cairo/Pango, xkbcommon and libpam via
  extern declarations (system libraries only).

## Preview

A rendered `doc/preview.png` (offscreen `--preview`, exact same renderer as live) will be
committed in M4 after visual review. Development testing renders a PNG matrix and captured
nested-sway screenshots, inspects them, and checks pixel/layout invariants — see
[doc/plan.md](doc/plan.md#testing-and-visual-verification).

## Usage (planned, M5)

```sh
zwaylocky                                  # lock now (foreground; exits on unlock)
zwaylocky -f                              # daemonize, parent exits 0 only after locked
zwaylocky --ready-fd 3 3>ready.txt        # write '\n' when the compositor confirms locked
zwaylocky -i ~/.cache/bg.png -s fill      # PNG wallpaper + scaling
zwaylocky -c 1e1e2e                       # solid background override
zwaylocky --pam-service swaylock          # PAM service override
zwaylocky -C ~/.config/zwaylocky/config.zon
zwaylocky --preview out.png --preview-state failed --preview-size 1920x1080
zwaylocky --help | --version
```

Configuration is ZON at `$XDG_CONFIG_HOME/zwaylocky/config.zon` (or
`~/.config/zwaylocky/config.zon`): theme palette, font, logo lines, UI toggles, clock/date
formats, background/scaling/dim, PAM service, panel width. Defaults are baked in.

## Installation (planned, M5)

### Nix flake

```sh
nix build .            # result/bin/zwaylocky
nix run .
```

As a NixOS module (installs the package and defines `security.pam.services.zwaylocky`):

```nix
{
  inputs.zwaylocky.url = "github:ACRae/zwaylocky";

  # in /etc/nixos/configuration.nix (or an imported module):
  imports = [ inputs.zwaylocky.nixosModules.default ];
  programs.zwaylocky.enable = true;
}
```

### sway / swayidle + blurred background

`contrib/zwaylocky-blur` (M5) mirrors the current `swaylock-blur` script:

```sh
bindsym $mod+Escape exec zwaylocky-blur
exec swayidle -w timeout 3600 'zwaylocky-blur && swaymsg "output * power off"' resume 'swaymsg "output * power on"' timeout 5400 'systemctl --no-block suspend' after-resume 'swaymsg "output * power on"' before-sleep 'zwaylocky-blur'
```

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

## Development

`doc/` is the source of truth: [doc/plan.md](doc/plan.md) (vision, decisions, architecture,
testing and visual verification), [doc/milestones.md](doc/milestones.md) (roadmap and
status), [doc/protocols.md](doc/protocols.md) (verified `ext-session-lock-v1`, Wayland, PAM
and environment notes), [doc/zig-0.17.md](doc/zig-0.17.md) (verified Zig 0.17 patterns and
traps). [AGENTS.md](AGENTS.md) has the working rules and commands.

## License

MIT — see [LICENSE](LICENSE). The ly-inspired look is an original TUI design; no ly code or
assets are copied.
