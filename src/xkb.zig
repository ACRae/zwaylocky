//! Minimal xkbcommon wrapper for the compositor-provided keymap: UTF-8 text,
//! keysyms, modifiers, Caps Lock and the active layout name.

const std = @import("std");

const Context = opaque {};
const Keymap = opaque {};
const State = opaque {};

extern "c" fn xkb_context_new(flags: c_int) ?*Context;
extern "c" fn xkb_context_unref(context: *Context) void;
extern "c" fn xkb_keymap_new_from_string(context: *Context, string: [*:0]const u8, format: c_int, flags: c_int) ?*Keymap;
extern "c" fn xkb_keymap_unref(keymap: *Keymap) void;
extern "c" fn xkb_state_new(keymap: *Keymap) ?*State;
extern "c" fn xkb_state_unref(state: *State) void;
extern "c" fn xkb_state_update_mask(
    state: *State,
    depressed: u32,
    latched: u32,
    locked: u32,
    depressed_layout: u32,
    latched_layout: u32,
    locked_layout: u32,
) c_int;
extern "c" fn xkb_state_key_get_utf8(state: *State, keycode: u32, buffer: [*]u8, size: usize) c_int;
extern "c" fn xkb_state_key_get_one_sym(state: *State, keycode: u32) u32;
extern "c" fn xkb_state_mod_name_is_active(state: *State, name: [*:0]const u8, component: c_int) c_int;
extern "c" fn xkb_keymap_layout_get_name(keymap: *Keymap, idx: u32) ?[*:0]const u8;
extern "c" fn xkb_keymap_num_layouts(keymap: *Keymap) u32;

const keymap_format_text_v1: c_int = 1;
const xkb_state_mods_locked: c_int = 1 << 2;
const xkb_state_mods_effective: c_int = 1 << 3;

pub const Keyboard = struct {
    context: ?*Context = null,
    keymap: ?*Keymap = null,
    state: ?*State = null,
    layout_group: u32 = 0,

    pub fn deinit(self: *Keyboard) void {
        if (self.state) |s| xkb_state_unref(s);
        if (self.keymap) |k| xkb_keymap_unref(k);
        if (self.context) |c| xkb_context_unref(c);
        self.* = .{};
    }

    pub fn loadKeymap(self: *Keyboard, text: [:0]const u8) void {
        if (self.context == null) self.context = xkb_context_new(0);
        const ctx = self.context orelse return;
        if (self.state) |s| {
            xkb_state_unref(s);
            self.state = null;
        }
        if (self.keymap) |k| {
            xkb_keymap_unref(k);
            self.keymap = null;
        }
        const km = xkb_keymap_new_from_string(ctx, text.ptr, keymap_format_text_v1, 0) orelse return;
        const st = xkb_state_new(km) orelse {
            xkb_keymap_unref(km);
            return;
        };
        self.keymap = km;
        self.state = st;
        self.layout_group = 0;
    }

    pub fn updateModifiers(self: *Keyboard, depressed: u32, latched: u32, locked: u32, group: u32) void {
        self.layout_group = group;
        const st = self.state orelse return;
        _ = xkb_state_update_mask(st, depressed, latched, locked, 0, 0, group);
    }

    /// Translates an evdev Wayland key code into UTF-8 text. Returns an empty
    /// slice for non-text keys.
    pub fn keyText(self: *Keyboard, evdev_keycode: u32, buf: *[16]u8) []const u8 {
        const st = self.state orelse return "";
        // xkbcommon keycodes are evdev keycodes + 8.
        const n = xkb_state_key_get_utf8(st, evdev_keycode + 8, buf, buf.len);
        if (n <= 0) return "";
        const len: usize = @intCast(n);
        if (len > buf.len) return buf[0..buf.len];
        return buf[0..len];
    }

    pub fn oneSym(self: *Keyboard, evdev_keycode: u32) u32 {
        const st = self.state orelse return 0;
        return xkb_state_key_get_one_sym(st, evdev_keycode + 8);
    }

    pub fn capsLock(self: *Keyboard) bool {
        const st = self.state orelse return false;
        return xkb_state_mod_name_is_active(st, "Lock", xkb_state_mods_locked) > 0;
    }

    pub fn ctrlActive(self: *Keyboard) bool {
        const st = self.state orelse return false;
        return xkb_state_mod_name_is_active(st, "Control", xkb_state_mods_effective) > 0;
    }

    /// Super/Mod4 active (used for Mod+Space layout cycling).
    pub fn mod4Active(self: *Keyboard) bool {
        const st = self.state orelse return false;
        if (xkb_state_mod_name_is_active(st, "Mod4", xkb_state_mods_effective) > 0) return true;
        return xkb_state_mod_name_is_active(st, "Super", xkb_state_mods_effective) > 0;
    }

    /// Active layout name from the keymap (display name supplied by sway, e.g.
    /// "Portuguese" / "English (US)"). Returned slice borrows the keymap and is
    /// valid until the next loadKeymap/deinit.
    pub fn layoutName(self: *const Keyboard) []const u8 {
        const km = self.keymap orelse return "";
        const n = xkb_keymap_num_layouts(km);
        if (n == 0) return "";
        const idx = if (self.layout_group < n) self.layout_group else 0;
        const name = xkb_keymap_layout_get_name(km, idx) orelse return "";
        return std.mem.span(name);
    }
};

test "xkb wrapper is safe without a keymap" {
    var k: Keyboard = .{};
    defer k.deinit();
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("", k.keyText(30, &buf));
    try std.testing.expectEqual(@as(u32, 0), k.oneSym(30));
    try std.testing.expect(!k.capsLock());
    try std.testing.expect(!k.ctrlActive());
    try std.testing.expect(!k.mod4Active());
    try std.testing.expectEqualStrings("", k.layoutName());
    k.updateModifiers(0, 0, 0, 1);
    try std.testing.expectEqual(@as(u32, 1), k.layout_group);
    try std.testing.expectEqualStrings("", k.layoutName());
}
