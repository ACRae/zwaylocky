//! ext-session-lock-v1 state machine, per-output lock surfaces, shm buffers,
//! PAM worker coordination and the poll event loop.

const std = @import("std");
const Io = std.Io;
const linux = std.os.linux;
const config = @import("config.zig");
const ui = @import("ui.zig");
const render = @import("render.zig");
const wayland = @import("wayland.zig");
const pam = @import("pam.zig");

pub var stop_requested: std.atomic.Value(bool) = .init(false);

fn onSignal(_: std.posix.SIG) callconv(.c) void {
    stop_requested.store(true, .seq_cst);
}

fn onPipeSignal(_: std.posix.SIG) callconv(.c) void {}

pub fn installSignalHandlers() void {
    const term: std.posix.Sigaction = .{
        .handler = .{ .handler = onSignal },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(std.posix.SIG.TERM, &term, null);
    std.posix.sigaction(std.posix.SIG.INT, &term, null);
    std.posix.sigaction(std.posix.SIG.HUP, &term, null);
    // Ignoring SIGPIPE prevents a closed ready-fd/status pipe from killing a
    // locked client (which would leave the session locked).
    const pipe_act: std.posix.Sigaction = .{
        .handler = .{ .handler = onPipeSignal },
        .mask = std.posix.sigemptyset(),
        .flags = 0,
    };
    std.posix.sigaction(std.posix.SIG.PIPE, &pipe_act, null);
}

pub const Options = struct {
    ready_fd: ?std.posix.fd_t = null,
    daemon_status_fd: ?std.posix.fd_t = null,
    debug: bool = false,
};

const BufferSlot = struct {
    buffer_id: u32 = 0,
    offset: usize = 0,
    in_use: bool = false,
    released: bool = false,
};

const Surface = struct {
    active: bool = false,
    output_id: u32 = 0,
    global_name: u32 = 0,
    surface_id: u32 = 0,
    lock_surface_id: u32 = 0,
    configured: bool = false,
    width: i32 = 0,
    height: i32 = 0,
    scale: i32 = 1,
    buffers_valid: bool = false,
    buf_w: i32 = 0,
    buf_h: i32 = 0,
    buf_scale: i32 = 0,
    mem: ?[]align(std.heap.page_size_min) u8 = null,
    slots: [2]BufferSlot = .{ .{}, .{} },
    next_slot: usize = 0,
    needs_redraw: bool = false,
    pending_realloc: bool = false,
};

fn checkSys(rc: usize) !usize {
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed > -4096) {
        return switch (-signed) {
            4 => error.Interrupted,
            11 => error.WouldBlock,
            else => error.SyscallFailed,
        };
    }
    return rc;
}

fn closeRaw(fd: std.posix.fd_t) void {
    _ = linux.close(fd);
}

fn writeAll(fd: std.posix.fd_t, bytes: []const u8) void {
    var sent: usize = 0;
    while (sent < bytes.len) {
        const rc = linux.write(fd, bytes.ptr + sent, bytes.len - sent);
        const n = checkSys(rc) catch |err| switch (err) {
            error.Interrupted => continue,
            else => return,
        };
        if (n == 0) return;
        sent += n;
    }
}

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

