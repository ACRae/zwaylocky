//! Minimal raw Wayland client for zwaylocky.
//!
//! Covers wl_display/wl_registry, wl_compositor, wl_shm, wl_seat/pointer/keyboard,
//! wl_output and ext_session_lock_manager_v1/ext_session_lock_v1/
//! ext_session_lock_surface_v1. No libwayland dependency.

const std = @import("std");
const Io = std.Io;
const linux = std.os.linux;
const xkb = @import("xkb.zig");

pub const ObjectKind = enum {
    unknown,
    display,
    registry,
    callback,
    compositor,
    shm,
    shm_pool,
    buffer,
    surface,
    seat,
    pointer,
    keyboard,
    output,
    lock_manager,
    session_lock,
    lock_surface,
};

pub const msg = struct {
    pub const display_sync: u16 = 0;
    pub const display_get_registry: u16 = 1;
    pub const display_error: u16 = 0;
    pub const display_delete_id: u16 = 1;

    pub const registry_bind: u16 = 0;
    pub const registry_global: u16 = 0;
    pub const registry_global_remove: u16 = 1;

    pub const callback_done: u16 = 0;

    pub const compositor_create_surface: u16 = 0;

    pub const shm_create_pool: u16 = 0;
    pub const shm_pool_create_buffer: u16 = 0;
    pub const shm_pool_destroy: u16 = 1;

    pub const buffer_destroy: u16 = 0;
    pub const buffer_release: u16 = 0;

    pub const surface_destroy: u16 = 0;
    pub const surface_attach: u16 = 1;
    pub const surface_damage: u16 = 2;
    pub const surface_commit: u16 = 6;
    pub const surface_set_buffer_scale: u16 = 8;

    pub const seat_get_pointer: u16 = 0;
    pub const seat_get_keyboard: u16 = 1;
    pub const seat_capabilities: u16 = 0;

    pub const pointer_set_cursor: u16 = 0;
    pub const pointer_enter: u16 = 0;

    pub const keyboard_keymap: u16 = 0;
    pub const keyboard_key: u16 = 3;
    pub const keyboard_modifiers: u16 = 4;
    pub const keyboard_repeat_info: u16 = 5;

    pub const output_release: u16 = 0;
    pub const output_geometry: u16 = 0;
    pub const output_mode: u16 = 1;
    pub const output_done: u16 = 2;
    pub const output_scale: u16 = 3;
    pub const output_name: u16 = 4;
    pub const output_description: u16 = 5;

    pub const lock_manager_destroy: u16 = 0;
    pub const lock_manager_lock: u16 = 1;

    pub const session_lock_destroy: u16 = 0;
    pub const session_lock_get_lock_surface: u16 = 1;
    pub const session_lock_unlock_and_destroy: u16 = 2;
    pub const session_lock_locked: u16 = 0;
    pub const session_lock_finished: u16 = 1;

    pub const lock_surface_destroy: u16 = 0;
    pub const lock_surface_ack_configure: u16 = 1;
    pub const lock_surface_configure: u16 = 0;
};

pub const Builder = struct {
    buf: [512]u8 = undefined,
    len: usize = 8,
    object_id: u32,
    opcode: u16,

    pub fn init(object_id: u32, opcode: u16) Builder {
        return .{ .object_id = object_id, .opcode = opcode };
    }

    pub fn putU32(self: *Builder, value: u32) !void {
        if (self.len + 4 > self.buf.len) return error.MessageTooLong;
        std.mem.writeInt(u32, self.buf[self.len..][0..4], value, .little);
        self.len += 4;
    }

    pub fn putI32(self: *Builder, value: i32) !void {
        return self.putU32(@bitCast(value));
    }

    pub fn string(self: *Builder, value: []const u8) !void {
        const with_nul = value.len + 1;
        const padded = std.mem.alignForward(usize, with_nul, 4);
        if (self.len + 4 + padded > self.buf.len) return error.MessageTooLong;
        try self.putU32(@intCast(with_nul));
        @memcpy(self.buf[self.len .. self.len + value.len], value);
        self.buf[self.len + value.len] = 0;
        if (padded > with_nul) @memset(self.buf[self.len + with_nul .. self.len + padded], 0);
        self.len += padded;
    }

    pub fn finish(self: *Builder) []const u8 {
        std.mem.writeInt(u32, self.buf[0..4], self.object_id, .little);
        const size_opcode: u32 = (@as(u32, @intCast(self.len)) << 16) | self.opcode;
        std.mem.writeInt(u32, self.buf[4..8], size_opcode, .little);
        return self.buf[0..self.len];
    }
};

