//! zwaylocky — ly-inspired Wayland screen locker in Zig.

const std = @import("std");
const Io = std.Io;
const linux = std.os.linux;
const config = @import("config.zig");
const ui = @import("ui.zig");
const render = @import("render.zig");
const lock = @import("lock.zig");

pub const version = "0.1.2";

pub const PreviewSize = struct { w: i32, h: i32 };

pub const Cli = struct {
    show_help: bool = false,
    show_version: bool = false,
    daemonize: bool = false,
    ready_fd: ?std.posix.fd_t = null,
    image: ?[]const u8 = null,
    scaling: ?config.Scaling = null,
    color: ?[]const u8 = null,
    config_path: ?[]const u8 = null,
    pam_service: ?[]const u8 = null,
    pam_confdir: ?[]const u8 = null,
    debug: bool = false,
    preview_path: ?[]const u8 = null,
    preview_size: PreviewSize = .{ .w = 1920, .h = 1080 },
    preview_scale: i32 = 1,
    preview_state: ui.PreviewState = .unlock,
};

pub fn parsePreviewSize(spec: []const u8) ?PreviewSize {
    const idx = std.mem.findAny(u8, spec, "xX") orelse return null;
    const w = std.fmt.parseInt(i32, spec[0..idx], 10) catch return null;
    const h = std.fmt.parseInt(i32, spec[idx + 1 ..], 10) catch return null;
    if (w < 64 or h < 64 or w > 8192 or h > 8192) return null;
    return .{ .w = w, .h = h };
}

fn parseReadyFd(spec: []const u8) !std.posix.fd_t {
    const v = std.fmt.parseInt(i32, spec, 10) catch return error.InvalidReadyFd;
    if (v < 0 or v > 1 << 20) return error.InvalidReadyFd;
    return @intCast(v);
}

fn nextValue(args: []const [:0]const u8, i: *usize, inline_val: ?[]const u8) ![]const u8 {
    if (inline_val) |v| return v;
    i.* += 1;
    if (i.* >= args.len) return error.MissingValue;
    return args[i.*];
}

fn parseCli(args: []const [:0]const u8) !Cli {
    var cli: Cli = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const raw: []const u8 = args[i];
        if (std.mem.eql(u8, raw, "--help") or std.mem.eql(u8, raw, "-h")) {
            cli.show_help = true;
            continue;
        }
        if (std.mem.eql(u8, raw, "--version") or std.mem.eql(u8, raw, "-v") or std.mem.eql(u8, raw, "-V")) {
            cli.show_version = true;
            continue;
        }
        if (std.mem.eql(u8, raw, "--daemonize") or std.mem.eql(u8, raw, "-f")) {
            cli.daemonize = true;
            continue;
        }
        if (std.mem.eql(u8, raw, "--debug") or std.mem.eql(u8, raw, "-d")) {
            cli.debug = true;
            continue;
        }

        var name: []const u8 = raw;
        var inline_val: ?[]const u8 = null;
        if (std.mem.startsWith(u8, raw, "--")) {
            if (std.mem.findScalar(u8, raw, '=')) |eq| {
                name = raw[0..eq];
                inline_val = raw[eq + 1 ..];
            }
        }

        if (std.mem.eql(u8, name, "--ready-fd")) {
            const v = try nextValue(args, &i, inline_val);
            cli.ready_fd = try parseReadyFd(v);
        } else if (std.mem.eql(u8, name, "--image") or std.mem.eql(u8, name, "-i")) {
            cli.image = try nextValue(args, &i, inline_val);
        } else if (std.mem.eql(u8, name, "--scaling") or std.mem.eql(u8, name, "-s")) {
            const v = try nextValue(args, &i, inline_val);
            cli.scaling = config.parseScaling(v) orelse return error.InvalidScaling;
        } else if (std.mem.eql(u8, name, "--color") or std.mem.eql(u8, name, "-c")) {
            const v = try nextValue(args, &i, inline_val);
            if (config.parseHexColor(v) == null) return error.InvalidColor;
            cli.color = v;
        } else if (std.mem.eql(u8, name, "--config") or std.mem.eql(u8, name, "-C")) {
            cli.config_path = try nextValue(args, &i, inline_val);
        } else if (std.mem.eql(u8, name, "--pam-service")) {
            const v = try nextValue(args, &i, inline_val);
            if (!config.validPamServiceName(v)) return error.InvalidPamService;
            cli.pam_service = v;
        } else if (std.mem.eql(u8, name, "--pam-confdir")) {
            cli.pam_confdir = try nextValue(args, &i, inline_val);
        } else if (std.mem.eql(u8, name, "--preview")) {
            cli.preview_path = try nextValue(args, &i, inline_val);
        } else if (std.mem.eql(u8, name, "--preview-size")) {
            const v = try nextValue(args, &i, inline_val);
            cli.preview_size = parsePreviewSize(v) orelse return error.InvalidPreviewSize;
        } else if (std.mem.eql(u8, name, "--preview-scale")) {
            const v = try nextValue(args, &i, inline_val);
            const n = std.fmt.parseInt(i32, v, 10) catch return error.InvalidPreviewScale;
            if (n < 1 or n > 4) return error.InvalidPreviewScale;
            cli.preview_scale = n;
        } else if (std.mem.eql(u8, name, "--preview-state")) {
            const v = try nextValue(args, &i, inline_val);
            cli.preview_state = ui.parsePreviewState(v) orelse return error.InvalidPreviewState;
        } else {
            return error.UnknownArgument;
        }
    }
    return cli;
}

