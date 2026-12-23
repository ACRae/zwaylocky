//! Pure UI state, password editing, action selector, clock formatting, row model
//! and preview states. No Wayland, Cairo/Pango or PAM dependencies.

const std = @import("std");
const config = @import("config.zig");

pub const max_password_bytes = 255;

pub const AuthState = enum { idle, checking, failed };

pub const Action = enum { unlock, @"suspend", shutdown, logout, reboot };

pub fn actionName(a: Action) []const u8 {
    return switch (a) {
        .unlock => "unlock",
        .@"suspend" => "suspend",
        .shutdown => "shutdown",
        .logout => "logout",
        .reboot => "reboot",
    };
}

pub fn actionLabel(a: Action, uppercase: bool) []const u8 {
    if (!uppercase) return actionName(a);
    return switch (a) {
        .unlock => "Unlock",
        .@"suspend" => "Suspend",
        .shutdown => "Shutdown",
        .logout => "Logout",
        .reboot => "Reboot",
    };
}

pub fn actionStatusText(a: Action, uppercase: bool) []const u8 {
    if (uppercase) {
        return switch (a) {
            .unlock => "",
            .@"suspend" => "Suspending…",
            .shutdown => "Shutting Down…",
            .logout => "Logging Out…",
            .reboot => "Rebooting…",
        };
    }
    return switch (a) {
        .unlock => "",
        .@"suspend" => "suspending…",
        .shutdown => "shutting down…",
        .logout => "logging out…",
        .reboot => "rebooting…",
    };
}

pub fn actionFailedText(uppercase: bool) []const u8 {
    return if (uppercase) "Action Failed To Start" else "action failed to start";
}

