//! Pure UI state, password editing, clock formatting, row model and preview states.
//! No Wayland, Cairo/Pango or PAM dependencies so everything here is unit-tested.

const std = @import("std");
const config = @import("config.zig");

pub const max_password_bytes = 255;

pub const AuthState = enum { idle, checking, failed };

pub const KeyInput = struct {
    keysym: u32 = 0,
    text: []const u8 = "",
    ctrl: bool = false,
};

pub const KeyOutcome = enum { ignored, changed, submit };

pub const keysym_backspace: u32 = 0xff08;
pub const keysym_return: u32 = 0xff0d;
pub const keysym_kp_enter: u32 = 0xff8d;
pub const keysym_escape: u32 = 0xff1b;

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
    layout_name: []const u8 = "",
    input_disabled: bool = false,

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

        if (key.keysym == keysym_backspace) {
            return if (self.backspace()) .changed else .ignored;
        }
        if (key.keysym == keysym_return or key.keysym == keysym_kp_enter) {
            if (self.password_len == 0) return .ignored;
            return .submit;
        }
        if (key.keysym == keysym_escape) {
            const had_state = self.password_len > 0 or self.auth_state == .failed;
            if (!had_state) return .ignored;
            self.clearPassword();
            self.auth_state = .idle;
            self.error_message = "";
            return .changed;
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
            self.error_message = "";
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

pub const Align = enum { left, center, right };

pub const RowKind = enum { logo, spacer, clock, date, user_host, field, status, caps, footer };

pub const Row = struct {
    kind: RowKind,
    text: []const u8 = "",
    right_text: []const u8 = "",
    text_align: Align = .center,
};

pub const Rows = struct {
    items: [48]Row = undefined,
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
    user_host: []const u8 = "",
    layout: []const u8 = "",
};

/// Build the ordered content rows for the panel. `scratch` receives the
/// formatted error/attempts string.
pub fn buildRows(cfg: *const config.Config, state: *const UiState, texts: RowTexts, scratch: []u8) Rows {
    var rows: Rows = .{};

    if (cfg.ui.show_logo and cfg.logo.len > 0) {
        for (cfg.logo) |line| rows.push(.{ .kind = .logo, .text = line, .text_align = .center });
        rows.push(.{ .kind = .spacer });
    }

    var had_clock_group = false;
    if (cfg.ui.show_clock and texts.clock.len > 0) {
        rows.push(.{ .kind = .clock, .text = texts.clock, .text_align = .center });
        had_clock_group = true;
    }
    if (cfg.ui.show_date and texts.date.len > 0) {
        rows.push(.{ .kind = .date, .text = texts.date, .text_align = .center });
        had_clock_group = true;
    }
    if (had_clock_group) rows.push(.{ .kind = .spacer });

    if (cfg.ui.show_user_host and texts.user_host.len > 0) {
        rows.push(.{ .kind = .user_host, .text = texts.user_host, .text_align = .center });
        rows.push(.{ .kind = .spacer });
    }

    rows.push(.{ .kind = .field });

    if (cfg.ui.show_error) {
        if (state.auth_state == .checking) {
            rows.push(.{ .kind = .status, .text = "Checking…", .text_align = .left });
        } else if (state.auth_state == .failed) {
            const base = if (state.error_message.len > 0) state.error_message else "Authentication failed";
            const text = if (cfg.ui.show_attempts and state.attempts > 0)
                std.mem.print(scratch, "{s} — attempt {d}", .{ base, state.attempts }) catch base
            else
                base;
            rows.push(.{ .kind = .status, .text = text, .text_align = .left });
        }
    }

    if (cfg.ui.show_caps and state.caps_lock) {
        rows.push(.{ .kind = .caps, .text = "Caps Lock is on", .text_align = .left });
    }

    const hints_text = if (cfg.ui.show_hints) config.hint_text else "";
    const layout_text = if (cfg.ui.show_layout) texts.layout else "";
    if (hints_text.len > 0 or layout_text.len > 0) {
        rows.push(.{ .kind = .spacer });
        rows.push(.{
            .kind = .footer,
            .text = hints_text,
            .right_text = layout_text,
            .text_align = .left,
        });
    }

    return rows;
}

// --- preview states ----------------------------------------------------------------

pub const PreviewState = enum { idle, typing, checking, failed, caps, minimal };

pub fn parsePreviewState(spec: []const u8) ?PreviewState {
    if (std.mem.eql(u8, spec, "idle") or std.mem.eql(u8, spec, "default")) return .idle;
    if (std.mem.eql(u8, spec, "typing")) return .typing;
    if (std.mem.eql(u8, spec, "checking")) return .checking;
    if (std.mem.eql(u8, spec, "failed")) return .failed;
    if (std.mem.eql(u8, spec, "caps")) return .caps;
    if (std.mem.eql(u8, spec, "minimal")) return .minimal;
    return null;
}

pub fn applyPreviewState(state: *UiState, cfg: *config.Config, preview: PreviewState) void {
    switch (preview) {
        .idle => {},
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
            state.error_message = "Authentication failed";
        },
        .caps => {
            state.caps_lock = true;
        },
        .minimal => {
            cfg.ui.show_logo = false;
            cfg.ui.show_clock = false;
            cfg.ui.show_date = false;
            cfg.ui.show_user_host = false;
            cfg.ui.show_error = false;
            cfg.ui.show_attempts = false;
            cfg.ui.show_caps = false;
            cfg.ui.show_hints = false;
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

    // UTF-8 multi-byte character: "é" (0xC3 0xA9) counts as one bullet and is removed whole.
    try std.testing.expect(s.appendText("é"));
    try std.testing.expectEqual(@as(usize, 5), s.password_len);
    try std.testing.expectEqual(@as(usize, 4), s.bulletCount());
    try std.testing.expect(s.backspace());
    try std.testing.expectEqual(@as(usize, 3), s.password_len);
    try std.testing.expectEqualStrings("abc", s.passwordText());

    // Control bytes and tabs are rejected.
    try std.testing.expect(!s.appendText("\x15"));
    try std.testing.expect(!s.appendText("\t"));
    try std.testing.expect(!s.appendText(""));

    // Max length enforced.
    var full: UiState = .{};
    var buf: [300]u8 = @splat('x');
    try std.testing.expect(full.appendText(buf[0..max_password_bytes]));
    try std.testing.expect(!full.appendText("y"));

    s.clearPassword();
    try std.testing.expectEqual(@as(usize, 0), s.password_len);
    for (s.password) |b| try std.testing.expectEqual(@as(u8, 0), b);
}

test "word delete and key handling" {
    var s: UiState = .{};
    _ = s.appendText("hello world");
    try std.testing.expect(s.deleteWord());
    try std.testing.expectEqualStrings("hello ", s.passwordText());
    try std.testing.expect(s.deleteWord());
    try std.testing.expectEqualStrings("", s.passwordText());

    _ = s.appendText("pw");
    try std.testing.expectEqual(KeyOutcome.submit, s.handleKey(.{ .keysym = keysym_return }));
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = keysym_escape }));
    try std.testing.expectEqual(@as(usize, 0), s.password_len);

    _ = s.appendText("ab");
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = 'u', .ctrl = true }));
    try std.testing.expectEqual(@as(usize, 0), s.password_len);

    _ = s.appendText("one two");
    try std.testing.expectEqual(KeyOutcome.changed, s.handleKey(.{ .keysym = 'w', .ctrl = true }));
    try std.testing.expectEqualStrings("one ", s.passwordText());

    // Empty submit is ignored while idle.
    s.clearPassword();
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .keysym = keysym_return }));

    // Input disabled while checking.
    s.input_disabled = true;
    try std.testing.expectEqual(KeyOutcome.ignored, s.handleKey(.{ .text = "a" }));
    try std.testing.expectEqual(@as(usize, 0), s.password_len);
}