pub const Lock = struct {
    io: Io,
    gpa: std.mem.Allocator,
    env: *const std.process.Environ.Map,
    cfg: *config.Config,
    opts: Options,

    display: wayland.Display,
    surfaces: [16]Surface = @splat(.{}),

    lock_id: u32 = 0,
    locked: bool = false,
    lock_finalized: bool = false,
    done: bool = false,
    exit_code: u8 = 0,

    state: ui.UiState = .{},
    job: pam.Job = .{},
    auth_read_fd: std.posix.fd_t = -1,
    auth_write_fd: std.posix.fd_t = -1,
    auth_pending: bool = false,

    repeat_key: u32 = 0,
    repeat_due_ms: i64 = 0,
    repeat_interval_ms: i64 = 40,

    user_host_buf: [160]u8 = @splat(0),
    clock_buf: [64]u8 = @splat(0),
    date_buf: [128]u8 = @splat(0),
    clock_text: []const u8 = "",
    date_text: []const u8 = "",
    next_tick_ms: i64 = 0,

    fn debug(self: *const Lock, comptime fmt: []const u8, args: anytype) void {
        if (self.opts.debug) std.debug.print("zwaylocky: " ++ fmt ++ "\n", args);
    }

    fn refreshClock(self: *Lock) void {
        const now_ms = Io.Clock.real.now(self.io).toMilliseconds();
        self.clock_text = ui.formatDateTime(&self.clock_buf, self.cfg.time_format, now_ms);
        self.date_text = ui.formatDateTime(&self.date_buf, self.cfg.date_format, now_ms);
        // Wall-clock scheduling: Io.Clock.awake is monotonic and pauses during
        // system suspend, so after wake it would leave the clock stale for up
        // to a minute. Real time advances across suspend; the poll loop's 1 s
        // cap then picks up the missed minute boundary right after wake.
        self.next_tick_ms = ui.nextTickMs(now_ms, self.cfg.time_format);
    }

    fn currentTexts(self: *const Lock) ui.RowTexts {
        return .{
            .clock = self.clock_text,
            .date = self.date_text,
            .login = std.mem.sliceTo(&self.user_host_buf, 0),
            .layout = self.display.keyboard_map.layoutName(),
        };
    }

    fn refreshInputState(self: *Lock) void {
        self.state.caps_lock = self.display.keyboard_map.capsLock();
        const layout = self.display.keyboard_map.layoutName();
        self.debug("input changed: caps={} layout={s}", .{ self.state.caps_lock, layout });
        self.markDirty();
    }

    fn resolveExecutable(self: *Lock, name: []const u8, buf: []u8) ?[]const u8 {
        if (std.mem.findScalar(u8, name, '/') != null) {
            var f = std.Io.Dir.cwd().openFile(self.io, name, .{}) catch return null;
            f.close(self.io);
            return name;
        }
        const path_env = self.env.get("PATH") orelse "/run/current-system/sw/bin:/usr/bin:/bin";
        var it = std.mem.splitScalar(u8, path_env, ':');
        while (it.next()) |dir| {
            if (dir.len == 0) continue;
            const p = std.mem.print(buf, "{s}/{s}", .{ dir, name }) catch continue;
            var f = std.Io.Dir.cwd().openFile(self.io, p, .{}) catch continue;
            f.close(self.io);
            return p;
        }
        return null;
    }

    fn reapChild(io: Io, child_val: std.process.Child) void {
        var child = child_val;
        _ = child.wait(io) catch {};
    }

    fn spawnDetached(self: *Lock, exe_name: []const u8, arg: []const u8) bool {
        var path_buf: [512]u8 = undefined;
        const exe = self.resolveExecutable(exe_name, &path_buf) orelse {
            self.debug("executable not found: {s}", .{exe_name});
            return false;
        };
        var child = std.process.spawn(self.io, .{
            .argv = &.{ exe, arg },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
        }) catch |err| {
            self.debug("spawn {s} failed: {s}", .{ exe_name, @errorName(err) });
            return false;
        };
        const t = std.Thread.spawn(.{}, reapChild, .{ self.io, child }) catch |err| {
            self.debug("reaper spawn failed: {s}", .{@errorName(err)});
            child.kill(self.io);
            return false;
        };
        t.detach();
        return true;
    }

    fn executeAction(self: *Lock) void {
        const action = self.state.action;
        if (action == .unlock) return;
        const started = switch (action) {
            .@"suspend" => self.spawnDetached("systemctl", "suspend"),
            .shutdown => self.spawnDetached("systemctl", "poweroff"),
            .logout => self.spawnDetached("swaymsg", "exit"),
            .reboot => self.spawnDetached("systemctl", "reboot"),
            .unlock => false,
        };
        self.state.resetForAction();
        self.repeat_key = 0;
        if (started) {
            self.debug("action requested: {s}; reset to unlock", .{ui.actionName(action)});
        } else {
            // Surface a failed action on the unlock screen like an auth error.
            self.state.auth_state = .failed;
            self.state.error_message = "action failed to start";
            self.debug("action failed to start: {s}", .{ui.actionName(action)});
        }
        self.markDirty();
    }

    fn markDirty(self: *Lock) void {
        for (&self.surfaces) |*s| {
            if (s.active and s.configured) s.needs_redraw = true;
        }
    }

    fn surfaceByOutputId(self: *Lock, output_id: u32) ?*Surface {
        for (&self.surfaces) |*s| {
            if (s.active and s.output_id == output_id) return s;
        }
        return null;
    }

    fn surfaceByLockSurfaceId(self: *Lock, id: u32) ?*Surface {
        for (&self.surfaces) |*s| {
            if (s.active and s.lock_surface_id == id) return s;
        }
        return null;
    }

    fn surfaceByGlobalName(self: *Lock, name: u32) ?*Surface {
        for (&self.surfaces) |*s| {
            if (s.active and s.global_name == name) return s;
        }
        return null;
    }

    fn outputScale(self: *const Lock, output_id: u32) i32 {
        for (self.display.outputs[0..self.display.output_count]) |out| {
            if (out.id == output_id and out.scale > 0) return out.scale;
        }
        return 1;
    }

    fn createSurfaceForOutput(self: *Lock, output_id: u32, global_name: u32, scale: i32) !void {
        var slot: ?*Surface = null;
        for (&self.surfaces) |*s| {
            if (!s.active) {
                slot = s;
                break;
            }
        }
        const s = slot orelse return error.TooManyOutputs;
        const d = &self.display;
        const surface_id = try d.allocId(.surface);
        var b = wayland.Builder.init(d.compositor_id, wayland.msg.compositor_create_surface);
        try b.putU32(surface_id);
        try d.send(b.finish(), null);

        const lock_surface_id = try d.allocId(.lock_surface);
        b = wayland.Builder.init(self.lock_id, wayland.msg.session_lock_get_lock_surface);
        try b.putU32(lock_surface_id);
        try b.putU32(surface_id);
        try b.putU32(output_id);
        try d.send(b.finish(), null);

        s.* = .{
            .active = true,
            .output_id = output_id,
            .global_name = global_name,
            .surface_id = surface_id,
            .lock_surface_id = lock_surface_id,
            .scale = if (scale > 0) scale else 1,
        };
        self.debug("created lock surface {d} for output {d} (global {d})", .{ lock_surface_id, output_id, global_name });
    }

    fn canRecreateBuffers(s: *const Surface) bool {
        for (s.slots) |slot| {
            if (slot.buffer_id != 0 and slot.in_use and !slot.released) return false;
        }
        return true;
    }

    fn destroyBuffers(self: *Lock, s: *Surface) void {
        const d = &self.display;
        for (&s.slots) |*slot| {
            if (slot.buffer_id != 0) {
                var b = wayland.Builder.init(slot.buffer_id, wayland.msg.buffer_destroy);
                d.send(b.finish(), null) catch {};
                slot.buffer_id = 0;
            }
            slot.offset = 0;
            slot.in_use = false;
            slot.released = false;
        }
        if (s.mem) |mem| {
            std.posix.munmap(mem);
            s.mem = null;
        }
        s.buffers_valid = false;
        s.buf_w = 0;
        s.buf_h = 0;
        s.buf_scale = 0;
        s.next_slot = 0;
    }

    fn createBuffers(self: *Lock, s: *Surface) !void {
        const scale: i32 = if (s.scale > 0) s.scale else 1;
        const w: i32 = s.width * scale;
        const h: i32 = s.height * scale;
        if (w <= 0 or h <= 0) return error.InvalidBufferSize;
        const stride: usize = @intCast(w * 4);
        const buf_bytes: usize = stride * @as(usize, @intCast(h));
        const total = buf_bytes * 2;

        const fd = try std.posix.memfd_create("zwaylocky-lock", 0);
        defer closeRaw(fd);
        _ = try checkSys(linux.ftruncate(fd, @intCast(total)));
        const mem = try std.posix.mmap(
            null,
            total,
            .{ .READ = true, .WRITE = true },
            .{ .TYPE = .SHARED },
            fd,
            0,
        );
        errdefer std.posix.munmap(mem);

        const d = &self.display;
        const pool_id = try d.allocId(.shm_pool);
        var b = wayland.Builder.init(d.shm_id, wayland.msg.shm_create_pool);
        try b.putU32(pool_id);
        try b.putI32(@intCast(total));
        try d.send(b.finish(), fd);

        var i: usize = 0;
        while (i < 2) : (i += 1) {
            const buffer_id = try d.allocId(.buffer);
            b = wayland.Builder.init(pool_id, wayland.msg.shm_pool_create_buffer);
            try b.putU32(buffer_id);
            try b.putI32(@intCast(i * buf_bytes));
            try b.putI32(w);
            try b.putI32(h);
            try b.putI32(@intCast(stride));
            try b.putU32(0); // WL_SHM_FORMAT_ARGB8888
            try d.send(b.finish(), null);
            s.slots[i] = .{
                .buffer_id = buffer_id,
                .offset = i * buf_bytes,
                .in_use = false,
                .released = false,
            };
        }
        b = wayland.Builder.init(pool_id, wayland.msg.shm_pool_destroy);
        try d.send(b.finish(), null);

        s.mem = mem;
        s.buffers_valid = true;
        s.buf_w = w;
        s.buf_h = h;
        s.buf_scale = scale;
        s.next_slot = 0;
    }

    fn drawSurface(self: *Lock, s: *Surface) void {
        if (!s.active or !s.configured) return;
        if (s.pending_realloc) return;
        if (!s.buffers_valid) {
            s.pending_realloc = true;
            s.needs_redraw = true;
            return;
        }
        const mem = s.mem orelse return;
        var slot_index: ?usize = null;
        var i: usize = 0;
        while (i < 2) : (i += 1) {
            const idx = (s.next_slot + i) % 2;
            if (!s.slots[idx].in_use or s.slots[idx].released) {
                slot_index = idx;
                break;
            }
        }
        const idx = slot_index orelse {
            s.needs_redraw = true;
            return;
        };
        const slot = &s.slots[idx];
        const pixels: [*]u8 = mem.ptr + slot.offset;
        var canvas = render.Canvas.init(self.gpa, pixels, s.buf_w, s.buf_h, s.buf_scale, self.cfg.font, self.cfg.font_size) catch |err| {
            self.debug("canvas init failed: {s}", .{@errorName(err)});
            s.needs_redraw = true;
            return;
        };
        defer canvas.deinit();
        render.render(&canvas, self.cfg, &self.state, self.currentTexts());

        const d = &self.display;
        const scale: u32 = @intCast(if (s.buf_scale > 0) s.buf_scale else 1);
        var b = wayland.Builder.init(s.surface_id, wayland.msg.surface_set_buffer_scale);
        b.putI32(@intCast(scale)) catch return;
        d.send(b.finish(), null) catch return;

        b = wayland.Builder.init(s.surface_id, wayland.msg.surface_attach);
        b.putU32(slot.buffer_id) catch return;
        b.putI32(0) catch return;
        b.putI32(0) catch return;
        d.send(b.finish(), null) catch return;

        b = wayland.Builder.init(s.surface_id, wayland.msg.surface_damage);
        b.putI32(0) catch return;
        b.putI32(0) catch return;
        b.putI32(s.width) catch return;
        b.putI32(s.height) catch return;
        d.send(b.finish(), null) catch return;

        b = wayland.Builder.init(s.surface_id, wayland.msg.surface_commit);
        d.send(b.finish(), null) catch return;

        slot.in_use = true;
        slot.released = false;
        s.next_slot = (idx + 1) % 2;
        s.needs_redraw = false;
    }

    fn drawPending(self: *Lock) void {
        for (&self.surfaces) |*s| {
            if (!s.active or !s.configured) continue;
            if (s.pending_realloc) {
                if (!canRecreateBuffers(s)) continue;
                self.destroyBuffers(s);
                s.pending_realloc = false;
                s.needs_redraw = true;
                self.createBuffers(s) catch |err| {
                    self.debug("createBuffers failed: {s}", .{@errorName(err)});
                    s.needs_redraw = true;
                    continue;
                };
            }
            if (s.needs_redraw) self.drawSurface(s);
        }
    }

    fn destroySurface(self: *Lock, s: *Surface) void {
        if (!s.active) return;
        const d = &self.display;
        if (!d.closed) {
            if (s.lock_surface_id != 0) {
                var b = wayland.Builder.init(s.lock_surface_id, wayland.msg.lock_surface_destroy);
                d.send(b.finish(), null) catch {};
            }
            if (s.surface_id != 0) {
                var b = wayland.Builder.init(s.surface_id, wayland.msg.surface_destroy);
                d.send(b.finish(), null) catch {};
            }
            self.destroyBuffers(s);
        } else if (s.mem) |mem| {
            std.posix.munmap(mem);
            s.mem = null;
        }
        s.active = false;
        s.configured = false;
        s.needs_redraw = false;
        s.pending_realloc = false;
    }

    fn cleanupAllSurfaces(self: *Lock) void {
        for (&self.surfaces) |*s| self.destroySurface(s);
    }

    fn startLock(self: *Lock) !void {
        const d = &self.display;
        const lock_id = try d.allocId(.session_lock);
        var b = wayland.Builder.init(d.lock_manager_id, wayland.msg.lock_manager_lock);
        try b.putU32(lock_id);
        try d.send(b.finish(), null);
        self.lock_id = lock_id;

        // Create lock surfaces for all outputs immediately, as the protocol asks.
        var i: usize = 0;
        while (i < d.output_count) : (i += 1) {
            const out = d.outputs[i];
            try self.createSurfaceForOutput(out.id, out.global_name, out.scale);
        }
        self.debug("requested session lock (lock id {d}, {d} output(s))", .{ lock_id, d.output_count });
    }

    fn notifyLocked(self: *Lock) void {
        if (self.opts.ready_fd) |fd| {
            writeAll(fd, "\n");
        }
        if (self.opts.daemon_status_fd) |fd| {
            writeAll(fd, "L");
            closeRaw(fd);
            self.opts.daemon_status_fd = null;
        }
    }

    fn notifyFailure(self: *Lock) void {
        if (self.opts.daemon_status_fd) |fd| {
            closeRaw(fd);
            self.opts.daemon_status_fd = null;
        }
    }

    fn syncExit(self: *Lock) void {
        self.display.syncRoundtrip(1000) catch |err| {
            self.debug("sync before exit failed: {s}", .{@errorName(err)});
        };
    }

    fn leaveUnlocked(self: *Lock) void {
        if (!self.lock_finalized and self.lock_id != 0 and self.locked) {
            const d = &self.display;
            if (!d.closed) {
                var b = wayland.Builder.init(self.lock_id, wayland.msg.session_lock_unlock_and_destroy);
                d.send(b.finish(), null) catch {};
            }
            self.lock_finalized = true;
        }
        self.cleanupAllSurfaces();
        self.syncExit();
        self.done = true;
        self.exit_code = 0;
    }

    fn leaveDeniedOrAborted(self: *Lock) void {
        if (!self.lock_finalized and self.lock_id != 0 and !self.locked) {
            const d = &self.display;
            if (!d.closed) {
                var b = wayland.Builder.init(self.lock_id, wayland.msg.session_lock_destroy);
                d.send(b.finish(), null) catch {};
            }
            self.lock_finalized = true;
        }
        self.cleanupAllSurfaces();
        self.done = true;
        self.exit_code = 1;
        self.notifyFailure();
    }

    fn beginAuth(self: *Lock) void {
        if (self.auth_pending) return;
        if (!self.job.setPassword(self.state.passwordText())) {
            self.state.clearPassword();
            return;
        }
        self.state.clearPassword();
        self.state.auth_state = .checking;
        self.state.input_disabled = true;
        self.auth_pending = true;
        self.repeat_key = 0;
        self.markDirty();

        const thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, pam.workerMain, .{ &self.job, self.auth_write_fd }) catch |err| {
            self.job.clearPassword();
            self.auth_pending = false;
            self.state.input_disabled = false;
            self.state.auth_state = .failed;
            self.state.error_message = "authentication unavailable";
            self.debug("PAM worker spawn failed: {s}", .{@errorName(err)});
            self.markDirty();
            return;
        };
        thread.detach();
        self.debug("PAM attempt started", .{});
    }

    fn handleAuthResult(self: *Lock) void {
        var buf: [4]u8 = undefined;
        const got = std.posix.read(self.auth_read_fd, &buf) catch |err| switch (err) {
            error.WouldBlock => return,
            else => return,
        };
        if (got != 4) return;
        const rc: c_int = @bitCast(std.mem.readInt(i32, &buf, .little));
        self.auth_pending = false;
        if (rc == pam.PAM_SUCCESS) {
            self.debug("PAM authentication succeeded", .{});
            self.state.auth_state = .idle;
            self.state.error_message = "";
            self.leaveUnlocked();
            return;
        }
        self.state.error_message = pam.messageForCode(rc);
        self.state.auth_state = .failed;
        self.state.input_disabled = false;
        self.debug("PAM authentication failed (code {d}: {s})", .{ rc, self.state.error_message });
        self.markDirty();
    }

    fn dispatchKey(self: *Lock, key: u32, is_repeat: bool) ui.KeyOutcome {
        var kbuf: [16]u8 = undefined;
        const text = self.display.keyboard_map.keyText(key, &kbuf);
        const sym = self.display.keyboard_map.oneSym(key);
        const ctrl = self.display.keyboard_map.ctrlActive();
        const outcome = self.state.handleKey(.{ .keysym = sym, .text = text, .ctrl = ctrl, .repeat = is_repeat });
        switch (outcome) {
            .ignored => {},
            .changed => self.markDirty(),
            .submit => self.beginAuth(),
            .confirm_action => self.executeAction(),
        }
        return outcome;
    }

    fn keyRepeatable(self: *Lock, key: u32) bool {
        const map = &self.display.keyboard_map;
        const sym = map.oneSym(key);
        if (sym == ui.keysym_backspace) return true;
        if (sym == ui.keysym_return or sym == ui.keysym_kp_enter or sym == ui.keysym_escape or
            sym == ui.keysym_left or sym == ui.keysym_right) return false;
        if (self.state.action != .unlock or self.state.input_disabled) return false;
        var kbuf: [16]u8 = undefined;
        const text = map.keyText(key, &kbuf);
        if (text.len == 0) return false;
        for (text) |c| {
            if (c < 0x20 or c == 0x7f) return false;
        }
        return true;
    }

    fn startRepeatIfNeeded(self: *Lock, key: u32, outcome: ui.KeyOutcome) void {
        if (outcome == .ignored) return;
        if (!self.keyRepeatable(key)) return;
        const rate: i64 = if (self.display.repeat_rate > 0) self.display.repeat_rate else 25;
        const delay: i64 = if (self.display.repeat_delay >= 0) self.display.repeat_delay else 600;
        self.repeat_interval_ms = @max(10, @divTrunc(1000, rate));
        self.repeat_due_ms = Io.Clock.awake.now(self.io).toMilliseconds() + delay;
        self.repeat_key = key;
    }

    fn tickRepeat(self: *Lock) void {
        if (self.repeat_key == 0) return;
        const now = Io.Clock.awake.now(self.io).toMilliseconds();
        if (now < self.repeat_due_ms) return;
        if (!self.keyRepeatable(self.repeat_key)) {
            self.repeat_key = 0;
            return;
        }
        const outcome = self.dispatchKey(self.repeat_key, true);
        if (outcome == .ignored) {
            self.repeat_key = 0;
            return;
        }
        self.repeat_due_ms = now + self.repeat_interval_ms;
    }

    fn handleKeyEvent(self: *Lock, ev: wayland.Event) void {
        if (ev.payload.len < 16) return;
        const key = std.mem.readInt(u32, ev.payload[8..12], .little);
        const key_state = std.mem.readInt(u32, ev.payload[12..16], .little);
        if (key_state == 0) {
            // Released: stop repeating this key.
            if (key == self.repeat_key) self.repeat_key = 0;
            return;
        }
        // Ignore compositor-generated repeats (state 2): we implement repeat
        // ourselves from wl_keyboard.repeat_info so holding Backspace always
        // deletes continuously and non-repeatable keys (Enter/Esc/arrows) are
        // never repeated.
        if (key_state != 1) return;
        self.repeat_key = 0;

        // Mod+Space (Super+Space) cycles the compositor keyboard layout while
        // locked, matching the sway config binding `input * xkb_switch_layout next`.
        if (self.display.keyboard_map.mod4Active() and self.display.keyboard_map.oneSym(key) == ' ') {
            if (self.spawnDetached("swaymsg", "input * xkb_switch_layout next")) {
                self.debug("keyboard layout cycle requested", .{});
            }
            return;
        }

        const outcome = self.dispatchKey(key, false);
        self.startRepeatIfNeeded(key, outcome);
    }

    fn handleConfigure(self: *Lock, s: *Surface, ev: wayland.Event) void {
        if (ev.payload.len < 12) return;
        const serial = std.mem.readInt(u32, ev.payload[0..4], .little);
        const cw: i32 = @bitCast(std.mem.readInt(u32, ev.payload[4..8], .little));
        const ch: i32 = @bitCast(std.mem.readInt(u32, ev.payload[8..12], .little));

        const d = &self.display;
        var b = wayland.Builder.init(s.lock_surface_id, wayland.msg.lock_surface_ack_configure);
        b.putU32(serial) catch return;
        d.send(b.finish(), null) catch return;

        var w = cw;
        var h = ch;
        if (w <= 0 or h <= 0) {
            if (d.findOutputById(s.output_id)) |out| {
                const sc = if (out.scale > 0) out.scale else 1;
                if (out.mode_w > 0 and out.mode_h > 0) {
                    w = @divTrunc(out.mode_w, sc);
                    h = @divTrunc(out.mode_h, sc);
                }
            }
            if (w <= 0 or h <= 0) {
                w = 1024;
                h = 768;
            }
        }
        const scale = self.outputScale(s.output_id);
        const dims_changed = !s.configured or s.width != w or s.height != h or s.scale != scale;
        s.configured = true;
        s.width = w;
        s.height = h;
        if (s.scale != scale) s.scale = scale;
        if (dims_changed or !s.buffers_valid) {
            s.pending_realloc = true;
            s.needs_redraw = true;
        } else {
            s.needs_redraw = true;
        }
        self.debug("configure {d}x{d}@{d} for surface {d}", .{ w, h, s.scale, s.surface_id });
    }

    fn handleEvent(self: *Lock, ev: wayland.Event) !void {
        const d = &self.display;
        const kind = d.kindOf(ev.object_id);

        if (ev.object_id == self.lock_id and kind == .session_lock) {
            if (ev.opcode == wayland.msg.session_lock_locked) {
                if (!self.locked) {
                    self.locked = true;
                    self.debug("session locked", .{});
                    self.notifyLocked();
                    // Make sure UI is rendered after locked with current state.
                    self.markDirty();
                }
            } else if (ev.opcode == wayland.msg.session_lock_finished) {
                if (self.locked) {
                    self.debug("lock finished while locked (compositor ending lock)", .{});
                    self.leaveUnlocked();
                } else {
                    std.debug.print("zwaylocky: session lock denied (another locker may be active)\n", .{});
                    self.leaveDeniedOrAborted();
                }
            }
            return;
        }

        if (kind == .lock_surface) {
            if (self.surfaceByLockSurfaceId(ev.object_id)) |s| {
                if (ev.opcode == wayland.msg.lock_surface_configure) self.handleConfigure(s, ev);
            }
            return;
        }

        if (kind == .buffer) {
            for (&self.surfaces) |*s| {
                if (!s.active) continue;
                for (&s.slots) |*slot| {
                    if (slot.buffer_id != 0 and slot.buffer_id == ev.object_id) {
                        if (ev.opcode == wayland.msg.buffer_release) {
                            slot.released = true;
                            if (s.pending_realloc and canRecreateBuffers(s)) {
                                self.destroyBuffers(s);
                                s.pending_realloc = false;
                                s.needs_redraw = true;
                                self.createBuffers(s) catch |err| {
                                    self.debug("createBuffers failed on release: {s}", .{@errorName(err)});
                                };
                            }
                        }
                        return;
                    }
                }
            }
            return;
        }

        if (kind == .output) {
            if (d.applyOutputEvent(ev)) |upd| {
                if (upd.scale_changed) {
                    if (self.surfaceByOutputId(upd.output_id)) |s| {
                        const new_scale = self.outputScale(upd.output_id);
                        if (new_scale != s.scale) {
                            s.scale = new_scale;
                            s.pending_realloc = true;
                            s.needs_redraw = true;
                            self.debug("output {d} scale changed to {d}", .{ upd.output_id, new_scale });
                        }
                    }
                }
            }
            return;
        }

        if (kind == .registry) {
            if (ev.opcode == wayland.msg.registry_global) {
                const g = wayland.Display.parseGlobal(ev) orelse return;
                if (std.mem.eql(u8, g.iface, "wl_output")) {
                    const new_id = d.addOutput(g.name, g.version) catch |err| {
                        self.debug("addOutput failed: {s}", .{@errorName(err)});
                        return;
                    };
                    const scale = self.outputScale(new_id);
                    self.createSurfaceForOutput(new_id, g.name, scale) catch |err| {
                        self.debug("createSurfaceForOutput failed: {s}", .{@errorName(err)});
                    };
                    self.debug("output hotplug: global {d} (wm id {d})", .{ g.name, new_id });
                }
            } else if (ev.opcode == wayland.msg.registry_global_remove) {
                if (ev.payload.len >= 4) {
                    const name = std.mem.readInt(u32, ev.payload[0..4], .little);
                    if (self.surfaceByGlobalName(name)) |s| {
                        self.destroySurface(s);
                    }
                    _ = d.removeOutputByGlobal(name);
                    self.debug("output removed: global {d}", .{name});
                }
            }
            return;
        }

        if (d.keyboard_id != 0 and ev.object_id == d.keyboard_id and ev.opcode == wayland.msg.keyboard_key) {
            self.handleKeyEvent(ev);
            return;
        }
    }

    fn runLoop(self: *Lock) !void {
        while (!self.done) {
            const real_now = Io.Clock.real.now(self.io).toMilliseconds();
            if (real_now >= self.next_tick_ms) {
                self.refreshClock();
                if (self.cfg.ui.show_clock or self.cfg.ui.show_date) self.markDirty();
            }
            if (stop_requested.swap(false, .seq_cst) and !self.locked) {
                self.debug("termination signal before lock; aborting", .{});
                self.leaveDeniedOrAborted();
                return;
            }
            self.drawPending();

            const awake_now = Io.Clock.awake.now(self.io).toMilliseconds();
            var timeout_i64: i64 = @max(0, @min(1000, self.next_tick_ms - real_now));
            if (self.repeat_key != 0) {
                const rep_timeout = self.repeat_due_ms - awake_now;
                if (rep_timeout < timeout_i64) timeout_i64 = @max(0, rep_timeout);
            }
            var fds = [_]std.posix.pollfd{
                .{ .fd = self.display.fd, .events = std.posix.POLL.IN, .revents = 0 },
                .{ .fd = self.auth_read_fd, .events = std.posix.POLL.IN, .revents = 0 },
            };
            const ready = std.posix.poll(&fds, @intCast(timeout_i64)) catch |err| {
                if (err == error.SystemResources) continue;
                return err;
            };
            if (ready > 0) {
                if (fds[0].revents & (std.posix.POLL.IN | std.posix.POLL.HUP | std.posix.POLL.ERR) != 0) {
                    while (!self.done) {
                        const maybe_ev = try self.display.nextEvent();
                        const ev = maybe_ev orelse break;
                        try self.handleEvent(ev);
                    }
                }
                if (!self.done and (fds[1].revents & std.posix.POLL.IN) != 0) {
                    self.handleAuthResult();
                }
            }
            if (self.done) break;
            self.tickRepeat();
            if (self.done) break;
            if (self.display.takeInputChanged()) self.refreshInputState();
            self.drawPending();
        }
    }

    pub fn deinit(self: *Lock) void {
        // If we never became locked, clean up the lock object with destroy (not
        // unlock) and destroy surfaces. If we are locked and leave abnormally
        // (e.g. Wayland display error), do NOT send unlock: the compositor keeps
        // the session locked by protocol.
        if (!self.lock_finalized and self.lock_id != 0 and !self.locked) {
            if (!self.display.closed) {
                var b = wayland.Builder.init(self.lock_id, wayland.msg.session_lock_destroy);
                self.display.send(b.finish(), null) catch {};
            }
            self.lock_finalized = true;
        }
        if (!self.locked) self.cleanupAllSurfaces();
        if (self.opts.daemon_status_fd) |fd| {
            closeRaw(fd);
            self.opts.daemon_status_fd = null;
        }
        if (self.auth_read_fd >= 0) {
            closeRaw(self.auth_read_fd);
            self.auth_read_fd = -1;
        }
        if (self.auth_write_fd >= 0) {
            closeRaw(self.auth_write_fd);
            self.auth_write_fd = -1;
        }
        self.display.deinit();
    }
};

