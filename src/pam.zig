//! Linux-PAM wrapper: extern declarations (no C headers), conversation callback,
//! fixed-buffer auth job and a detached worker entry point.
//!
//! Only pam_start / pam_authenticate / pam_end are used (matching swaylock).

const std = @import("std");

pub const PAM_SUCCESS: c_int = 0;
pub const PAM_OPEN_ERR: c_int = 1;
pub const PAM_SYMBOL_ERR: c_int = 2;
pub const PAM_SERVICE_ERR: c_int = 3;
pub const PAM_SYSTEM_ERR: c_int = 4;
pub const PAM_BUF_ERR: c_int = 5;
pub const PAM_PERM_DENIED: c_int = 6;
pub const PAM_AUTH_ERR: c_int = 7;
pub const PAM_CRED_INSUFFICIENT: c_int = 8;
pub const PAM_AUTHINFO_UNAVAIL: c_int = 9;
pub const PAM_USER_UNKNOWN: c_int = 10;
pub const PAM_MAXTRIES: c_int = 11;
pub const PAM_CONV_ERR: c_int = 19;
pub const PAM_ABORT: c_int = 26;

pub const PAM_PROMPT_ECHO_OFF: c_int = 1;
pub const PAM_PROMPT_ECHO_ON: c_int = 2;
pub const PAM_ERROR_MSG: c_int = 3;
pub const PAM_TEXT_INFO: c_int = 4;

pub const PamHandle = opaque {};

pub const PamMessage = extern struct {
    msg_style: c_int,
    msg: ?[*:0]const u8,
};

pub const PamResponse = extern struct {
    resp: ?[*:0]u8,
    resp_retcode: c_int,
};

pub const ConvFn = *const fn (c_int, [*]const *const PamMessage, *?[*]PamResponse, ?*anyopaque) callconv(.c) c_int;

pub const PamConv = extern struct {
    conv: ConvFn,
    appdata_ptr: ?*anyopaque,
};

extern "c" fn pam_start(service_name: [*:0]const u8, user: [*:0]const u8, pam_conversation: *const PamConv, pamh: *?*PamHandle) c_int;
extern "c" fn pam_start_confdir(service_name: [*:0]const u8, user: [*:0]const u8, pam_conversation: *const PamConv, confdir: [*:0]const u8, pamh: *?*PamHandle) c_int;
extern "c" fn pam_authenticate(pamh: *PamHandle, flags: c_int) c_int;
extern "c" fn pam_end(pamh: *PamHandle, pam_status: c_int) c_int;

extern "c" fn calloc(nmemb: usize, size: usize) ?*anyopaque;
extern "c" fn malloc(size: usize) ?*anyopaque;
extern "c" fn free(ptr: ?*anyopaque) void;

pub const AuthData = struct {
    username: []const u8,
    password: []const u8,
};

fn dupZ(s: []const u8) ?[*:0]u8 {
    const raw = malloc(s.len + 1) orelse return null;
    const bytes: [*]u8 = @ptrCast(raw);
    @memcpy(bytes[0..s.len], s);
    bytes[s.len] = 0;
    return @ptrCast(bytes);
}

pub fn freeConversationResponses(responses: [*]PamResponse, count: usize) void {
    var i: usize = 0;
    while (i < count) : (i += 1) free(@ptrCast(responses[i].resp));
    free(@ptrCast(responses));
}

/// PAM conversation callback. Allocates the response array/strings with libc
/// malloc/calloc; libpam frees them with free() as required by the API.
pub fn conversation(
    num_msg: c_int,
    msg: [*]const *const PamMessage,
    resp_out: *?[*]PamResponse,
    appdata: ?*anyopaque,
) callconv(.c) c_int {
    resp_out.* = null;
    if (num_msg <= 0 or num_msg > 64) return PAM_CONV_ERR;
    const data: *const AuthData = @ptrCast(@alignCast(appdata orelse return PAM_CONV_ERR));
    const count: usize = @intCast(num_msg);
    const raw = calloc(count, @sizeOf(PamResponse)) orelse return PAM_CONV_ERR;
    const responses: [*]PamResponse = @ptrCast(@alignCast(raw));

    var i: usize = 0;
    while (i < count) : (i += 1) {
        responses[i] = .{ .resp = null, .resp_retcode = 0 };
        const m = msg[i];
        switch (m.msg_style) {
            PAM_PROMPT_ECHO_OFF => {
                responses[i].resp = dupZ(data.password) orelse {
                    freeConversationResponses(responses, i);
                    return PAM_CONV_ERR;
                };
            },
            PAM_PROMPT_ECHO_ON => {
                responses[i].resp = dupZ(data.username) orelse {
                    freeConversationResponses(responses, i);
                    return PAM_CONV_ERR;
                };
            },
            PAM_ERROR_MSG, PAM_TEXT_INFO => {},
            else => {
                freeConversationResponses(responses, i);
                return PAM_CONV_ERR;
            },
        }
    }
    resp_out.* = responses;
    return PAM_SUCCESS;
}