const help_text =
    \\zwaylocky — ly-inspired Wayland screen locker
    \\
    \\Usage: zwaylocky [OPTIONS]
    \\
    \\Lock options:
    \\  -f, --daemonize         Detach after locking; parent exits 0 once the
    \\                          compositor confirms the session is locked
    \\      --ready-fd FD       Write a newline to FD when the session is locked
    \\  -i, --image PATH        PNG background image
    \\  -s, --scaling MODE      fill | fit | stretch | center (default: fill)
    \\  -c, --color HEX         Background color override (e.g. #1e1e2e)
    \\  -C, --config PATH       ZON config file (default: $XDG_CONFIG_HOME/zwaylocky/config.zon)
    \\      --pam-service NAME  PAM service (default: zwaylocky)
    \\      --pam-confdir DIR   Alternative PAM config directory (testing aid)
    \\  -d, --debug             Log lock/PAM/input diagnostics to stderr
    \\  -h, --help              Show this help and exit
    \\  -v, --version           Show version and exit
    \\
    \\Developer options (no Wayland/PAM needed):
    \\      --preview PATH      Render the UI to a PNG file and exit
    \\      --preview-size WxH  Logical preview size (default: 1920x1080)
    \\      --preview-scale N   Integer scale factor 1-4 (default: 1)
    \\      --preview-state S   unlock | typing | checking | failed | caps |
    \\                          suspend | shutdown | logout | reboot | minimal
    \\
;

fn readHostname(io: Io, buf: []u8) []const u8 {
    const fallback = "linux";
    if (buf.len < fallback.len) return fallback;
    var f = std.Io.Dir.cwd().openFile(io, "/proc/sys/kernel/hostname", .{}) catch return fallback;
    defer f.close(io);
    var rbuf: [256]u8 = undefined;
    var reader = f.readerStreaming(io, &rbuf);
    const data = reader.interface.allocRemaining(std.heap.page_allocator, .limited(256)) catch return fallback;
    defer std.heap.page_allocator.free(data);
    const trimmed = std.mem.trim(u8, data, " \t\r\n");
    if (trimmed.len == 0 or trimmed.len > buf.len) return fallback;
    @memcpy(buf[0..trimmed.len], trimmed);
    return buf[0..trimmed.len];
}

fn loadConfig(
    io: Io,
    gpa: std.mem.Allocator,
    config_arena: std.mem.Allocator,
    env: *const std.process.Environ.Map,
    explicit_path: ?[]const u8,
) !config.Config {
    var path_buf: [512]u8 = undefined;
    const path: ?[]const u8 = if (explicit_path) |p| p else blk: {
        if (env.get("XDG_CONFIG_HOME")) |xdg| {
            break :blk std.mem.print(&path_buf, "{s}/zwaylocky/config.zon", .{xdg}) catch null;
        }
        if (env.get("HOME")) |home| {
            break :blk std.mem.print(&path_buf, "{s}/.config/zwaylocky/config.zon", .{home}) catch null;
        }
        break :blk null;
    };
    const p = path orelse return .{};

    const raw = std.Io.Dir.cwd().readFileAlloc(io, p, gpa, .limited(1024 * 1024)) catch |err| {
        if (explicit_path != null) {
            std.debug.print("zwaylocky: cannot read config {s}: {t}\n", .{ p, err });
            return error.ConfigReadFailed;
        }
        return .{};
    };
    defer gpa.free(raw);
    const source = try config_arena.dupeSentinel(u8, raw, 0);
    return config.parseZonAt(gpa, config_arena, source, p) catch |err| {
        std.debug.print("zwaylocky: invalid config {s}\n", .{p});
        return err;
    };
}

fn applyCliOverrides(cfg: *config.Config, cli: *const Cli) !void {
    if (cli.pam_service) |p| {
        if (!config.validPamServiceName(p)) return error.InvalidPamService;
        cfg.pam_service = p;
    }
    if (cli.pam_confdir) |d| cfg.pam_confdir = d;
    if (cli.image) |p| cfg.background.image = p;
    if (cli.scaling) |s| cfg.background.scaling = s;
    if (cli.color) |c| {
        if (config.parseHexColor(c) == null) return error.InvalidColor;
        cfg.theme.background = c;
    }
}

fn pamServiceExists(io: Io, service: []const u8, confdir: ?[]const u8) bool {
    var path_buf: [640]u8 = undefined;
    const dir = confdir orelse "/etc/pam.d";
    const path = std.mem.print(&path_buf, "{s}/{s}", .{ dir, service }) catch return false;
    var f = std.Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    f.close(io);
    return true;
}

fn runPreview(io: Io, gpa: std.mem.Allocator, env: *const std.process.Environ.Map, cfg: *config.Config, cli: *const Cli) !void {
    const out_path = cli.preview_path orelse return error.MissingPreviewPath;
    var state: ui.UiState = .{};
    ui.applyPreviewState(&state, cfg, cli.preview_state);
    ui.initLocale();

    var now_buf: [64]u8 = undefined;
    var date_buf: [128]u8 = undefined;
    const now_ms = Io.Clock.real.now(io).toMilliseconds();
    const clock = ui.formatDateTime(&now_buf, cfg.time_format, now_ms);
    const date = ui.formatDateTime(&date_buf, cfg.date_format, now_ms);

    const user = env.get("USER") orelse env.get("LOGNAME") orelse "user";
    var host_buf: [128]u8 = undefined;
    const host = readHostname(io, &host_buf);
    var uh_buf: [160]u8 = undefined;
    const user_host = ui.formatUserHost(&uh_buf, user, host);

    const layout = if (cli.preview_state == .minimal) "" else ui.preview_layout_name;
    const texts: ui.RowTexts = .{
        .clock = clock,
        .date = date,
        .login = user_host,
        .layout = layout,
    };

    const lw: i64 = cli.preview_size.w;
    const lh: i64 = cli.preview_size.h;
    const sc: i64 = cli.preview_scale;
    const pw64 = lw * sc;
    const ph64 = lh * sc;
    if (pw64 <= 0 or ph64 <= 0 or pw64 > 16384 or ph64 > 16384) return error.PreviewTooLarge;
    const total64 = pw64 * ph64 * 4;
    if (total64 > 512 * 1024 * 1024) return error.PreviewTooLarge;
    const pw: i32 = @intCast(pw64);
    const ph: i32 = @intCast(ph64);
    const total: usize = @intCast(total64);
    const pixels = try std.heap.page_allocator.alloc(u8, total);
    defer std.heap.page_allocator.free(pixels);

    try render.renderPreview(gpa, pixels.ptr, pw, ph, cli.preview_scale, cfg, &state, texts, out_path);

    var buf: [1024]u8 = undefined;
    var fw = std.Io.File.stdout().writerStreaming(io, &buf);
    const out = &fw.interface;
    try out.print("zwaylocky: wrote preview {s} ({d}x{d}, scale {d}, state {t})\n", .{ out_path, pw, ph, cli.preview_scale, cli.preview_state });
    try out.flush();
}

fn checkSys(rc: usize) !usize {
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed > -4096) return error.SyscallFailed;
    return rc;
}