fn isAsciiLetter(c: u8) bool {
    return (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z');
}

/// Copies `text` lowercased into `buf`. Returns `text` unchanged if it does
/// not fit.
pub fn lowercaseInto(buf: []u8, text: []const u8) []const u8 {
    if (text.len > buf.len) return text;
    for (text, 0..) |c, i| {
        buf[i] = if (c >= 'A' and c <= 'Z') c + 32 else c;
    }
    return buf[0..text.len];
}

/// Title-Cases every word of `text` into `buf` (lowercasing the rest),
/// e.g. "authentication failed — attempt 2" -> "Authentication Failed — Attempt 2".
/// Returns `text` unchanged if it does not fit.
pub fn titleCaseInto(buf: []u8, text: []const u8) []const u8 {
    if (text.len > buf.len) return text;
    var start_word = true;
    for (text, 0..) |c, i| {
        const lower = c >= 'a' and c <= 'z';
        const upper = c >= 'A' and c <= 'Z';
        var out = c;
        if (upper) out = c + 32;
        if (start_word and (lower or upper)) {
            out = if (lower) c - 32 else c;
        }
        buf[i] = out;
        start_word = !(isAsciiLetter(c) or (c >= '0' and c <= '9'));
    }
    return buf[0..text.len];
}

pub fn nextAction(a: Action) Action {
    return switch (a) {
        .unlock => .@"suspend",
        .@"suspend" => .shutdown,
        .shutdown => .logout,
        .logout => .reboot,
        .reboot => .unlock,
    };
}

pub fn prevAction(a: Action) Action {
    return switch (a) {
        .unlock => .reboot,
        .@"suspend" => .unlock,
        .shutdown => .@"suspend",
        .logout => .shutdown,
        .reboot => .logout,
    };
}

pub const KeyInput = struct {
    keysym: u32 = 0,
    text: []const u8 = "",
    ctrl: bool = false,
    repeat: bool = false,
};

pub const KeyOutcome = enum { ignored, changed, submit, confirm_action };

pub const keysym_backspace: u32 = 0xff08;
pub const keysym_return: u32 = 0xff0d;
pub const keysym_kp_enter: u32 = 0xff8d;
pub const keysym_escape: u32 = 0xff1b;
pub const keysym_left: u32 = 0xff51;
pub const keysym_right: u32 = 0xff53;

pub fn secureZero(buf: []u8) void {
    if (buf.len == 0) return;
    const ptr: [*]volatile u8 = @ptrCast(buf.ptr);
    var i: usize = 0;
    while (i < buf.len) : (i += 1) ptr[i] = 0;
}

fn isPrintableText(text: []const u8) bool {
    if (text.len == 0) return false;
    for (text) |b| {
        if (b < 0x20 or b == 0x7f) return false;
    }
    return true;
}

pub const UiState = struct {
    password: [max_password_bytes + 1]u8 = @splat(0),
    password_len: usize = 0,
    auth_state: AuthState = .idle,
    attempts: u32 = 0,
    error_message: []const u8 = "",
    caps_lock: bool = false,
    input_disabled: bool = false,
    action: Action = .unlock,
    action_status: []const u8 = "",
    action_status_error: bool = false,

    pub fn passwordText(self: *const UiState) []const u8 {
        return self.password[0..self.password_len];
    }

    /// Number of Unicode codepoints (UTF-8 leading bytes) in the password.
    pub fn bulletCount(self: *const UiState) usize {
        var count: usize = 0;
        for (self.password[0..self.password_len]) |b| {
            if ((b & 0xC0) != 0x80) count += 1;
        }
        return count;
    }

    pub fn clearPassword(self: *UiState) void {
        secureZero(self.password[0..]);
        self.password_len = 0;
    }

    pub fn backspace(self: *UiState) bool {
        if (self.password_len == 0) return false;
        var i = self.password_len - 1;
        while (i > 0 and (self.password[i] & 0xC0) == 0x80) i -= 1;
        secureZero(self.password[i..self.password_len]);
        self.password_len = i;
        return true;
    }

    pub fn deleteWord(self: *UiState) bool {
        if (self.password_len == 0) return false;
        var i = self.password_len;
        while (i > 0 and self.password[i - 1] == ' ') i -= 1;
        while (i > 0 and self.password[i - 1] != ' ') i -= 1;
        if (i == self.password_len) return false;
        secureZero(self.password[i..self.password_len]);
        self.password_len = i;
        return true;
    }

    pub fn appendText(self: *UiState, text: []const u8) bool {
        if (!isPrintableText(text)) return false;
        if (self.password_len + text.len > max_password_bytes) return false;
        @memcpy(self.password[self.password_len .. self.password_len + text.len], text);
        self.password_len += text.len;
        return true;
    }

    pub fn handleKey(self: *UiState, key: KeyInput) KeyOutcome {
        if (self.input_disabled) return .ignored;

        if (key.keysym == keysym_left) {
            self.action = prevAction(self.action);
            self.action_status = "";
            self.action_status_error = false;
            return .changed;
        }
        if (key.keysym == keysym_right) {
            self.action = nextAction(self.action);
            self.action_status = "";
            self.action_status_error = false;
            return .changed;
        }
        if (key.keysym == keysym_return or key.keysym == keysym_kp_enter) {
            if (key.repeat) return .ignored;
            if (self.action == .unlock) {
                if (self.password_len == 0) return .ignored;
                return .submit;
            }
            return .confirm_action;
        }
        if (key.keysym == keysym_escape) {
            if (key.repeat) return .ignored;
            if (self.action != .unlock) {
                self.action = .unlock;
                self.action_status = "";
                self.action_status_error = false;
                return .changed;
            }
            const had_state = self.password_len > 0 or self.auth_state == .failed;
            if (!had_state) return .ignored;
            self.clearPassword();
            self.auth_state = .idle;
            self.error_message = "";
            return .changed;
        }

        // Password editing only when the unlock action is selected.
        if (self.action != .unlock) return .ignored;

        if (key.keysym == keysym_backspace) {
            return if (self.backspace()) .changed else .ignored;
        }
        const ctrl_u = key.ctrl and (key.keysym == 'u' or key.keysym == 'U');
        const ctrl_w = key.ctrl and (key.keysym == 'w' or key.keysym == 'W');
        const ctrl_u_char = key.text.len == 1 and key.text[0] == 0x15;
        const ctrl_w_char = key.text.len == 1 and key.text[0] == 0x17;
        if (ctrl_u or ctrl_u_char) {
            if (self.password_len == 0) return .ignored;
            self.clearPassword();
            return .changed;
        }
        if (ctrl_w or ctrl_w_char) {
            return if (self.deleteWord()) .changed else .ignored;
        }

        if (key.ctrl) return .ignored;
        if (self.appendText(key.text)) {
            return .changed;
        }
        return .ignored;
    }
};

// --- clock/date formatting (libc localtime_r + strftime) ---------------------------

const Tm = extern struct {
    tm_sec: c_int,
    tm_min: c_int,
    tm_hour: c_int,
    tm_mday: c_int,
    tm_mon: c_int,
    tm_year: c_int,
    tm_wday: c_int,
    tm_yday: c_int,
    tm_isdst: c_int,
    tm_gmtoff: c_long,
    tm_zone: ?[*:0]const u8,
};

extern "c" fn localtime_r(timep: *const c_long, result: *Tm) ?*Tm;
extern "c" fn strftime(s: [*]u8, max: usize, format: [*:0]const u8, tm: *const Tm) usize;
extern "c" fn setlocale(category: c_int, locale: [*:0]const u8) ?[*:0]u8;

pub fn initLocale() void {
    _ = setlocale(2, ""); // LC_TIME
}

pub fn formatTm(buf: []u8, fmt: []const u8, tm: *const Tm) []const u8 {
    if (buf.len == 0 or fmt.len == 0 or fmt.len > 64) return "";
    var fmt_buf: [65]u8 = @splat(0);
    @memcpy(fmt_buf[0..fmt.len], fmt);
    const n = strftime(buf.ptr, buf.len, @ptrCast(&fmt_buf), tm);
    if (n == 0 or n > buf.len) return "";
    return buf[0..n];
}

pub fn formatDateTime(buf: []u8, fmt: []const u8, epoch_ms: i64) []const u8 {
    const secs: c_long = @intCast(@divFloor(epoch_ms, 1000));
    var tm: Tm = std.mem.zeroes(Tm);
    if (localtime_r(&secs, &tm) == null) return "";
    return formatTm(buf, fmt, &tm);
}

pub fn containsSeconds(fmt: []const u8) bool {
    return std.mem.find(u8, fmt, "%S") != null;
}

/// Milliseconds until the next minute (or second if the format shows seconds).
pub fn nextTickMs(now_ms: i64, time_format: []const u8) i64 {
    if (containsSeconds(time_format)) {
        return @divFloor(now_ms, 1000) * 1000 + 1000;
    }
    return @divFloor(now_ms, 60000) * 60000 + 60000;
}

pub fn formatUserHost(buf: []u8, user: []const u8, host: []const u8) []const u8 {
    return std.mem.print(buf, "{s}@{s}", .{ user, host }) catch "";
}

// --- rows --------------------------------------------------------------------------

pub const RowKind = enum { spacer, gap, clock, date, action, login, password, footer };

pub const Row = struct {
    kind: RowKind,
    text: []const u8 = "",
    right_text: []const u8 = "",
};

pub const Rows = struct {
    items: [32]Row = undefined,
    len: usize = 0,

    pub fn slice(self: *const Rows) []const Row {
        return self.items[0..self.len];
    }

    fn push(self: *Rows, row: Row) void {
        if (self.len < self.items.len) {
            self.items[self.len] = row;
            self.len += 1;
        }
    }
};

pub const RowTexts = struct {
    clock: []const u8 = "",
    date: []const u8 = "",
    login: []const u8 = "",
    layout: []const u8 = "",
};

/// Build the ordered content rows for the panel. `scratch` receives the
/// formatted error/attempts string.
pub fn buildRows(cfg: *const config.Config, state: *const UiState, texts: RowTexts, scratch: []u8) Rows {
    var rows: Rows = .{};

    if (cfg.ui.show_clock and texts.clock.len > 0) {
        rows.push(.{ .kind = .clock, .text = texts.clock });
    }
    if (cfg.ui.show_date and texts.date.len > 0) {
        rows.push(.{ .kind = .date, .text = texts.date });
    }
    rows.push(.{ .kind = .spacer });
    rows.push(.{ .kind = .action, .text = actionLabel(state.action, cfg.ui.uppercase) });
    rows.push(.{ .kind = .spacer });
    if (cfg.ui.show_login and texts.login.len > 0) {
        rows.push(.{ .kind = .login, .text = texts.login });
    }
    rows.push(.{ .kind = .spacer });
    // Password row is always reserved so the panel size stays stable across actions;
    // the renderer only draws it while the unlock action is selected.
    rows.push(.{ .kind = .password });

    var status_text: []const u8 = "";
    if (state.action == .unlock) {
        if (cfg.ui.show_error and state.auth_state == .checking) {
            status_text = if (cfg.ui.uppercase) "Checking…" else "checking…";
        } else if (cfg.ui.show_error and state.auth_state == .failed) {
            const raw_base = if (state.error_message.len > 0) state.error_message else "authentication failed";
            var base: []const u8 = raw_base;
            if (cfg.ui.uppercase and scratch.len >= 320) {
                base = titleCaseInto(scratch[0..96], raw_base);
            }
            if (cfg.ui.show_attempts and state.attempts > 0 and scratch.len >= 320) {
                const out = scratch[96..224];
                status_text = if (cfg.ui.uppercase)
                    std.mem.print(out, "{s} — Attempt {d}", .{ base, state.attempts }) catch base
                else
                    std.mem.print(out, "{s} — attempt {d}", .{ base, state.attempts }) catch base;
            } else {
                status_text = base;
            }
        } else if (cfg.ui.show_caps and state.caps_lock) {
            status_text = if (cfg.ui.uppercase) "Caps Lock Is On" else "caps lock is on";
        }
    } else if (state.action_status.len > 0) {
        status_text = state.action_status;
    }

    // Status messages share the bottom row with the keyboard-layout indicator:
    // status on the left, layout on the right, vertically centered together.
    var layout_text = if (cfg.ui.show_layout) texts.layout else "";
    if (layout_text.len > 0 and !cfg.ui.uppercase and scratch.len >= 320) {
        layout_text = lowercaseInto(scratch[224..320], layout_text);
    }
    if (cfg.ui.show_layout or status_text.len > 0) {
        rows.push(.{ .kind = .spacer });
        rows.push(.{ .kind = .footer, .text = status_text, .right_text = layout_text });
    }

    return rows;
}

// --- preview states ----------------------------------------------------------------

pub const PreviewState = enum { unlock, typing, checking, failed, caps, @"suspend", shutdown, logout, reboot, minimal };

pub fn parsePreviewState(spec: []const u8) ?PreviewState {
    if (std.mem.eql(u8, spec, "idle") or std.mem.eql(u8, spec, "default") or std.mem.eql(u8, spec, "unlock")) return .unlock;
    if (std.mem.eql(u8, spec, "typing")) return .typing;
    if (std.mem.eql(u8, spec, "checking")) return .checking;
    if (std.mem.eql(u8, spec, "failed")) return .failed;
    if (std.mem.eql(u8, spec, "caps")) return .caps;
    if (std.mem.eql(u8, spec, "suspend")) return .@"suspend";
    if (std.mem.eql(u8, spec, "shutdown")) return .shutdown;
    if (std.mem.eql(u8, spec, "logout")) return .logout;
    if (std.mem.eql(u8, spec, "reboot")) return .reboot;
    if (std.mem.eql(u8, spec, "minimal")) return .minimal;
    return null;
}

pub fn applyPreviewState(state: *UiState, cfg: *config.Config, preview: PreviewState) void {
    switch (preview) {
        .unlock => {},
        .typing => {
            _ = state.appendText("s3cret-pass");
        },
        .checking => {
            state.auth_state = .checking;
            state.input_disabled = true;
        },
        .failed => {
            state.auth_state = .failed;
            state.attempts = 2;
            state.error_message = "authentication failed";
        },
        .caps => {
            state.caps_lock = true;
        },
        .@"suspend" => {
            state.action = .@"suspend";
        },
        .shutdown => {
            state.action = .shutdown;
        },
        .logout => {
            state.action = .logout;
        },
        .reboot => {
            state.action = .reboot;
        },
        .minimal => {
            cfg.ui.show_clock = false;
            cfg.ui.show_date = false;
            cfg.ui.show_login = false;
            cfg.ui.show_error = false;
            cfg.ui.show_attempts = false;
            cfg.ui.show_caps = false;
            cfg.ui.show_layout = false;
        },
    }
}

pub const preview_layout_name = "English (US)";

// --- tests -------------------------------------------------------------------------

test "password editing: append, UTF-8 backspace, bullets and zeroing" {
    var s: UiState = .{};
    try std.testing.expect(s.appendText("abc"));
    try std.testing.expectEqual(@as(usize, 3), s.password_len);
    try std.testing.expectEqual(@as(usize, 3), s.bulletCount());

    try std.testing.expect(s.appendText("é"));
    try std.testing.expectEqual(@as(usize, 5), s.password_len);
    try std.testing.expectEqual(@as(usize, 4), s.bulletCount());
    try std.testing.expect(s.backspace());
    try std.testing.expectEqual(@as(usize, 3), s.password_len);
    try std.testing.expectEqualStrings("abc", s.passwordText());

    try std.testing.expect(!s.appendText("\x15"));
    try std.testing.expect(!s.appendText("\t"));
    try std.testing.expect(!s.appendText(""));

    var full: UiState = .{};
    var buf: [300]u8 = @splat('x');
    try std.testing.expect(full.appendText(buf[0..max_password_bytes]));
    try std.testing.expect(!full.appendText("y"));

    s.clearPassword();
    try std.testing.expectEqual(@as(usize, 0), s.password_len);
    for (s.password) |b| try std.testing.expectEqual(@as(u8, 0), b);
}

test "action selector cycles and confirms non-unlock actions" {
    var s: UiState = .{ .password_len = 0 };
    _ = s.appendText("pw");

    // Right: unlock -> suspend -> shutdown -> logout -> reboot -> unlock.
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_right }));
    try std.testing.expectEqual(Action.@"suspend", s.action);
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_right }));
    try std.testing.expectEqual(Action.shutdown, s.action);
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_right }));
    try std.testing.expectEqual(Action.logout, s.action);
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_right }));
    try std.testing.expectEqual(Action.reboot, s.action);
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_right }));
    try std.testing.expectEqual(Action.unlock, s.action);

    // Left wraps the other way.
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_left }));
    try std.testing.expectEqual(Action.reboot, s.action);

    // Enter on a non-unlock action confirms it, repeats are ignored.
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_return, .repeat = true }));
    try std.testing.expectEqual(KeyOutcome.confirm_action, s.handleKey(.{ .keysym = keysym_return }));
    s.action_status = "Rebooting…";
    s.action_status_error = false;

    // Password editing is ignored while a non-unlock action is selected.
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .text = "x" }));
    try std.testing.expectEqualStrings("pw", s.passwordText());
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_backspace }));
    try std.testing.expectEqualStrings("pw", s.passwordText());

    // Esc switches back to unlock; second Esc clears the password.
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_escape }));
    try std.testing.expectEqual(Action.unlock, s.action);
    try std.testing.expectEqual(@as(usize, 0), s.action_status.len);
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_escape }));
    try std.testing.expectEqual(@as(usize, 0), s.password_len);

    // Unlock Enter submits only when non-empty; repeat ignored.
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_return }));
    _ = s.appendText("secret");
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_return, .repeat = true }));
    try std.testing.expectEqual(KeyOutcome.submit, s.handleKey(.{ .keysym = keysym_return }));
}