/// Runs pam_start/pam_authenticate/pam_end synchronously. Call from the worker
/// thread, never from the Wayland/UI loop.
pub fn authenticate(service: [:0]const u8, username: [:0]const u8, password: []const u8) c_int {
    return authenticateIn(service, username, password, null);
}

pub fn authenticateIn(service: [:0]const u8, username: [:0]const u8, password: []const u8, confdir: ?[:0]const u8) c_int {
    var data = AuthData{ .username = username, .password = password };
    var conv = PamConv{ .conv = conversation, .appdata_ptr = &data };
    var handle: ?*PamHandle = null;
    var rc = if (confdir) |dir|
        pam_start_confdir(service.ptr, username.ptr, &conv, dir.ptr, &handle)
    else
        pam_start(service.ptr, username.ptr, &conv, &handle);
    if (rc != PAM_SUCCESS) return rc;
    const h = handle orelse return PAM_SYSTEM_ERR;
    rc = pam_authenticate(h, 0);
    _ = pam_end(h, rc);
    return rc;
}

pub fn messageForCode(code: c_int) []const u8 {
    return switch (code) {
        PAM_MAXTRIES => "Too many attempts",
        PAM_AUTHINFO_UNAVAIL => "Authentication service unavailable",
        PAM_USER_UNKNOWN => "Unknown user",
        PAM_OPEN_ERR, PAM_SYMBOL_ERR, PAM_SERVICE_ERR, PAM_SYSTEM_ERR, PAM_BUF_ERR, PAM_CONV_ERR, PAM_ABORT => "Authentication service error",
        else => "Authentication failed",
    };
}

pub const max_password = 255;

pub const Job = struct {
    service: [64]u8 = @splat(0),
    service_len: usize = 0,
    username: [64]u8 = @splat(0),
    username_len: usize = 0,
    password: [max_password + 1]u8 = @splat(0),
    password_len: usize = 0,
    confdir: [512]u8 = @splat(0),
    confdir_len: usize = 0,

    fn zero(buf: []u8) void {
        if (buf.len == 0) return;
        const ptr: [*]volatile u8 = @ptrCast(buf.ptr);
        var i: usize = 0;
        while (i < buf.len) : (i += 1) ptr[i] = 0;
    }

    pub fn setService(self: *Job, name: []const u8) bool {
        if (name.len == 0 or name.len >= self.service.len) return false;
        zero(self.service[0..]);
        @memcpy(self.service[0..name.len], name);
        self.service[name.len] = 0;
        self.service_len = name.len;
        return true;
    }

    pub fn setConfdir(self: *Job, dir: []const u8) bool {
        if (dir.len == 0 or dir.len >= self.confdir.len) return false;
        zero(self.confdir[0..]);
        @memcpy(self.confdir[0..dir.len], dir);
        self.confdir[dir.len] = 0;
        self.confdir_len = dir.len;
        return true;
    }

    pub fn setUsername(self: *Job, name: []const u8) bool {
        if (name.len == 0 or name.len >= self.username.len) return false;
        zero(self.username[0..]);
        @memcpy(self.username[0..name.len], name);
        self.username[name.len] = 0;
        self.username_len = name.len;
        return true;
    }

    pub fn setPassword(self: *Job, pw: []const u8) bool {
        if (pw.len > max_password) return false;
        zero(self.password[0..]);
        @memcpy(self.password[0..pw.len], pw);
        self.password[pw.len] = 0;
        self.password_len = pw.len;
        return true;
    }

    pub fn clearPassword(self: *Job) void {
        zero(self.password[0..]);
        self.password_len = 0;
    }

    pub fn serviceZ(self: *const Job) [:0]const u8 {
        return self.service[0..self.service_len :0];
    }

    pub fn usernameZ(self: *const Job) [:0]const u8 {
        return self.username[0..self.username_len :0];
    }

    pub fn authenticateNow(self: *const Job) c_int {
        const conf: ?[:0]const u8 = if (self.confdir_len > 0) self.confdir[0..self.confdir_len :0] else null;
        return authenticateIn(self.serviceZ(), self.usernameZ(), self.password[0..self.password_len], conf);
    }
};

