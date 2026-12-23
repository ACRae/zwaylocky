//! Configuration (ZON) and defaults for zwaylocky.

const std = @import("std");

pub const default_font = "JetBrainsMono Nerd Font 14";

pub const Scaling = enum { fill, fit, stretch, center };

pub const ThemeConfig = struct {
    background: []const u8 = "#1e1e2e",
    panel: []const u8 = "#181825",
    border: []const u8 = "#89b4fa",
    logo: []const u8 = "#cba6f7",
    text: []const u8 = "#cdd6f4",
    muted: []const u8 = "#7f849c",
    field: []const u8 = "#313244",
    error_color: []const u8 = "#f38ba8",
    warning: []const u8 = "#f9e2af",
    accent: []const u8 = "#89b4fa",
};

pub const UiConfig = struct {
    show_logo: bool = true,
    show_clock: bool = true,
    show_date: bool = true,
    show_user_host: bool = true,
    show_error: bool = true,
    show_attempts: bool = true,
    show_caps: bool = true,
    show_hints: bool = true,
    show_layout: bool = true,
    padding_x: i32 = 2,
    padding_y: i32 = 1,
    /// Optional minimum total panel width in monospace cells (0 = auto).
    panel_width: i32 = 0,
};

pub const BackgroundConfig = struct {
    image: ?[]const u8 = null,
    scaling: Scaling = .fill,
    /// Black overlay opacity over the background image (0.0–0.9).
    dim: f64 = 0.0,
};

pub const Config = struct {
    pam_service: []const u8 = "zwaylocky",
    /// Optional alternative PAM config directory (testing aid; default /etc/pam.d).
    pam_confdir: ?[]const u8 = null,
    font: []const u8 = default_font,
    theme: ThemeConfig = .{},
    ui: UiConfig = .{},
    background: BackgroundConfig = .{},
    time_format: []const u8 = "%H:%M",
    date_format: []const u8 = "%a %d/%m",
    logo: []const []const u8 = &default_logo,
};

/// Block ASCII art spelling "ZWAYLOCKY", 5 rows × 53 columns.
pub const default_logo = [_][]const u8{
    "█████ █   █  ███  █   █ █      ███   ████ █   █ █   █",
    "   █  █   █ █   █ █   █ █     █   █ █     █  █  █   █",
    "  █   █ █ █ █████  ███  █     █   █ █     ███    ███ ",
    " █    █ █ █ █   █   █   █     █   █ █     █  █    █  ",
    "█████  █ █  █   █   █   █████  ███   ████ █   █   █  ",
};

pub const hint_text = "Enter unlock · Esc clear";

pub fn parseHexColor(spec: []const u8) ?[3]u8 {
    const s = std.mem.trim(u8, spec, " \t\r\n");
    if (s.len != 7 and s.len != 9) return null;
    if (s[0] != '#') return null;
    const r = std.fmt.parseInt(u8, s[1..3], 16) catch return null;
    const g = std.fmt.parseInt(u8, s[3..5], 16) catch return null;
    const b = std.fmt.parseInt(u8, s[5..7], 16) catch return null;
    if (s.len == 9) {
        _ = std.fmt.parseInt(u8, s[7..9], 16) catch return null;
    }
    return .{ r, g, b };
}

pub fn validPamServiceName(name: []const u8) bool {
    if (name.len == 0 or name.len > 63) return false;
    for (name) |c| {
        if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-')) return false;
    }
    return true;
}

fn validColor(spec: []const u8) bool {
    return parseHexColor(spec) != null;
}

fn validate(cfg: *const Config) bool {
    if (!validPamServiceName(cfg.pam_service)) return false;
    if (cfg.pam_confdir) |dir| {
        if (dir.len == 0 or dir.len > 500) return false;
        for (dir) |c| {
            if (c < 0x20 or c == 0x7f) return false;
        }
    }
    if (cfg.font.len == 0 or cfg.font.len > 128) return false;
    if (cfg.time_format.len == 0 or cfg.time_format.len > 64) return false;
    if (cfg.date_format.len == 0 or cfg.date_format.len > 64) return false;
    if (cfg.ui.padding_x < 0 or cfg.ui.padding_x > 8) return false;
    if (cfg.ui.padding_y < 0 or cfg.ui.padding_y > 8) return false;
    if (cfg.ui.panel_width < 0 or cfg.ui.panel_width > 512) return false;
    if (cfg.background.dim < 0.0 or cfg.background.dim > 0.95) return false;
    if (cfg.logo.len > 32) return false;
    for (cfg.logo) |line| {
        if (line.len > 128) return false;
    }
    const t = cfg.theme;
    if (!validColor(t.background) or !validColor(t.panel) or !validColor(t.border) or
        !validColor(t.logo) or !validColor(t.text) or !validColor(t.muted) or
        !validColor(t.field) or !validColor(t.error_color) or !validColor(t.warning) or
        !validColor(t.accent)) return false;
    return true;
}

pub fn parseZon(gpa: std.mem.Allocator, arena: std.mem.Allocator, source: [:0]const u8) !Config {
    return parseZonInternal(gpa, arena, source, null);
}

