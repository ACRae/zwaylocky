# Changelog

## Unreleased

- Bootstrap project: Zig 0.17.1 scaffold (`src/main.zig` bootstrap CLI, `build.zig` with
  pkg-config + `/nix/store` fallback discovery for Pango/Cairo/GLib/xkbcommon/PAM),
  `build.zig.zon`, MIT license, `.gitignore`.
- Nix flake: `packages.default` (zigStdenv + zig.hook, ReleaseSafe), `devShells.default`,
  `nixosModules.default` (`programs.zwaylocky.enable`, `security.pam.services.zwaylocky`),
  `flake.lock` pinned to the sibling projects' nixpkgs rev.
- Docs: plan (decisions D1–D17, architecture, testing and visual verification), milestones
  M0–M5, protocol/environment notes (`ext-session-lock-v1`, Wayland core, PAM, xkbcommon,
  Cairo/Pango, sway/NixOS), shared Zig 0.17 notes and probe, AGENTS.md, README.md.