pub const Event = struct {
    object_id: u32,
    opcode: u16,
    payload: []u8,
};

pub const Output = struct {
    id: u32 = 0,
    global_name: u32 = 0,
    version: u32 = 1,
    scale: i32 = 1,
    mode_w: i32 = 0,
    mode_h: i32 = 0,
    done: bool = false,
};

pub const OutputUpdate = struct {
    output_id: u32,
    scale_changed: bool = false,
    done: bool = false,
};

fn checkSyscall(rc: usize) !usize {
    const signed: isize = @bitCast(rc);
    if (signed < 0 and signed > -4096) {
        return switch (-signed) {
            4 => error.Interrupted,
            11 => error.WouldBlock,
            32 => error.BrokenPipe,
            104 => error.ConnectionReset,
            else => error.SyscallFailed,
        };
    }
    return rc;
}

fn closeFd(fd: std.posix.fd_t) void {
    _ = linux.close(fd);
}

/// Maps a compositor keymap fd and copies it into a NUL-terminated buffer.
/// The passed memfd's shared file offset is often at EOF (the compositor just
/// wrote the keymap), so read() returns 0; mmap ignores the file offset.
fn readKeymapMapAlloc(gpa: std.mem.Allocator, fd: std.posix.fd_t, size: u32) ![:0]u8 {
    const len: usize = @intCast(size);
    const map = try std.posix.mmap(
        null,
        len,
        .{ .READ = true },
        .{ .TYPE = .PRIVATE },
        fd,
        0,
    );
    defer std.posix.munmap(map);
    const buf = try gpa.alloc(u8, len + 1);
    errdefer gpa.free(buf);
    @memcpy(buf[0..len], map[0..len]);
    buf[len] = 0;
    return buf[0..len :0];
}

