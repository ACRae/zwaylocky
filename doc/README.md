# zwaylocky documentation

Start with [../AGENTS.md](../AGENTS.md) for the working rules, commands and caveats.

* [plan.md](plan.md) — vision, goals, environment survey, decisions D1–D17, architecture,
  event loop, ly-inspired panel layout, security model, testing and visual verification, risks.
* [milestones.md](milestones.md) — roadmap M0–M5, deliverables and acceptance checks.
  **Current state: M0–M4 done (layout redesigned to the user mockup); M5 implemented, real-session acceptance + tag pending.**
* [protocols.md](protocols.md) — verified `ext-session-lock-v1`, Wayland core, PAM,
  xkbcommon, Cairo/Pango and sway/NixOS integration facts, plus what still needs a live check.
* [zig-0.17.md](zig-0.17.md) — verified Zig 0.17 patterns and traps, with sources and a
  hermetic probe ([../tools/zig_probe.zig](../tools/zig_probe.zig)); shared with
  i3status-zig and zingthingtray.
