//! zwaylocky — ly-inspired Wayland screen locker in Zig.
//!
//! M0 scaffold: CLI entry point only. The lock surface, renderer, input,
//! PAM authentication and config modules land in M1–M5 (see doc/milestones.md).

const std = @import("std");

pub const version = "0.1.0";

const Cli = struct {
    show_help: bool = false,
    show_version: bool = false,
};

fn parseCli(args: []const [:0]const u8) !Cli {
    var cli: Cli = .{};
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg: []const u8 = args[i];
        if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            cli.show_help = true;
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-v") or std.mem.eql(u8, arg, "-V")) {
            cli.show_version = true;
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
    \\Options:
    \\  -h, --help          Show this help and exit
    \\  -v, --version       Show version and exit
    \\
    \\M0 scaffold: the full CLI is specified in doc/plan.md and implemented in M1–M5.
    \\
;

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const cli = parseCli(args) catch {
        var ebuf: [256]u8 = undefined;
        var ew = std.Io.File.stderr().writerStreaming(io, &ebuf);
        try ew.interface.print("zwaylocky: unknown argument (try --help)\n", .{});
        try ew.interface.flush();
        std.process.exit(2);
    };

    var buf: [4096]u8 = undefined;
    var fw = std.Io.File.stdout().writerStreaming(io, &buf);
    const out = &fw.interface;
    if (cli.show_help) {
        try out.writeAll(help_text);
    } else if (cli.show_version) {
        try out.print("zwaylocky {s}\n", .{version});
    } else {
        try out.writeAll("zwaylocky: M0 scaffold — locking is not implemented yet (see doc/milestones.md)\n");
    }
    try out.flush();
}

test "parseCli recognizes help and version" {
    const help_args = [_][:0]const u8{ "zwaylocky", "--help" };
    try std.testing.expect((try parseCli(&help_args)).show_help);

    const version_args = [_][:0]const u8{ "zwaylocky", "-v" };
    try std.testing.expect((try parseCli(&version_args)).show_version);

    const bad_args = [_][:0]const u8{ "zwaylocky", "--nope" };
    try std.testing.expectError(error.UnknownArgument, parseCli(&bad_args));
}