pub const Display = struct {
    io: Io,
    gpa: std.mem.Allocator,
    stream: Io.net.Stream,
    fd: std.posix.fd_t,

    next_id: u32 = 2,
    free_ids: [128]u32 = undefined,
    free_count: usize = 0,
    objects: [512]ObjectKind = @splat(.unknown),

    registry_id: u32 = 0,
    compositor_id: u32 = 0,
    shm_id: u32 = 0,
    seat_id: u32 = 0,
    lock_manager_id: u32 = 0,
    pointer_id: u32 = 0,
    keyboard_id: u32 = 0,

    outputs: [16]Output = @splat(.{}),
    output_count: usize = 0,

    buf: [16384]u8 = undefined,
    buf_pos: usize = 0,
    buf_len: usize = 0,
    pending_fds: [8]std.posix.fd_t = undefined,
    pending_fd_count: usize = 0,
    closed: bool = false,
    keyboard_map: xkb.Keyboard = .{},
    input_changed: bool = false,
    repeat_rate: i32 = 0,
    repeat_delay: i32 = 600,

    pub fn connect(gpa: std.mem.Allocator, io: Io, env: *const std.process.Environ.Map) !Display {
        const runtime = env.get("XDG_RUNTIME_DIR") orelse return error.NoWayland;
        const display_name = env.get("WAYLAND_DISPLAY") orelse "wayland-0";
        var path_buf: [256]u8 = undefined;
        const path = if (display_name.len > 0 and display_name[0] == '/')
            display_name
        else
            try std.mem.print(&path_buf, "{s}/{s}", .{ runtime, display_name });

        const addr = try Io.net.UnixAddress.init(path);
        const stream = try addr.connect(io);
        var d = Display{
            .io = io,
            .gpa = gpa,
            .stream = stream,
            .fd = stream.socket.handle,
        };
        errdefer d.closeConnection();
        d.objects[1] = .display;
        try d.bootstrap();
        return d;
    }

    fn closeConnection(self: *Display) void {
        self.stream.close(self.io);
        self.closed = true;
        for (self.pending_fds[0..self.pending_fd_count]) |fd| closeFd(fd);
        self.pending_fd_count = 0;
    }

    pub fn deinit(self: *Display) void {
        self.closeConnection();
        self.keyboard_map.deinit();
    }

    pub fn takeInputChanged(self: *Display) bool {
        const v = self.input_changed;
        self.input_changed = false;
        return v;
    }

    fn loadKeymapFd(self: *Display, fd: std.posix.fd_t, format: u32, size: u32) void {
        defer closeFd(fd);
        if (format != 1 or size == 0 or size > 2 * 1024 * 1024) return;
        const text = readKeymapMapAlloc(self.gpa, fd, size) catch return;
        defer self.gpa.free(text);
        self.keyboard_map.loadKeymap(text);
        self.input_changed = true;
    }

    pub fn allocId(self: *Display, kind: ObjectKind) !u32 {
        const id: u32 = if (self.free_count > 0) blk: {
            self.free_count -= 1;
            break :blk self.free_ids[self.free_count];
        } else blk: {
            const next = self.next_id;
            if (next >= self.objects.len) return error.TooManyObjects;
            self.next_id += 1;
            break :blk next;
        };
        self.objects[id] = kind;
        return id;
    }

    fn releaseId(self: *Display, id: u32) void {
        if (id < self.objects.len) self.objects[id] = .unknown;
        if (self.free_count < self.free_ids.len) {
            self.free_ids[self.free_count] = id;
            self.free_count += 1;
        }
    }

    pub fn kindOf(self: *const Display, id: u32) ObjectKind {
        if (id < self.objects.len) return self.objects[id];
        return .unknown;
    }

    pub fn send(self: *Display, bytes: []const u8, pass_fd: ?std.posix.fd_t) !void {
        var msg_hdr: linux.msghdr_const = .{
            .name = null,
            .namelen = 0,
            .iov = undefined,
            .iovlen = 1,
            .control = null,
            .controllen = 0,
            .flags = 0,
        };
        const cmsg_align = comptime @alignOf(c_long);
        const fd_offset = comptime std.mem.alignForward(usize, @sizeOf(linux.cmsghdr), cmsg_align);
        const cmsg_len = comptime fd_offset + @sizeOf(i32);
        const cmsg_space = comptime fd_offset + std.mem.alignForward(usize, @sizeOf(i32), cmsg_align);
        var ctrl: [cmsg_space]u8 align(cmsg_align) = @splat(0);
        if (pass_fd) |pfd| {
            const hdr: *align(cmsg_align) linux.cmsghdr = @ptrCast(@alignCast(&ctrl));
            hdr.* = .{
                .len = cmsg_len,
                .level = linux.SOL.SOCKET,
                .type = linux.SCM.RIGHTS,
            };
            std.mem.writeInt(i32, ctrl[fd_offset..][0..4], pfd, .native);
        }

        var sent: usize = 0;
        while (sent < bytes.len) {
            var iov_arr = [_]std.posix.iovec_const{.{
                .base = bytes.ptr + sent,
                .len = bytes.len - sent,
            }};
            msg_hdr.iov = &iov_arr;
            if (sent == 0 and pass_fd != null) {
                msg_hdr.control = &ctrl;
                msg_hdr.controllen = cmsg_space;
            } else {
                msg_hdr.control = null;
                msg_hdr.controllen = 0;
            }
            const rc = linux.sendmsg(self.fd, &msg_hdr, std.posix.MSG.NOSIGNAL);
            const n = checkSyscall(rc) catch |err| switch (err) {
                error.Interrupted => continue,
                else => return err,
            };
            if (n == 0) return error.ShortWrite;
            sent += n;
        }
    }

    fn parseCmsgFds(self: *Display, ctrl: []u8, controllen: usize) void {
        const cmsg_align = @alignOf(c_long);
        const hdr_align = std.mem.alignForward(usize, @sizeOf(linux.cmsghdr), cmsg_align);
        var off: usize = 0;
        while (off + hdr_align <= controllen and off + hdr_align <= ctrl.len) {
            const hdr: *align(cmsg_align) linux.cmsghdr = @ptrCast(@alignCast(&ctrl[off]));
            if (hdr.level == linux.SOL.SOCKET and hdr.type == linux.SCM.RIGHTS) {
                if (hdr.len < hdr_align) break;
                const data_bytes = hdr.len - hdr_align;
                const count = data_bytes / @sizeOf(i32);
                var i: usize = 0;
                while (i < count and self.pending_fd_count < self.pending_fds.len) : (i += 1) {
                    const raw = std.mem.readInt(i32, ctrl[off + hdr_align + i * 4 ..][0..4], .native);
                    self.pending_fds[self.pending_fd_count] = @intCast(raw);
                    self.pending_fd_count += 1;
                }
            }
            if (hdr.len == 0) break;
            const step = std.mem.alignForward(usize, hdr.len, cmsg_align);
            if (step == 0) break;
            off += step;
        }
    }

    fn fill(self: *Display) !bool {
        if (self.buf_pos > 0) {
            const remaining = self.buf_len - self.buf_pos;
            if (remaining > 0) std.mem.copyForwards(u8, self.buf[0..remaining], self.buf[self.buf_pos..self.buf_len]);
            self.buf_pos = 0;
            self.buf_len = remaining;
        }
        if (self.buf_len == self.buf.len) return error.BufferFull;

        var iov_arr = [_]std.posix.iovec{.{
            .base = self.buf[self.buf_len..].ptr,
            .len = self.buf.len - self.buf_len,
        }};
        var ctrl: [256]u8 align(@alignOf(c_long)) = @splat(0);
        var msg_hdr: linux.msghdr = .{
            .name = null,
            .namelen = 0,
            .iov = &iov_arr,
            .iovlen = 1,
            .control = &ctrl,
            .controllen = ctrl.len,
            .flags = 0,
        };
        const rc = linux.recvmsg(self.fd, &msg_hdr, std.posix.MSG.DONTWAIT);
        const n = checkSyscall(rc) catch |err| switch (err) {
            error.Interrupted => return self.fill(),
            error.WouldBlock => return false,
            error.BrokenPipe, error.ConnectionReset => return error.EndOfStream,
            else => return err,
        };
        if (n == 0) {
            self.closed = true;
            return error.EndOfStream;
        }
        self.buf_len += n;
        self.parseCmsgFds(&ctrl, msg_hdr.controllen);
        return true;
    }

    fn hideCursor(self: *Display, serial: u32) void {
        if (self.pointer_id == 0) return;
        var b = Builder.init(self.pointer_id, msg.pointer_set_cursor);
        b.putU32(serial) catch return;
        b.putU32(0) catch return; // null surface hides the cursor
        b.putI32(0) catch return;
        b.putI32(0) catch return;
        self.send(b.finish(), null) catch {};
    }

    fn ensureDevices(self: *Display, capabilities: u32) !void {
        if (self.seat_id == 0) return;
        if ((capabilities & 1) != 0 and self.pointer_id == 0) {
            const id = try self.allocId(.pointer);
            var b = Builder.init(self.seat_id, msg.seat_get_pointer);
            try b.putU32(id);
            try self.send(b.finish(), null);
            self.pointer_id = id;
        }
        if ((capabilities & 2) != 0 and self.keyboard_id == 0) {
            const id = try self.allocId(.keyboard);
            var b = Builder.init(self.seat_id, msg.seat_get_keyboard);
            try b.putU32(id);
            try self.send(b.finish(), null);
            self.keyboard_id = id;
        }
    }

    /// Returns the next non-swallowed Wayland event. Display delete_id, seat
    /// capabilities, keyboard keymap/modifiers/repeat_info and all pointer
    /// events are handled internally.
    pub fn nextEvent(self: *Display) !?Event {
        while (true) {
            if (self.buf_len - self.buf_pos < 8) {
                const got = try self.fill();
                if (!got) return null;
                if (self.buf_len - self.buf_pos < 8) continue;
            }
            const obj_id = std.mem.readInt(u32, self.buf[self.buf_pos..][0..4], .little);
            const size_opcode = std.mem.readInt(u32, self.buf[self.buf_pos + 4 ..][0..4], .little);
            const size: usize = size_opcode >> 16;
            const opcode: u16 = @truncate(size_opcode & 0xffff);
            if (size < 8 or size % 4 != 0) return error.BadMessage;
            if (self.buf_len - self.buf_pos < size) {
                const got = try self.fill();
                if (!got) return null;
                continue;
            }
            const payload = self.buf[self.buf_pos + 8 .. self.buf_pos + size];
            self.buf_pos += size;
            const kind = self.kindOf(obj_id);

            if (kind == .display) {
                if (opcode == msg.display_delete_id) {
                    if (payload.len >= 4) {
                        const id = std.mem.readInt(u32, payload[0..4], .little);
                        self.releaseId(id);
                    }
                    continue;
                }
                return error.WaylandDisplayError;
            }
            if (kind == .seat) {
                if (opcode == msg.seat_capabilities and payload.len >= 4) {
                    const caps = std.mem.readInt(u32, payload[0..4], .little);
                    try self.ensureDevices(caps);
                }
                continue;
            }
            if (kind == .pointer) {
                if (opcode == msg.pointer_enter and payload.len >= 4) {
                    const serial = std.mem.readInt(u32, payload[0..4], .little);
                    self.hideCursor(serial);
                }
                continue;
            }
            if (kind == .keyboard) {
                if (opcode == msg.keyboard_keymap) {
                    var keymap_fd: ?std.posix.fd_t = null;
                    if (self.pending_fd_count > 0) {
                        keymap_fd = self.pending_fds[0];
                        var i: usize = 1;
                        while (i < self.pending_fd_count) : (i += 1) {
                            self.pending_fds[i - 1] = self.pending_fds[i];
                        }
                        self.pending_fd_count -= 1;
                    }
                    const keymap_format: u32 = if (payload.len >= 4) std.mem.readInt(u32, payload[0..4], .little) else 0;
                    const keymap_size: u32 = if (payload.len >= 8) std.mem.readInt(u32, payload[4..8], .little) else 0;
                    if (keymap_fd) |fd| self.loadKeymapFd(fd, keymap_format, keymap_size);
                    continue;
                }
                if (opcode == msg.keyboard_modifiers) {
                    if (payload.len >= 20) {
                        const depressed = std.mem.readInt(u32, payload[4..8], .little);
                        const latched = std.mem.readInt(u32, payload[8..12], .little);
                        const locked = std.mem.readInt(u32, payload[12..16], .little);
                        const group = std.mem.readInt(u32, payload[16..20], .little);
                        self.keyboard_map.updateModifiers(depressed, latched, locked, group);
                        self.input_changed = true;
                    }
                    continue;
                }
                if (opcode == msg.keyboard_repeat_info) {
                    if (payload.len >= 8) {
                        self.repeat_rate = @bitCast(std.mem.readInt(u32, payload[0..4], .little));
                        self.repeat_delay = @bitCast(std.mem.readInt(u32, payload[4..8], .little));
                    }
                    continue;
                }
                if (opcode == msg.keyboard_key) {
                    return .{ .object_id = obj_id, .opcode = opcode, .payload = payload };
                }
                continue;
            }
            return .{ .object_id = obj_id, .opcode = opcode, .payload = payload };
        }
    }

    pub fn findOutputById(self: *Display, id: u32) ?*Output {
        var i: usize = 0;
        while (i < self.output_count) : (i += 1) {
            if (self.outputs[i].id == id) return &self.outputs[i];
        }
        return null;
    }

    pub fn findOutputByGlobal(self: *const Display, global_name: u32) ?usize {
        var i: usize = 0;
        while (i < self.output_count) : (i += 1) {
            if (self.outputs[i].global_name == global_name) return i;
        }
        return null;
    }

    fn bind(self: *Display, name: u32, iface: []const u8, version: u32, id: u32) !void {
        if (self.registry_id == 0) return error.NoRegistry;
        var b = Builder.init(self.registry_id, msg.registry_bind);
        try b.putU32(name);
        try b.string(iface);
        try b.putU32(version);
        try b.putU32(id);
        try self.send(b.finish(), null);
    }

    pub fn addOutput(self: *Display, global_name: u32, server_version: u32) !u32 {
        if (self.output_count >= self.outputs.len) return error.TooManyOutputs;
        const id = try self.allocId(.output);
        const version = @min(server_version, 4);
        errdefer self.releaseId(id);
        try self.bind(global_name, "wl_output", version, id);
        self.outputs[self.output_count] = .{
            .id = id,
            .global_name = global_name,
            .version = version,
            .done = version < 2,
        };
        self.output_count += 1;
        return id;
    }

    /// Removes an output by registry global name and sends wl_output.release.
    pub fn removeOutputByGlobal(self: *Display, global_name: u32) ?u32 {
        const idx = self.findOutputByGlobal(global_name) orelse return null;
        const out = self.outputs[idx];
        if (out.version >= 3) {
            var b = Builder.init(out.id, msg.output_release);
            self.send(b.finish(), null) catch {};
        }
        var i = idx;
        while (i + 1 < self.output_count) : (i += 1) {
            self.outputs[i] = self.outputs[i + 1];
        }
        self.output_count -= 1;
        return out.id;
    }

    pub fn applyOutputEvent(self: *Display, ev: Event) ?OutputUpdate {
        const out = self.findOutputById(ev.object_id) orelse return null;
        switch (ev.opcode) {
            msg.output_mode => {
                if (ev.payload.len >= 12) {
                    const flags = std.mem.readInt(u32, ev.payload[0..4], .little);
                    const w: i32 = @bitCast(std.mem.readInt(u32, ev.payload[4..8], .little));
                    const h: i32 = @bitCast(std.mem.readInt(u32, ev.payload[8..12], .little));
                    if ((flags & 1) != 0 and w > 0 and h > 0) {
                        out.mode_w = w;
                        out.mode_h = h;
                    }
                }
            },
            msg.output_done => {
                out.done = true;
                return .{ .output_id = out.id, .done = true };
            },
            msg.output_scale => {
                if (ev.payload.len >= 4) {
                    const raw = std.mem.readInt(u32, ev.payload[0..4], .little);
                    const s: i32 = @intCast(@min(raw, 16));
                    if (s > 0 and s != out.scale) {
                        out.scale = s;
                        return .{ .output_id = out.id, .scale_changed = true };
                    }
                }
            },
            else => {},
        }
        return null;
    }

    pub const GlobalEvent = struct {
        name: u32,
        iface: []const u8,
        version: u32,
    };

    pub fn parseGlobal(ev: Event) ?GlobalEvent {
        if (ev.payload.len < 8) return null;
        var pos: usize = 0;
        const name = std.mem.readInt(u32, ev.payload[pos..][0..4], .little);
        pos += 4;
        const slen = std.mem.readInt(u32, ev.payload[pos..][0..4], .little);
        pos += 4;
        if (pos + slen > ev.payload.len or slen == 0) return null;
        const iface_bytes = ev.payload[pos .. pos + slen];
        const iface = if (iface_bytes[iface_bytes.len - 1] == 0)
            iface_bytes[0 .. iface_bytes.len - 1]
        else
            iface_bytes;
        const padded = std.mem.alignForward(usize, slen, 4);
        if (pos + padded + 4 > ev.payload.len) return null;
        const version = std.mem.readInt(u32, ev.payload[pos + padded ..][0..4], .little);
        return .{ .name = name, .iface = iface, .version = version };
    }

    fn handleBootstrapEvent(self: *Display, ev: Event) !void {
        const kind = self.kindOf(ev.object_id);
        if (kind == .registry and ev.opcode == msg.registry_global) {
            const g = parseGlobal(ev) orelse return;
            if (std.mem.eql(u8, g.iface, "wl_compositor")) {
                const id = try self.allocId(.compositor);
                const version = @min(g.version, 4);
                try self.bind(g.name, g.iface, version, id);
                self.compositor_id = id;
            } else if (std.mem.eql(u8, g.iface, "wl_shm")) {
                const id = try self.allocId(.shm);
                try self.bind(g.name, g.iface, @min(g.version, 1), id);
                self.shm_id = id;
            } else if (std.mem.eql(u8, g.iface, "wl_seat")) {
                const id = try self.allocId(.seat);
                try self.bind(g.name, g.iface, @min(g.version, 4), id);
                self.seat_id = id;
            } else if (std.mem.eql(u8, g.iface, "ext_session_lock_manager_v1")) {
                const id = try self.allocId(.lock_manager);
                try self.bind(g.name, g.iface, @min(g.version, 1), id);
                self.lock_manager_id = id;
            } else if (std.mem.eql(u8, g.iface, "wl_output")) {
                _ = try self.addOutput(g.name, g.version);
            }
        } else if (kind == .output) {
            _ = self.applyOutputEvent(ev);
        }
    }

    fn waitCallback(self: *Display, cb: u32, timeout_ms: i32, route_bootstrap: bool) !void {
        const deadline = Io.Clock.awake.now(self.io).toMilliseconds() + timeout_ms;
        while (true) {
            while (try self.nextEvent()) |ev| {
                if (ev.object_id == cb and ev.opcode == msg.callback_done) return;
                if (route_bootstrap) try self.handleBootstrapEvent(ev);
            }
            const now = Io.Clock.awake.now(self.io).toMilliseconds();
            if (now >= deadline) return error.WaylandTimeout;
            var fds = [_]std.posix.pollfd{.{ .fd = self.fd, .events = std.posix.POLL.IN, .revents = 0 }};
            _ = try std.posix.poll(&fds, @intCast(@min(deadline - now, 100)));
        }
    }

    fn sendSync(self: *Display) !u32 {
        const cb = try self.allocId(.callback);
        var b = Builder.init(1, msg.display_sync);
        try b.putU32(cb);
        try self.send(b.finish(), null);
        return cb;
    }

    /// Roundtrip used after unlock_and_destroy; ignores all other events.
    pub fn syncRoundtrip(self: *Display, timeout_ms: i32) !void {
        const cb = try self.sendSync();
        try self.waitCallback(cb, timeout_ms, false);
    }

    fn bootstrap(self: *Display) !void {
        const registry_id = try self.allocId(.registry);
        self.registry_id = registry_id;
        var b = Builder.init(1, msg.display_get_registry);
        try b.putU32(registry_id);
        try self.send(b.finish(), null);

        const cb1 = try self.sendSync();
        try self.waitCallback(cb1, 1500, true);

        // Second roundtrip: guarantees wl_output events for the binds above were processed.
        const cb2 = try self.sendSync();
        try self.waitCallback(cb2, 1500, true);

        if (self.compositor_id == 0 or self.shm_id == 0 or self.seat_id == 0 or self.lock_manager_id == 0) {
            return error.MissingWaylandGlobals;
        }
        if (self.keyboard_id == 0) {
            // Give a pending capabilities event one more chance to arrive.
            const cb3 = try self.sendSync();
            try self.waitCallback(cb3, 500, true);
        }
        if (self.keyboard_id == 0) return error.NoKeyboard;
    }
};