pub fn parseZonAt(gpa: std.mem.Allocator, arena: std.mem.Allocator, source: [:0]const u8, path: []const u8) !Config {
    return parseZonInternal(gpa, arena, source, path);
}

fn parseZonInternal(gpa: std.mem.Allocator, arena: std.mem.Allocator, source: [:0]const u8, path: ?[]const u8) !Config {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const cfg = std.zon.parse.fromSlice(Config, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => {
            if (path) |p| std.debug.print("{f}\n", .{diagnostics.fmt(p)});
            return error.InvalidConfig;
        },
    };
    if (!validate(&cfg)) {
        if (path) |p| {
            std.debug.print("{s}: error: invalid zwaylocky config (colors, font, PAM service, formats, padding or logo)\n", .{p});
        }
        return error.InvalidConfig;
    }
    return cfg;
}

pub fn parseScaling(spec: []const u8) ?Scaling {
    if (std.mem.eql(u8, spec, "fill")) return .fill;
    if (std.mem.eql(u8, spec, "fit")) return .fit;
    if (std.mem.eql(u8, spec, "stretch")) return .stretch;
    if (std.mem.eql(u8, spec, "center")) return .center;
    return null;
}

test "default config values" {
    const cfg: Config = .{};
    try std.testing.expectEqualStrings("zwaylocky", cfg.pam_service);
    try std.testing.expectEqual(default_font, cfg.font);
    try std.testing.expectEqual(Scaling.fill, cfg.background.scaling);
    try std.testing.expect(cfg.ui.show_logo);
    try std.testing.expect(cfg.ui.show_layout);
    try std.testing.expect(validate(&cfg));
    try std.testing.expectEqual(@as(usize, 5), cfg.logo.len);
    for (cfg.logo) |line| {
        var cols: usize = 0;
        for (line) |b| {
            if ((b & 0xC0) != 0x80) cols += 1;
        }
        try std.testing.expectEqual(@as(usize, 53), cols);
    }
}

test "parseHexColor accepts #rgb hex, #rrggbb and #rrggbbaa" {
    try std.testing.expectEqual([3]u8{ 0x1e, 0x1e, 0x2e }, parseHexColor("#1e1e2e").?);
    try std.testing.expectEqual([3]u8{ 0x89, 0xb4, 0xfa }, parseHexColor("#89b4faff").?);
    try std.testing.expect(parseHexColor("1e1e2e") == null);
    try std.testing.expect(parseHexColor("#12345") == null);
    try std.testing.expect(parseHexColor("#gggggg") == null);
}

test "parseZon defaults, overrides and validation" {
    const gpa = std.testing.allocator;
    var arena_inst = std.heap.ArenaAllocator.init(gpa);
    defer arena_inst.deinit();
    const arena = arena_inst.allocator();

    const defaults = try parseZon(gpa, arena, ".{}");
    try std.testing.expectEqualStrings("#1e1e2e", defaults.theme.background);
    try std.testing.expect(defaults.ui.show_clock);

    const full = try parseZon(gpa, arena,
        \\.{
        \\    .pam_service = "swaylock",
        \\    .font = "monospace 12",
        \\    .theme = .{ .background = "#000000", .border = "#ff00ff" },
        \\    .ui = .{ .show_logo = false, .padding_x = 3 },
        \\    .background = .{ .image = "/tmp/bg.png", .scaling = .fit, .dim = 0.4 },
        \\    .time_format = "%H:%M:%S",
        \\    .logo = .{ "ZW", "ZW" },
        \\}
    );
    try std.testing.expectEqualStrings("swaylock", full.pam_service);
    try std.testing.expectEqualStrings("monospace 12", full.font);
    try std.testing.expectEqualStrings("#000000", full.theme.background);
    try std.testing.expectEqualStrings("#ff00ff", full.theme.border);
    try std.testing.expect(!full.ui.show_logo);
    try std.testing.expectEqual(@as(i32, 3), full.ui.padding_x);
    try std.testing.expectEqual(Scaling.fit, full.background.scaling);
    try std.testing.expectEqual(@as(f64, 0.4), full.background.dim);
    try std.testing.expectEqual(@as(usize, 2), full.logo.len);

    try std.testing.expectError(error.InvalidConfig, parseZon(gpa, arena, ".{ .theme = .{ .background = \"red\" } }"));
    try std.testing.expectError(error.InvalidConfig, parseZon(gpa, arena, ".{ .pam_service = \"../evil\" }"));
    try std.testing.expectError(error.InvalidConfig, parseZon(gpa, arena, ".{ .background = .{ .dim = 1.5 } }"));
    try std.testing.expectError(error.InvalidConfig, parseZon(gpa, arena, ".{ .ui = .{ .padding_x = -1 } }"));
}

test "parseScaling names" {
    try std.testing.expectEqual(Scaling.fill, parseScaling("fill").?);
    try std.testing.expectEqual(Scaling.center, parseScaling("center").?);
    try std.testing.expect(parseScaling("bogus") == null);
}