test "word delete and ctrl shortcuts" {
    var s: UiState = .{};
    _ = s.appendText("hello world");
    try std.testing.expect(s.deleteWord());
    try std.testing.expectEqualStrings("hello ", s.passwordText());
    try std.testing.expect(s.deleteWord());
    try std.testing.expectEqualStrings("", s.passwordText());

    _ = s.appendText("one two");
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = 'w', .ctrl = true }));
    try std.testing.expectEqualStrings("one ", s.passwordText());
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = 'u', .ctrl = true }));
    try std.testing.expectEqual(@as(usize, 0), s.password_len);

    // Input disabled while checking.
    s.input_disabled = true;
    try std.testing.expectEqual(@as(usize, 0), s.password_len);
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .text = "a" }));
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_right }));
}

test "action names, status text and wrap helpers" {
    try std.testing.expectEqualStrings("unlock", actionName(.unlock));
    try std.testing.expectEqualStrings("shutdown", actionName(.shutdown));
    try std.testing.expectEqualStrings("Unlock", actionLabel(.unlock, true));
    try std.testing.expectEqualStrings("Shutdown", actionLabel(.shutdown, true));
    try std.testing.expectEqualStrings("shutdown", actionLabel(.shutdown, false));
    try std.testing.expectEqualStrings("Suspending…", actionStatusText(.@"suspend", true));
    try std.testing.expectEqualStrings("Shutting Down…", actionStatusText(.shutdown, true));
    try std.testing.expectEqualStrings("Logging Out…", actionStatusText(.logout, true));
    try std.testing.expectEqualStrings("Rebooting…", actionStatusText(.reboot, true));
    try std.testing.expectEqualStrings("", actionStatusText(.unlock, true));
    try std.testing.expectEqualStrings("suspending…", actionStatusText(.@"suspend", false));
    try std.testing.expectEqualStrings("shutting down…", actionStatusText(.shutdown, false));
    try std.testing.expectEqualStrings("logging out…", actionStatusText(.logout, false));
    try std.testing.expectEqualStrings("rebooting…", actionStatusText(.reboot, false));
    var a: Action = .unlock;
    var n: usize = 0;
    while (n < 5) : (n += 1) {
        a = nextAction(a);
        a = prevAction(a);
    }
    try std.testing.expectEqual(Action.unlock, a);
}