test "message builder encodes header, args and padded strings" {
    var b = Builder.init(7, 3);
    try b.putU32(42);
    try b.string("hi");
    try b.putI32(-5);
    const bytes = b.finish();
    try std.testing.expectEqual(@as(usize, 8 + 4 + 4 + 4 + 4), bytes.len);
    try std.testing.expectEqual(@as(u32, 7), std.mem.readInt(u32, bytes[0..4], .little));
    const size_opcode = std.mem.readInt(u32, bytes[4..8], .little);
    try std.testing.expectEqual(@as(usize, bytes.len), size_opcode >> 16);
    try std.testing.expectEqual(@as(u16, 3), @as(u16, @truncate(size_opcode & 0xffff)));
    try std.testing.expectEqual(@as(u32, 42), std.mem.readInt(u32, bytes[8..12], .little));
    try std.testing.expectEqual(@as(u32, 3), std.mem.readInt(u32, bytes[12..16], .little));
    try std.testing.expectEqualSlices(u8, "hi\x00", bytes[16..19]);
    try std.testing.expectEqual(@as(u8, 0), bytes[19]);
    try std.testing.expectEqual(@as(i32, -5), @as(i32, @bitCast(std.mem.readInt(u32, bytes[20..24], .little))));
}

test "parseGlobal decodes registry global payload" {
    var b = Builder.init(2, msg.registry_global);
    try b.putU32(17);
    try b.string("ext_session_lock_manager_v1");
    try b.putU32(1);
    const bytes = b.finish();
    const ev = Event{ .object_id = 2, .opcode = msg.registry_global, .payload = @constCast(bytes[8..]) };
    const g = Display.parseGlobal(ev).?;
    try std.testing.expectEqual(@as(u32, 17), g.name);
    try std.testing.expectEqualStrings("ext_session_lock_manager_v1", g.iface);
    try std.testing.expectEqual(@as(u32, 1), g.version);
}

test "keymap fd at EOF is read via mmap" {
    const gpa = std.testing.allocator;
    const fd = try std.posix.memfd_create("zwaylocky-keymap-test", 0);
    defer closeFd(fd);
    const data = "hello keymap";
    _ = try checkSyscall(linux.write(fd, data.ptr, data.len));
    // The write leaves the shared file offset at EOF: read() returns 0.
    var rb: [4]u8 = undefined;
    try std.testing.expectEqual(@as(usize, 0), try std.posix.read(fd, &rb));
    const got = try readKeymapMapAlloc(gpa, fd, @intCast(data.len));
    defer gpa.free(got);
    try std.testing.expectEqualStrings(data, got);
    try std.testing.expectEqual(@as(u8, 0), got[data.len]);
}