fn closeRaw(fd: std.posix.fd_t) void {
    _ = linux.close(fd);
}

fn runDaemonized(io: Io, gpa: std.mem.Allocator, env: *const std.process.Environ.Map, cfg: *config.Config, cli: *const Cli) u8 {
    var fds: [2]std.posix.fd_t = undefined;
    const prc = linux.pipe2(&fds, .{ .CLOEXEC = true });
    _ = checkSys(prc) catch {
        std.debug.print("zwaylocky: cannot create daemon status pipe\n", .{});
        return 1;
    };
    const frc = linux.fork();
    const pid = checkSys(frc) catch {
        std.debug.print("zwaylocky: fork failed\n", .{});
        closeRaw(fds[0]);
        closeRaw(fds[1]);
        return 1;
    };
    if (pid == 0) {
        // Child: detach and lock.
        closeRaw(fds[0]);
        _ = linux.setsid();
        const code = lock.run(io, gpa, env, cfg, .{
            .ready_fd = cli.ready_fd,
            .daemon_status_fd = fds[1],
            .debug = cli.debug,
        });
        std.process.exit(code);
    }

    // Parent: wait for the child to report successful locking (or failure/EOF).
    closeRaw(fds[1]);
    var buf: [1]u8 = undefined;
    var got: usize = 0;
    while (true) {
        const n = std.posix.read(fds[0], &buf) catch break;
        if (n == 0) break;
        got = n;
        break;
    }
    closeRaw(fds[0]);
    if (got == 1 and buf[0] == 'L') return 0;
    return 1;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const env = init.environ_map;
    const args = try init.minimal.args.toSlice(arena);

    const cli = parseCli(args) catch |err| {
        var ebuf: [256]u8 = undefined;
        var ew = std.Io.File.stderr().writerStreaming(io, &ebuf);
        switch (err) {
            error.UnknownArgument => try ew.interface.writeAll("zwaylocky: unknown argument (try --help)\n"),
            error.MissingValue => try ew.interface.writeAll("zwaylocky: missing option value (try --help)\n"),
            else => try ew.interface.print("zwaylocky: invalid option value: {s}\n", .{@errorName(err)}),
        }
        try ew.interface.flush();
        std.process.exit(2);
    };

    if (cli.show_help or cli.show_version) {
        var buf: [4096]u8 = undefined;
        var fw = std.Io.File.stdout().writerStreaming(io, &buf);
        const out = &fw.interface;
        if (cli.show_help) {
            try out.writeAll(help_text);
        } else {
            try out.print("zwaylocky {s}\n", .{version});
        }
        try out.flush();
        return;
    }

    var config_arena_inst = std.heap.ArenaAllocator.init(gpa);
    defer config_arena_inst.deinit();
    var cfg = loadConfig(io, gpa, config_arena_inst.allocator(), env, cli.config_path) catch |err| {
        if (err == error.OutOfMemory) return err;
        std.process.exit(1);
    };
    applyCliOverrides(&cfg, &cli) catch |err| {
        std.debug.print("zwaylocky: invalid option: {s}\n", .{@errorName(err)});
        std.process.exit(2);
    };

    if (cli.preview_path != null) {
        runPreview(io, gpa, env, &cfg, &cli) catch |err| {
            std.debug.print("zwaylocky: preview failed: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        };
        return;
    }

    if (!pamServiceExists(io, cfg.pam_service, cfg.pam_confdir)) {
        const dir = cfg.pam_confdir orelse "/etc/pam.d";
        std.debug.print(
            "zwaylocky: PAM service '{s}' not found ({s}/{s}).\n" ++
                "Enable the NixOS module (programs.zwaylocky.enable) to define it, or pass --pam-service NAME (e.g. swaylock).\n",
            .{ cfg.pam_service, dir, cfg.pam_service },
        );
        std.process.exit(1);
    }

    lock.installSignalHandlers();

    if (cli.daemonize) {
        const code = runDaemonized(io, gpa, env, &cfg, &cli);
        std.process.exit(code);
    }

    const code = lock.run(io, gpa, env, &cfg, .{
        .ready_fd = cli.ready_fd,
        .debug = cli.debug,
    });
    std.process.exit(code);
}

// --- tests -------------------------------------------------------------------------

test "parseCli recognizes help, version and lock flags" {
    const help_args = [_][:0]const u8{ "zwaylocky", "--help" };
    try std.testing.expect((try parseCli(&help_args)).show_help);

    const version_args = [_][:0]const u8{ "zwaylocky", "-v" };
    try std.testing.expect((try parseCli(&version_args)).show_version);

    const args = [_][:0]const u8{
        "zwaylocky", "-f",      "--ready-fd", "3",          "-i",            "/tmp/bg.png", "-s",      "fit",
        "-c",        "#123456", "-C",         "/tmp/c.zon", "--pam-service", "swaylock",    "--debug",
    };
    const cli = try parseCli(&args);
    try std.testing.expect(cli.daemonize);
    try std.testing.expectEqual(@as(std.posix.fd_t, 3), cli.ready_fd.?);
    try std.testing.expectEqualStrings("/tmp/bg.png", cli.image.?);
    try std.testing.expectEqual(config.Scaling.fit, cli.scaling.?);
    try std.testing.expectEqualStrings("#123456", cli.color.?);
    try std.testing.expectEqualStrings("/tmp/c.zon", cli.config_path.?);
    try std.testing.expectEqualStrings("swaylock", cli.pam_service.?);
    try std.testing.expect(cli.debug);
    const cdir_args = [_][:0]const u8{ "zwaylocky", "--pam-confdir", "/tmp/pam.d" };
    try std.testing.expectEqualStrings("/tmp/pam.d", (try parseCli(&cdir_args)).pam_confdir.?);

    const eq_args = [_][:0]const u8{ "zwaylocky", "--scaling=center", "--preview-size=1280x720", "--preview-scale=2", "--preview-state=failed" };
    const cli2 = try parseCli(&eq_args);
    try std.testing.expectEqual(config.Scaling.center, cli2.scaling.?);
    try std.testing.expectEqual(@as(i32, 1280), cli2.preview_size.w);
    try std.testing.expectEqual(@as(i32, 720), cli2.preview_size.h);
    try std.testing.expectEqual(@as(i32, 2), cli2.preview_scale);
    try std.testing.expectEqual(ui.PreviewState.failed, cli2.preview_state);

    const bad_args = [_][:0]const u8{ "zwaylocky", "--nope" };
    try std.testing.expectError(error.UnknownArgument, parseCli(&bad_args));
    try std.testing.expectError(error.MissingValue, parseCli(&.{ "zwaylocky", "--image" }));
    try std.testing.expectError(error.InvalidScaling, parseCli(&.{ "zwaylocky", "--scaling", "bogus" }));
    try std.testing.expectError(error.InvalidColor, parseCli(&.{ "zwaylocky", "--color", "red" }));
    try std.testing.expectError(error.InvalidPamService, parseCli(&.{ "zwaylocky", "--pam-service", "../x" }));
    try std.testing.expectError(error.InvalidPreviewSize, parseCli(&.{ "zwaylocky", "--preview-size", "10x10" }));
    try std.testing.expectError(error.InvalidPreviewScale, parseCli(&.{ "zwaylocky", "--preview-scale", "9" }));
    try std.testing.expectError(error.InvalidPreviewState, parseCli(&.{ "zwaylocky", "--preview-state", "nope" }));
    try std.testing.expectError(error.InvalidReadyFd, parseCli(&.{ "zwaylocky", "--ready-fd", "-1" }));
}

test "applyCliOverrides sets config fields" {
    var cfg: config.Config = .{};
    const cli = Cli{
        .image = "/tmp/x.png",
        .scaling = .center,
        .color = "#000000",
        .pam_service = "swaylock",
        .pam_confdir = "/tmp/pam.d",
    };
    try applyCliOverrides(&cfg, &cli);
    try std.testing.expectEqualStrings("/tmp/x.png", cfg.background.image.?);
    try std.testing.expectEqual(config.Scaling.center, cfg.background.scaling);
    try std.testing.expectEqualStrings("#000000", cfg.theme.background);
    try std.testing.expectEqualStrings("swaylock", cfg.pam_service);
    try std.testing.expectEqualStrings("/tmp/pam.d", cfg.pam_confdir.?);
}

test "parsePreviewSize" {
    try std.testing.expectEqual(PreviewSize{ .w = 1920, .h = 1080 }, parsePreviewSize("1920x1080").?);
    try std.testing.expect(parsePreviewSize("1920") == null);
    try std.testing.expect(parsePreviewSize("abcxdef") == null);
    try std.testing.expect(parsePreviewSize("4x4") == null);
}

test {
    _ = @import("config.zig");
    _ = @import("ui.zig");
    _ = @import("background.zig");
    _ = @import("xkb.zig");
    _ = @import("pam.zig");
    _ = @import("wayland.zig");
    _ = @import("render.zig");
    _ = @import("lock.zig");
}