test "time formatting and tick scheduling" {
    var tm: Tm = std.mem.zeroes(Tm);
    tm.tm_year = 126;
    tm.tm_mon = 11;
    tm.tm_mday = 23;
    tm.tm_hour = 14;
    tm.tm_min = 32;
    tm.tm_sec = 5;

    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("2026-12-23 14:32:05", formatTm(&buf, "%Y-%m-%d %H:%M:%S", &tm));
    try std.testing.expectEqualStrings("2026-12-23", formatTm(&buf, "%Y-%m-%d", &tm));

    const s = formatDateTime(&buf, "%Y-%m-%d %H:%M", 1797460341000);
    try std.testing.expect(s.len >= 16);

    try std.testing.expect(containsSeconds("%H:%M:%S"));
    try std.testing.expect(!containsSeconds("%H:%M"));
    try std.testing.expectEqual(@as(i64, 60000), nextTickMs(1500, "%H:%M"));
    try std.testing.expectEqual(@as(i64, 2000), nextTickMs(1500, "%H:%M:%S"));
    try std.testing.expectEqualStrings("acrae@nixos", formatUserHost(&buf, "acrae", "nixos"));
}

test "rows follow the mockup layout and toggles" {
    var cfg: config.Config = .{};
    var s: UiState = .{};
    var scratch: [320]u8 = undefined;
    const texts: RowTexts = .{
        .clock = "20:56",
        .date = "2026-12-23",
        .login = "acrae@nixos",
        .layout = "English (US)",
    };

    const idle_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    const expected = [_]RowKind{ .clock, .date, .spacer, .action, .spacer, .login, .spacer, .password, .spacer, .footer };
    try std.testing.expectEqual(expected.len, idle_rows.len);
    for (expected, idle_rows) |want, row| try std.testing.expectEqual(want, row.kind);
    try std.testing.expectEqualStrings("Unlock", idle_rows[3].text);
    try std.testing.expectEqualStrings("acrae@nixos", idle_rows[5].text);
    try std.testing.expectEqualStrings("", idle_rows[9].text);
    try std.testing.expectEqualStrings("English (US)", idle_rows[9].right_text);

    // Action views keep the same rows; only the action label/status change.
    s.action = .@"suspend";
    s.action_status = actionStatusText(.@"suspend", true);
    const suspend_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    try std.testing.expectEqual(expected.len, suspend_rows.len);
    try std.testing.expectEqualStrings("Suspend", suspend_rows[3].text);
    try std.testing.expectEqualStrings("Suspending…", suspend_rows[9].text);
    try std.testing.expectEqual(RowKind.password, suspend_rows[7].kind);

    // Caps warning in status row.
    s.action = .unlock;
    s.action_status = "";
    s.caps_lock = true;
    const caps_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    try std.testing.expectEqualStrings("Caps Lock Is On", caps_rows[9].text);
    try std.testing.expectEqualStrings("English (US)", caps_rows[9].right_text);

    // Failed auth status.
    s.caps_lock = false;
    s.auth_state = .failed;
    s.attempts = 2;
    s.error_message = "authentication failed";
    const failed_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    try std.testing.expectEqualStrings("Authentication Failed — Attempt 2", failed_rows[9].text);

    s.auth_state = .checking;
    const checking_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    try std.testing.expectEqualStrings("Checking…", checking_rows[9].text);

    // Lowercase mode: everything (including layout) is lowercase.
    var low_cfg: config.Config = .{};
    low_cfg.ui.uppercase = false;
    var low_state: UiState = .{ .caps_lock = true };
    const low_rows = buildRows(&low_cfg, &low_state, texts, &scratch).slice();
    try std.testing.expectEqualStrings("unlock", low_rows[3].text);
    try std.testing.expectEqualStrings("caps lock is on", low_rows[9].text);
    try std.testing.expectEqualStrings("english (us)", low_rows[9].right_text);
    low_state.caps_lock = false;
    low_state.auth_state = .failed;
    low_state.attempts = 2;
    low_state.error_message = "authentication failed";
    const low_failed = buildRows(&low_cfg, &low_state, texts, &scratch).slice();
    try std.testing.expectEqualStrings("authentication failed — attempt 2", low_failed[9].text);
    low_state.auth_state = .idle;
    low_state.action = .shutdown;
    low_state.action_status = actionStatusText(.shutdown, false);
    const low_action = buildRows(&low_cfg, &low_state, texts, &scratch).slice();
    try std.testing.expectEqualStrings("shutdown", low_action[3].text);
    try std.testing.expectEqualStrings("shutting down…", low_action[9].text);

    // Minimal config hides the extras and the footer.
    var min_cfg: config.Config = .{};
    var min_state: UiState = .{};
    applyPreviewState(&min_state, &min_cfg, .minimal);
    const min_rows = buildRows(&min_cfg, &min_state, texts, &scratch).slice();
    var has_footer = false;
    for (min_rows) |row| {
        if (row.kind == .footer) has_footer = true;
    }
    try std.testing.expect(!has_footer);
}