fn writeAllFd(fd: std.posix.fd_t, bytes: []const u8) void {
    var sent: usize = 0;
    while (sent < bytes.len) {
        const rc = std.os.linux.write(fd, bytes.ptr + sent, bytes.len - sent);
        const signed: isize = @bitCast(rc);
        if (signed < 0 and signed > -4096) {
            const code: usize = @intCast(-signed);
            if (code == 4) continue; // EINTR
            return;
        }
        if (rc == 0) return;
        sent += rc;
    }
}

/// Detached worker thread entry: authenticates, clears the password copy and
/// writes the PAM result code (4 bytes, little-endian) to `result_fd`.
pub fn workerMain(job: *Job, result_fd: std.posix.fd_t) void {
    const rc = job.authenticateNow();
    job.clearPassword();
    var buf: [4]u8 = undefined;
    std.mem.writeInt(i32, &buf, rc, .little);
    writeAllFd(result_fd, &buf);
}

// --- tests -------------------------------------------------------------------------

test "conversation answers echo-off with password, echo-on with username, others null" {
    const pw_z: [:0]const u8 = "secret";
    const user_z: [:0]const u8 = "acrae";
    var data = AuthData{ .username = user_z, .password = pw_z };

    var m1 = PamMessage{ .msg_style = PAM_PROMPT_ECHO_OFF, .msg = "Password:" };
    var m2 = PamMessage{ .msg_style = PAM_PROMPT_ECHO_ON, .msg = "Login:" };
    var m3 = PamMessage{ .msg_style = PAM_ERROR_MSG, .msg = "oops" };
    var m4 = PamMessage{ .msg_style = PAM_TEXT_INFO, .msg = "info" };
    var msgs = [_]*const PamMessage{ &m1, &m2, &m3, &m4 };
    var resp: ?[*]PamResponse = null;
    const rc = conversation(4, msgs[0..].ptr, &resp, &data);
    try std.testing.expectEqual(PAM_SUCCESS, rc);
    const r = resp.?;
    defer freeConversationResponses(r, 4);
    try std.testing.expectEqualStrings("secret", std.mem.span(r[0].resp.?));
    try std.testing.expectEqualStrings("acrae", std.mem.span(r[1].resp.?));
    try std.testing.expect(r[2].resp == null);
    try std.testing.expect(r[3].resp == null);
}

test "conversation rejects unknown prompt styles and bad counts" {
    var data = AuthData{ .username = "u", .password = "p" };
    var m = PamMessage{ .msg_style = 99, .msg = "?" };
    var msgs = [_]*const PamMessage{&m};
    var dummy: PamResponse = .{ .resp = null, .resp_retcode = 0 };
    var resp: ?[*]PamResponse = @ptrCast(&dummy);
    try std.testing.expectEqual(PAM_CONV_ERR, conversation(1, msgs[0..].ptr, &resp, &data));
    try std.testing.expect(resp == null);
    try std.testing.expectEqual(PAM_CONV_ERR, conversation(0, msgs[0..].ptr, &resp, &data));
    try std.testing.expectEqual(PAM_CONV_ERR, conversation(1, msgs[0..].ptr, &resp, null));
}

test "PAM error code mapping" {
    try std.testing.expectEqualStrings("Authentication failed", messageForCode(PAM_AUTH_ERR));
    try std.testing.expectEqualStrings("Too many attempts", messageForCode(PAM_MAXTRIES));
    try std.testing.expectEqualStrings("Authentication service unavailable", messageForCode(PAM_AUTHINFO_UNAVAIL));
    try std.testing.expectEqualStrings("Authentication service error", messageForCode(PAM_SERVICE_ERR));
    try std.testing.expectEqualStrings("Unknown user", messageForCode(PAM_USER_UNKNOWN));
}

test "job copies and securely clears password" {
    var job: Job = .{};
    try std.testing.expect(job.setService("zwaylocky"));
    try std.testing.expect(job.setUsername("acrae"));
    try std.testing.expect(job.setPassword("hunter2"));
    try std.testing.expectEqualStrings("zwaylocky", job.serviceZ());
    try std.testing.expectEqualStrings("acrae", job.usernameZ());
    try std.testing.expectEqualStrings("hunter2", job.password[0..job.password_len]);
    try std.testing.expectEqual(@as(u8, 0), job.password[job.password_len]);

    job.clearPassword();
    try std.testing.expectEqual(@as(usize, 0), job.password_len);
    for (job.password) |b| try std.testing.expectEqual(@as(u8, 0), b);

    try std.testing.expect(!job.setService(""));
    try std.testing.expect(job.setConfdir("/tmp/pam.d"));
    try std.testing.expectEqualStrings("/tmp/pam.d", job.confdir[0..job.confdir_len]);
    try std.testing.expectEqual(@as(u8, 0), job.confdir[job.confdir_len]);
    var big: [256]u8 = @splat('x');
    try std.testing.expect(!job.setPassword(&big));
}