test "time formatting and tick scheduling" {
    var tm: Tm = std.mem.zeroes(Tm);
    tm.tm_year = 126; // 2026
    tm.tm_mon = 11; // December
    tm.tm_mday = 23;
    tm.tm_hour = 14;
    tm.tm_min = 32;
    tm.tm_sec = 5;

    var buf: [128]u8 = undefined;
    try std.testing.expectEqualStrings("2026-12-23 14:32:05", formatTm(&buf, "%Y-%m-%d %H:%M:%S", &tm));
    try std.testing.expectEqualStrings("2026-12-23", formatTm(&buf, "%Y-%m-%d", &tm));

    // formatDateTime uses localtime; only check it produces a plausible non-empty string.
    const s = formatDateTime(&buf, "%Y-%m-%d %H:%M", 1797460341000);
    try std.testing.expect(s.len >= 16);

    try std.testing.expect(containsSeconds("%H:%M:%S"));
    try std.testing.expect(!containsSeconds("%H:%M"));
    try std.testing.expectEqual(@as(i64, 60000), nextTickMs(1500, "%H:%M"));
    try std.testing.expectEqual(@as(i64, 2000), nextTickMs(1500, "%H:%M:%S"));
    try std.testing.expectEqualStrings("acrae@nixos", formatUserHost(&buf, "acrae", "nixos"));
}