test "preview states" {
    var cfg: config.Config = .{};
    var s: UiState = .{};
    applyPreviewState(&s, &cfg, .typing);
    try std.testing.expectEqual(@as(usize, 11), s.password_len);
    try std.testing.expectEqual(@as(usize, 11), s.bulletCount());

    var cfg2: config.Config = .{};
    var s2: UiState = .{};
    applyPreviewState(&s2, &cfg2, .minimal);
    try std.testing.expect(!cfg2.ui.show_clock);
    try std.testing.expect(!cfg2.ui.show_layout);

    var cfg3: config.Config = .{};
    var s3: UiState = .{};
    applyPreviewState(&s3, &cfg3, .shutdown);
    try std.testing.expectEqual(Action.shutdown, s3.action);
    try std.testing.expectEqualStrings("", s3.action_status);

    try std.testing.expectEqual(PreviewState.failed, parsePreviewState("failed").?);
    try std.testing.expectEqual(PreviewState.unlock, parsePreviewState("idle").?);
    try std.testing.expectEqual(PreviewState.unlock, parsePreviewState("unlock").?);
    try std.testing.expectEqual(PreviewState.logout, parsePreviewState("logout").?);
    try std.testing.expect(parsePreviewState("bogus") == null);
}

test "case helpers" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("english (us)", lowercaseInto(&buf, "English (US)"));
    try std.testing.expectEqualStrings("Authentication Failed — Attempt 2", titleCaseInto(&buf, "authentication failed — attempt 2"));
    try std.testing.expectEqualStrings("Caps Lock Is On", titleCaseInto(&buf, "caps lock is on"));
    try std.testing.expectEqualStrings("Auth Service Unavailable", titleCaseInto(&buf, "auth service unavailable"));
    try std.testing.expectEqualStrings("Too Many Attempts", titleCaseInto(&buf, "too many attempts"));
}