fn friendlyWaylandError(err: anyerror) []const u8 {
    return switch (err) {
        error.NoWayland => "WAYLAND_DISPLAY/XDG_RUNTIME_DIR not set",
        error.MissingWaylandGlobals => "compositor lacks wl_compositor/wl_shm/wl_seat or ext-session-lock-v1",
        error.NoKeyboard => "seat has no keyboard",
        error.WaylandTimeout => "Wayland roundtrip timed out",
        else => @errorName(err),
    };
}

pub fn run(io: Io, gpa: std.mem.Allocator, env: *const std.process.Environ.Map, cfg: *config.Config, opts: Options) u8 {
    const display = wayland.Display.connect(gpa, io, env) catch |err| {
        std.debug.print("zwaylocky: cannot connect to Wayland: {s}\n", .{friendlyWaylandError(err)});
        if (opts.daemon_status_fd) |fd| closeRaw(fd);
        return 1;
    };

    var self = Lock{
        .io = io,
        .gpa = gpa,
        .env = env,
        .cfg = cfg,
        .opts = opts,
        .display = display,
    };
    defer self.deinit();

    const user = env.get("USER") orelse env.get("LOGNAME") orelse "user";
    if (!self.job.setService(cfg.pam_service) or !self.job.setUsername(user)) {
        std.debug.print("zwaylocky: invalid PAM service or username\n", .{});
        self.notifyFailure();
        return 1;
    }
    if (cfg.pam_confdir) |dir| {
        if (!self.job.setConfdir(dir)) {
            std.debug.print("zwaylocky: invalid PAM config directory\n", .{});
            self.notifyFailure();
            return 1;
        }
    }
    var host_buf: [128]u8 = undefined;
    const host = readHostname(io, &host_buf);
    const uh = ui.formatUserHost(&self.user_host_buf, user, host);
    if (uh.len == 0) {
        _ = ui.formatUserHost(&self.user_host_buf, "user", "linux");
    }

    var pipe_fds: [2]std.posix.fd_t = undefined;
    const prc = linux.pipe2(&pipe_fds, .{ .NONBLOCK = true, .CLOEXEC = true });
    _ = checkSys(prc) catch {
        std.debug.print("zwaylocky: cannot create auth pipe\n", .{});
        self.notifyFailure();
        return 1;
    };
    self.auth_read_fd = pipe_fds[0];
    self.auth_write_fd = pipe_fds[1];

    ui.initLocale();
    self.refreshClock();
    self.refreshInputState(); // picks up keymap/modifiers already processed during bootstrap

    if (stop_requested.swap(false, .seq_cst)) {
        self.leaveDeniedOrAborted();
        return self.exit_code;
    }

    self.startLock() catch |err| {
        std.debug.print("zwaylocky: cannot create session lock: {s}\n", .{friendlyWaylandError(err)});
        self.leaveDeniedOrAborted();
        return self.exit_code;
    };

    self.runLoop() catch |err| {
        if (err == error.EndOfStream) {
            if (self.locked) {
                self.debug("compositor connection closed while locked", .{});
            } else {
                std.debug.print("zwaylocky: compositor connection closed before locking\n", .{});
            }
        } else {
            std.debug.print("zwaylocky: Wayland event loop error: {s}\n", .{friendlyWaylandError(err)});
        }
        if (self.opts.daemon_status_fd) |fd| {
            closeRaw(fd);
            self.opts.daemon_status_fd = null;
        }
        return 1;
    };
    return self.exit_code;
}