test "rows respect toggles and status states" {
    var cfg: config.Config = .{};
    var s: UiState = .{};
    var scratch: [128]u8 = undefined;
    const texts: RowTexts = .{
        .clock = "14:32",
        .date = "Tue 23/12",
        .user_host = "acrae@nixos",
        .layout = "English (US)",
    };

    const idle_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    var has_logo = false;
    var has_clock = false;
    var has_date = false;
    var has_user = false;
    var has_field = false;
    var has_footer = false;
    for (idle_rows) |row| {
        switch (row.kind) {
            .logo => has_logo = true,
            .clock => has_clock = true,
            .date => has_date = true,
            .user_host => has_user = true,
            .field => has_field = true,
            .footer => has_footer = true,
            else => {},
        }
    }
    try std.testing.expect(has_logo and has_clock and has_date and has_user and has_field and has_footer);
    try std.testing.expectEqualStrings("English (US)", idle_rows[idle_rows.len - 1].right_text);

    s.auth_state = .failed;
    s.attempts = 2;
    s.error_message = "Authentication failed";
    const failed_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    var status_text: []const u8 = "";
    for (failed_rows) |row| {
        if (row.kind == .status) status_text = row.text;
    }
    try std.testing.expectEqualStrings("Authentication failed — attempt 2", status_text);

    s.clearPassword();
    s.auth_state = .checking;
    s.caps_lock = true;
    const checking_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    var checking_text: []const u8 = "";
    var caps = false;
    for (checking_rows) |row| {
        if (row.kind == .status) checking_text = row.text;
        if (row.kind == .caps) caps = true;
    }
    try std.testing.expectEqualStrings("Checking…", checking_text);
    try std.testing.expect(caps);

    cfg.ui.show_logo = false;
    cfg.ui.show_hints = false;
    cfg.ui.show_layout = false;
    cfg.ui.show_clock = false;
    cfg.ui.show_date = false;
    cfg.ui.show_user_host = false;
    cfg.ui.show_error = false;
    cfg.ui.show_caps = false;
    const minimal_rows = buildRows(&cfg, &s, texts, &scratch).slice();
    try std.testing.expectEqual(@as(usize, 1), minimal_rows.len);
    try std.testing.expectEqual(RowKind.field, minimal_rows[0].kind);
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
    try std.testing.expect(!cfg2.ui.show_logo);
    try std.testing.expect(!cfg2.ui.show_clock);
    try std.testing.expect(!cfg2.ui.show_hints);

    try std.testing.expectEqual(PreviewState.failed, parsePreviewState("failed").?);
    try std.testing.expectEqual(PreviewState.idle, parsePreviewState("default").?);
    try std.testing.expect(parsePreviewState("bogus") == null);
}
