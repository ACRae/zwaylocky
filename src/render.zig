//! Cairo/Pango renderer for the ly-inspired lock screen.
//!
//! Everything is drawn directly on the Wayland surface: a centered single-line
//! box, a large Pango-rendered clock, date, `< action >` selector, fixed login
//! row, password row (only on unlock), status line and footer hints/layout.
//! Drawing happens in device pixels with font descriptions scaled by the output
//! scale, so `--preview` at scale N matches a live output at scale N.

const std = @import("std");
const config = @import("config.zig");
const ui = @import("ui.zig");
const background = @import("background.zig");

pub const Rgb = struct {
    r: u8,
    g: u8,
    b: u8,
};

pub const Rgba = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,
};

const cairo_t = opaque {};
const cairo_surface_t = opaque {};
const cairo_font_options_t = opaque {};
const pango_layout_t = opaque {};
const pango_context_t = opaque {};
const pango_font_description_t = opaque {};
const g_object = opaque {};

const CAIRO_FORMAT_ARGB32: c_int = 0;
const CAIRO_OPERATOR_SOURCE: c_int = 1;
const CAIRO_OPERATOR_OVER: c_int = 2;
const CAIRO_ANTIALIAS_NONE: c_int = 1;
const CAIRO_ANTIALIAS_SUBPIXEL: c_int = 3;
const CAIRO_ANTIALIAS_BEST: c_int = 6;
const CAIRO_SUBPIXEL_ORDER_RGB: c_int = 1;
const CAIRO_STATUS_SUCCESS: c_int = 0;

extern "c" fn cairo_image_surface_create_for_data(data: [*]u8, format: c_int, width: c_int, height: c_int, stride: c_int) ?*cairo_surface_t;
extern "c" fn cairo_image_surface_create_from_png(filename: [*:0]const u8) ?*cairo_surface_t;
extern "c" fn cairo_image_surface_get_width(surface: *cairo_surface_t) c_int;
extern "c" fn cairo_image_surface_get_height(surface: *cairo_surface_t) c_int;
extern "c" fn cairo_surface_status(surface: *cairo_surface_t) c_int;
extern "c" fn cairo_surface_flush(surface: *cairo_surface_t) void;
extern "c" fn cairo_surface_mark_dirty(surface: *cairo_surface_t) void;
extern "c" fn cairo_surface_destroy(surface: *cairo_surface_t) void;
extern "c" fn cairo_surface_write_to_png(surface: *cairo_surface_t, filename: [*:0]const u8) c_int;
extern "c" fn cairo_create(surface: *cairo_surface_t) ?*cairo_t;
extern "c" fn cairo_destroy(cr: *cairo_t) void;
extern "c" fn cairo_save(cr: *cairo_t) void;
extern "c" fn cairo_restore(cr: *cairo_t) void;
extern "c" fn cairo_set_source_rgb(cr: *cairo_t, r: f64, g: f64, b: f64) void;
extern "c" fn cairo_set_source_rgba(cr: *cairo_t, r: f64, g: f64, b: f64, a: f64) void;
extern "c" fn cairo_set_operator(cr: *cairo_t, op: c_int) void;
extern "c" fn cairo_set_antialias(cr: *cairo_t, antialias: c_int) void;
extern "c" fn cairo_rectangle(cr: *cairo_t, x: f64, y: f64, width: f64, height: f64) void;
extern "c" fn cairo_fill(cr: *cairo_t) void;
extern "c" fn cairo_paint(cr: *cairo_t) void;
extern "c" fn cairo_move_to(cr: *cairo_t, x: f64, y: f64) void;
extern "c" fn cairo_translate(cr: *cairo_t, tx: f64, ty: f64) void;
extern "c" fn cairo_scale(cr: *cairo_t, sx: f64, sy: f64) void;
extern "c" fn cairo_set_source_surface(cr: *cairo_t, surface: *cairo_surface_t, x: f64, y: f64) void;
extern "c" fn cairo_font_options_create() ?*cairo_font_options_t;
extern "c" fn cairo_font_options_destroy(options: *cairo_font_options_t) void;
extern "c" fn cairo_font_options_set_antialias(options: *cairo_font_options_t, antialias: c_int) void;
extern "c" fn cairo_font_options_set_subpixel_order(options: *cairo_font_options_t, order: c_int) void;
extern "c" fn cairo_set_font_options(cr: *cairo_t, options: *const cairo_font_options_t) void;

extern "c" fn pango_font_description_from_string(str: [*:0]const u8) ?*pango_font_description_t;
extern "c" fn pango_font_description_free(desc: *pango_font_description_t) void;
extern "c" fn pango_font_description_copy(desc: *const pango_font_description_t) ?*pango_font_description_t;
extern "c" fn pango_font_description_get_size(desc: *const pango_font_description_t) c_int;
extern "c" fn pango_font_description_set_size(desc: *pango_font_description_t, size: c_int) void;
extern "c" fn pango_font_description_get_size_is_absolute(desc: *const pango_font_description_t) c_int;
extern "c" fn pango_font_description_set_absolute_size(desc: *pango_font_description_t, size: f64) void;
extern "c" fn pango_layout_set_font_description(layout: *pango_layout_t, desc: *const pango_font_description_t) void;
extern "c" fn pango_layout_set_text(layout: *pango_layout_t, text: [*]const u8, length: c_int) void;
extern "c" fn pango_layout_get_pixel_size(layout: *pango_layout_t, width: *c_int, height: *c_int) void;
extern "c" fn pango_layout_get_context(layout: *pango_layout_t) ?*pango_context_t;
extern "c" fn pango_context_set_round_glyph_positions(context: *pango_context_t, round: c_int) void;
extern "c" fn pango_layout_set_single_paragraph_mode(layout: *pango_layout_t, setting: c_int) void;
extern "c" fn pango_cairo_create_layout(cr: *cairo_t) ?*pango_layout_t;
extern "c" fn pango_cairo_update_layout(cr: *cairo_t, layout: *pango_layout_t) void;
extern "c" fn pango_cairo_show_layout(cr: *cairo_t, layout: *pango_layout_t) void;
extern "c" fn pango_cairo_context_set_font_options(context: *pango_context_t, options: *const cairo_font_options_t) void;
extern "c" fn g_object_unref(object: *g_object) void;

pub const Palette = struct {
    base: Rgb = .{ .r = 0x1e, .g = 0x1e, .b = 0x2e },
    panel: Rgb = .{ .r = 0x18, .g = 0x18, .b = 0x25 },
    border: Rgb = .{ .r = 0x89, .g = 0xb4, .b = 0xfa },
    text: Rgb = .{ .r = 0xcd, .g = 0xd6, .b = 0xf4 },
    muted: Rgb = .{ .r = 0x7f, .g = 0x84, .b = 0x9c },
    err: Rgb = .{ .r = 0xf3, .g = 0x8b, .b = 0xa8 },
    warning: Rgb = .{ .r = 0xf9, .g = 0xe2, .b = 0xaf },
    accent: Rgb = .{ .r = 0x89, .g = 0xb4, .b = 0xfa },

    pub fn fromConfig(theme: *const config.ThemeConfig) Palette {
        const d: Palette = .{};
        return .{
            .base = rgbOr(theme.background, d.base),
            .panel = rgbOr(theme.panel, d.panel),
            .border = rgbOr(theme.border, d.border),
            .text = rgbOr(theme.text, d.text),
            .muted = rgbOr(theme.muted, d.muted),
            .err = rgbOr(theme.error_color, d.err),
            .warning = rgbOr(theme.warning, d.warning),
            .accent = rgbOr(theme.accent, d.accent),
        };
    }
};

fn rgbOr(spec: []const u8, fallback: Rgb) Rgb {
    const c = config.parseHexColor(spec) orelse return fallback;
    return .{ .r = c[0], .g = c[1], .b = c[2] };
}

const ClockGlyph = struct {
    cols: i32,
    rows: [5][]const u8,
};

/// Block-ASCII digits for the big clock (same Cairo-square style as the old
/// zwaylocky logo). Returns null for unsupported characters, in which case the
/// clock falls back to large Pango text.
fn clockGlyph(ch: u8) ?ClockGlyph {
    return switch (ch) {
        '0' => .{ .cols = 5, .rows = .{ "█████", "█   █", "█   █", "█   █", "█████" } },
        '1' => .{ .cols = 5, .rows = .{ "  █  ", " ██  ", "  █  ", "  █  ", "█████" } },
        '2' => .{ .cols = 5, .rows = .{ "█████", "    █", "█████", "█    ", "█████" } },
        '3' => .{ .cols = 5, .rows = .{ "█████", "    █", " ████", "    █", "█████" } },
        '4' => .{ .cols = 5, .rows = .{ "█   █", "█   █", "█████", "    █", "    █" } },
        '5' => .{ .cols = 5, .rows = .{ "█████", "█    ", "█████", "    █", "█████" } },
        '6' => .{ .cols = 5, .rows = .{ "█████", "█    ", "█████", "█   █", "█████" } },
        '7' => .{ .cols = 5, .rows = .{ "█████", "    █", "   █ ", "  █  ", "  █  " } },
        '8' => .{ .cols = 5, .rows = .{ "█████", "█   █", "█████", "█   █", "█████" } },
        '9' => .{ .cols = 5, .rows = .{ "█████", "█   █", "█████", "    █", "█████" } },
        ':' => .{ .cols = 1, .rows = .{ " ", "█", " ", "█", " " } },
        ' ' => .{ .cols = 2, .rows = .{ "  ", "  ", "  ", "  ", "  " } },
        else => null,
    };
}

fn clockBlockCols(text: []const u8) ?i32 {
    if (text.len == 0) return null;
    var cols: i32 = 0;
    for (text, 0..) |ch, idx| {
        const g = clockGlyph(ch) orelse return null;
        cols += g.cols;
        if (idx + 1 < text.len) cols += 1;
    }
    return cols;
}

fn clockBlockPx(canvas: *const Canvas, content_w: i32, cols: i32) i32 {
    if (cols <= 0) return 2;
    // 1.25x cell width (20% smaller than the previous 1.5x block clock).
    const desired = @max(2, @divTrunc(canvas.cell_w * 5, 4));
    const max_fit = @divTrunc(content_w, cols);
    return @max(2, @min(desired, max_fit));
}

fn clockGap(canvas: *const Canvas) i32 {
    // Original tighter gap between the clock and the date.
    return @max(2 * canvas.scale, @divTrunc(canvas.line_h, 3));
}

fn smallGap(canvas: *const Canvas) i32 {
    return @max(2 * canvas.scale, @divTrunc(canvas.line_h * 2, 5));
}

fn drawClockGlyph(canvas: *Canvas, g: ClockGlyph, x: i32, y: i32, block: i32, color: Rgb) void {
    var r: usize = 0;
    while (r < 5) : (r += 1) {
        const line = g.rows[r];
        var p: usize = 0;
        var col: i32 = 0;
        while (p < line.len) {
            if (line[p] == ' ') {
                p += 1;
                col += 1;
            } else if (p + 3 <= line.len and line[p] == 0xe2 and line[p + 1] == 0x96 and line[p + 2] == 0x88) {
                canvas.fillRect(x + col * block, y + @as(i32, @intCast(r)) * block, block, block, color);
                p += 3;
                col += 1;
            } else {
                p += 1;
                col += 1;
            }
        }
    }
}

pub const TextFont = enum { base, big };

pub const Extents = struct { width: i32, height: i32 };

pub const Canvas = struct {
    surface: *cairo_surface_t,
    cr: *cairo_t,
    font_options: *cairo_font_options_t,
    font_desc: *pango_font_description_t,
    big_desc: *pango_font_description_t,
    width: i32,
    height: i32,
    scale: i32,
    cell_w: i32,
    line_h: i32,
    big_line_h: i32,
    fonts_ok: bool,

    pub fn init(allocator: std.mem.Allocator, pixels: [*]u8, width: i32, height: i32, scale: i32, font: []const u8, font_size: f64) !Canvas {
        if (width <= 0 or height <= 0) return error.InvalidSize;
        const surface = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_ARGB32, width, height, width * 4) orelse return error.CairoFailed;
        errdefer cairo_surface_destroy(surface);
        cairo_surface_mark_dirty(surface);

        const cr = cairo_create(surface) orelse return error.CairoFailed;
        errdefer cairo_destroy(cr);

        const font_options = cairo_font_options_create() orelse return error.CairoFailed;
        errdefer cairo_font_options_destroy(font_options);
        cairo_font_options_set_antialias(font_options, CAIRO_ANTIALIAS_SUBPIXEL);
        cairo_font_options_set_subpixel_order(font_options, CAIRO_SUBPIXEL_ORDER_RGB);
        cairo_set_font_options(cr, font_options);
        cairo_set_antialias(cr, CAIRO_ANTIALIAS_BEST);

        const font_z = try allocator.dupeSentinel(u8, font, 0);
        defer allocator.free(font_z);
        const font_desc = pango_font_description_from_string(font_z.ptr) orelse return error.PangoFailed;
        errdefer pango_font_description_free(font_desc);

        const s: i32 = if (scale < 1) 1 else if (scale > 16) 16 else scale;
        const pango_scale: f64 = 1024.0;
        const pts: f64 = if (font_size > 0.0) font_size else 11.0;
        const base_units: c_int = @intFromFloat(@round(pts * pango_scale * @as(f64, @floatFromInt(s))));
        if (pango_font_description_get_size_is_absolute(font_desc) != 0) {
            pango_font_description_set_absolute_size(font_desc, @floatFromInt(base_units));
        } else {
            pango_font_description_set_size(font_desc, base_units);
        }

        // Big clock: 2.5x the base font size, rendered directly with Pango.
        const big_desc = pango_font_description_copy(font_desc) orelse return error.PangoFailed;
        errdefer pango_font_description_free(big_desc);
        const big_size = pango_font_description_get_size(big_desc);
        if (pango_font_description_get_size_is_absolute(big_desc) != 0) {
            pango_font_description_set_absolute_size(big_desc, @as(f64, @floatFromInt(big_size)) * 5.0 / 2.0);
        } else {
            pango_font_description_set_size(big_desc, @divTrunc(big_size * 5, 2));
        }

        var canvas = Canvas{
            .surface = surface,
            .cr = cr,
            .font_options = font_options,
            .font_desc = font_desc,
            .big_desc = big_desc,
            .width = width,
            .height = height,
            .scale = s,
            .cell_w = 0,
            .line_h = 0,
            .big_line_h = 0,
            .fonts_ok = false,
        };

        const m = canvas.measure(.base, "M");
        const line = canvas.measure(.base, "Ag");
        const big_line = canvas.measure(.big, "20:56");
        canvas.fonts_ok = m.width >= @max(2, s);
        canvas.cell_w = if (m.width > 0) m.width else 9 * s;
        canvas.line_h = if (line.height > 0) line.height else 20 * s;
        canvas.big_line_h = if (big_line.height > 0) big_line.height else @divTrunc(canvas.line_h * 5, 2);
        return canvas;
    }

    pub fn deinit(self: *Canvas) void {
        cairo_surface_flush(self.surface);
        pango_font_description_free(self.font_desc);
        pango_font_description_free(self.big_desc);
        cairo_font_options_destroy(self.font_options);
        cairo_destroy(self.cr);
        cairo_surface_destroy(self.surface);
    }

    fn makeLayout(self: *Canvas, font: TextFont, text: []const u8) ?*pango_layout_t {
        if (text.len == 0) return null;
        const layout = pango_cairo_create_layout(self.cr) orelse return null;
        const ctx = pango_layout_get_context(layout) orelse {
            g_object_unref(@ptrCast(layout));
            return null;
        };
        pango_context_set_round_glyph_positions(ctx, 0);
        pango_cairo_context_set_font_options(ctx, self.font_options);
        pango_layout_set_single_paragraph_mode(layout, 1);
        pango_layout_set_font_description(layout, if (font == .big) self.big_desc else self.font_desc);
        pango_layout_set_text(layout, text.ptr, @intCast(text.len));
        pango_cairo_update_layout(self.cr, layout);
        return layout;
    }

    pub fn measure(self: *Canvas, font: TextFont, text: []const u8) Extents {
        const layout = self.makeLayout(font, text) orelse return .{ .width = 0, .height = 0 };
        defer g_object_unref(@ptrCast(layout));
        var w: c_int = 0;
        var h: c_int = 0;
        pango_layout_get_pixel_size(layout, &w, &h);
        return .{ .width = w, .height = h };
    }

    fn setColor(self: *Canvas, color: Rgb) void {
        cairo_set_source_rgb(
            self.cr,
            @as(f64, @floatFromInt(color.r)) / 255.0,
            @as(f64, @floatFromInt(color.g)) / 255.0,
            @as(f64, @floatFromInt(color.b)) / 255.0,
        );
    }

    fn setColorRgba(self: *Canvas, color: Rgba) void {
        cairo_set_source_rgba(
            self.cr,
            @as(f64, @floatFromInt(color.r)) / 255.0,
            @as(f64, @floatFromInt(color.g)) / 255.0,
            @as(f64, @floatFromInt(color.b)) / 255.0,
            @as(f64, @floatFromInt(color.a)) / 255.0,
        );
    }

    pub fn fill(self: *Canvas, color: Rgb) void {
        cairo_save(self.cr);
        cairo_set_operator(self.cr, CAIRO_OPERATOR_SOURCE);
        self.setColor(color);
        cairo_paint(self.cr);
        cairo_restore(self.cr);
    }

    pub fn fillRect(self: *Canvas, x: i32, y: i32, w: i32, h: i32, color: Rgb) void {
        self.fillRectRgba(x, y, w, h, .{ .r = color.r, .g = color.g, .b = color.b });
    }

    pub fn fillRectRgba(self: *Canvas, x: i32, y: i32, w: i32, h: i32, color: Rgba) void {
        if (w <= 0 or h <= 0 or color.a == 0) return;
        cairo_save(self.cr);
        cairo_set_operator(self.cr, if (color.a == 255) CAIRO_OPERATOR_SOURCE else CAIRO_OPERATOR_OVER);
        self.setColorRgba(color);
        cairo_set_antialias(self.cr, CAIRO_ANTIALIAS_NONE);
        cairo_rectangle(self.cr, @floatFromInt(x), @floatFromInt(y), @floatFromInt(w), @floatFromInt(h));
        cairo_fill(self.cr);
        cairo_restore(self.cr);
    }

    pub fn drawText(self: *Canvas, font: TextFont, x: f64, y: f64, text: []const u8, color: Rgb) void {
        const layout = self.makeLayout(font, text) orelse return;
        defer g_object_unref(@ptrCast(layout));
        cairo_save(self.cr);
        cairo_set_operator(self.cr, CAIRO_OPERATOR_OVER);
        self.setColor(color);
        cairo_move_to(self.cr, x, y);
        pango_cairo_show_layout(self.cr, layout);
        cairo_restore(self.cr);
    }

    /// Draws the background image (PNG) according to the configured scaling and
    /// dim overlay. Returns false if the image could not be loaded.
    pub fn drawBackgroundImage(self: *Canvas, cfg: *const config.Config) bool {
        const path = cfg.background.image orelse return false;
        var path_buf: [512]u8 = @splat(0);
        if (path.len == 0 or path.len >= path_buf.len) return false;
        @memcpy(path_buf[0..path.len], path);
        const img = cairo_image_surface_create_from_png(@ptrCast(&path_buf)) orelse return false;
        defer cairo_surface_destroy(img);
        if (cairo_surface_status(img) != CAIRO_STATUS_SUCCESS) return false;
        const iw = cairo_image_surface_get_width(img);
        const ih = cairo_image_surface_get_height(img);
        if (iw <= 0 or ih <= 0) return false;

        const r = background.scaledRect(@floatFromInt(self.width), @floatFromInt(self.height), @floatFromInt(iw), @floatFromInt(ih), cfg.background.scaling);
        if (r.w > 0 and r.h > 0) {
            cairo_save(self.cr);
            cairo_set_operator(self.cr, CAIRO_OPERATOR_OVER);
            cairo_translate(self.cr, r.x, r.y);
            cairo_scale(self.cr, r.w / @as(f64, @floatFromInt(iw)), r.h / @as(f64, @floatFromInt(ih)));
            cairo_set_source_surface(self.cr, img, 0, 0);
            cairo_paint(self.cr);
            cairo_restore(self.cr);
        }
        const alpha = background.dimAlpha(cfg.background.dim);
        if (alpha > 0) self.fillRectRgba(0, 0, self.width, self.height, .{ .r = 0, .g = 0, .b = 0, .a = alpha });
        return true;
    }

    pub fn writePng(self: *Canvas, allocator: std.mem.Allocator, path: []const u8) !void {
        const z = try allocator.dupeSentinel(u8, path, 0);
        defer allocator.free(z);
        cairo_surface_flush(self.surface);
        const status = cairo_surface_write_to_png(self.surface, z.ptr);
        if (status != CAIRO_STATUS_SUCCESS) return error.PngWriteFailed;
    }
};

const RowMetric = struct {
    width: i32,
    height: i32,
};

const Layout = struct {
    panel_x: i32,
    panel_y: i32,
    panel_w: i32,
    panel_h: i32,
    content_x: i32,
    content_y: i32,
    content_w: i32,
    content_h: i32,
    border: i32,
    pad_x: i32,
    pad_y: i32,
    selector_w: i32,
    clock_block: i32,
    clock_cols: i32,
};

fn rowHeight(canvas: *Canvas, row: ui.Row) i32 {
    return switch (row.kind) {
        .clock => canvas.big_line_h,
        .gap => smallGap(canvas),
        else => canvas.line_h,
    };
}

fn fieldLabelPrefix(uppercase: bool) []const u8 {
    return if (uppercase) "Password : " else "password : ";
}

fn loginLabelPrefix(uppercase: bool) []const u8 {
    return if (uppercase) "Login : " else "login : ";
}

fn measureRow(canvas: *Canvas, row: ui.Row, state: *const ui.UiState, cfg: *const config.Config) RowMetric {
    const h = rowHeight(canvas, row);
    switch (row.kind) {
        .spacer, .gap => return .{ .width = 0, .height = h },
        .clock => return .{ .width = canvas.measure(.big, row.text).width, .height = h },
        .action => {
            const arrow_w = canvas.measure(.base, "<").width;
            const label_w = canvas.measure(.base, row.text).width;
            const min_w = 2 * arrow_w + 3 * canvas.cell_w + label_w;
            return .{ .width = min_w, .height = h };
        },
        .login => {
            const label = canvas.measure(.base, loginLabelPrefix(cfg.ui.uppercase)).width;
            const value = canvas.measure(.base, row.text).width;
            return .{ .width = label + value, .height = h };
        },
        .password => {
            const label = canvas.measure(.base, fieldLabelPrefix(cfg.ui.uppercase)).width;
            const shown = @min(state.bulletCount(), 24);
            return .{ .width = label + (@as(i32, @intCast(shown)) + 1) * canvas.cell_w, .height = h };
        },
        .footer => {
            const left = canvas.measure(.base, row.text).width;
            const right = canvas.measure(.base, row.right_text).width;
            const gap = if (left > 0 and right > 0) canvas.cell_w else 0;
            return .{ .width = left + gap + right, .height = h };
        },
        else => return .{ .width = canvas.measure(.base, row.text).width, .height = h },
    }
}

fn centeredOffset(total: i32, size: i32) i32 {
    if (size >= total) return 0;
    return @divFloor(total - size, 2);
}

fn computeLayout(canvas: *Canvas, cfg: *const config.Config, state: *const ui.UiState, rows: []const ui.Row) Layout {
    const border: i32 = @max(1, canvas.scale);
    const pad_x: i32 = cfg.ui.padding_x * canvas.cell_w;
    const pad_y: i32 = cfg.ui.padding_y * canvas.line_h;

    var clock_text: []const u8 = "";
    for (rows) |row| {
        if (row.kind == .clock) {
            clock_text = row.text;
            break;
        }
    }
    const clock_cols_opt = clockBlockCols(clock_text);

    var rows_min_w: i32 = 0;
    var non_clock_h: i32 = 0;
    var clock_fallback_h: i32 = 0;
    var has_clock = false;
    for (rows) |row| {
        if (row.kind == .clock) has_clock = true;
        if (row.kind == .clock and clock_cols_opt != null) continue; // measured after content width is known
        const m = measureRow(canvas, row, state, cfg);
        if (m.width > rows_min_w) rows_min_w = m.width;
        if (row.kind == .clock) {
            clock_fallback_h = m.height;
        } else {
            non_clock_h += m.height;
        }
    }

    var content_w = rows_min_w;
    if (cfg.ui.panel_width > 0) {
        const target_content = cfg.ui.panel_width * canvas.cell_w - 2 * pad_x - 2 * border;
        if (target_content > content_w) content_w = target_content;
    } else {
        const min_auto = 50 * canvas.cell_w;
        if (content_w < min_auto) content_w = min_auto;
    }

    // Fit within the output with a small margin on narrow outputs.
    const margin = 8 * canvas.scale;
    const max_panel = canvas.width - 2 * margin;
    const max_content = if (max_panel > 2 * pad_x + 2 * border) max_panel - 2 * pad_x - 2 * border else 1;
    if (content_w > max_content) content_w = max_content;
    if (content_w < 1) content_w = 1;

    var clock_block: i32 = 0;
    var clock_cols: i32 = 0;
    var clock_h: i32 = 0;
    if (clock_cols_opt) |cols| {
        clock_cols = cols;
        clock_block = clockBlockPx(canvas, content_w, cols);
        clock_h = 5 * clock_block + (if (has_clock) clockGap(canvas) else 0);
    } else {
        clock_h = clock_fallback_h + (if (has_clock) clockGap(canvas) else 0);
    }
    const content_h = non_clock_h + clock_h;

    // Action selector width: configured cells, clamped to the content width.
    var selector_w: i32 = if (cfg.ui.selector_width > 0) cfg.ui.selector_width * canvas.cell_w else content_w;
    if (selector_w > content_w) selector_w = content_w;
    if (selector_w < 1) selector_w = content_w;

    const panel_w = content_w + 2 * pad_x + 2 * border;
    const panel_h = content_h + 2 * pad_y + 2 * border;
    const panel_x = centeredOffset(canvas.width, panel_w);
    const panel_y = centeredOffset(canvas.height, panel_h);
    return .{
        .panel_x = panel_x,
        .panel_y = panel_y,
        .panel_w = panel_w,
        .panel_h = panel_h,
        .content_x = panel_x + border + pad_x,
        .content_y = panel_y + border + pad_y,
        .content_w = content_w,
        .content_h = content_h,
        .border = border,
        .pad_x = pad_x,
        .pad_y = pad_y,
        .selector_w = selector_w,
        .clock_block = clock_block,
        .clock_cols = clock_cols,
    };
}

fn drawBorder(canvas: *Canvas, l: Layout, color: Rgb) void {
    const t = l.border;
    canvas.fillRect(l.panel_x, l.panel_y, l.panel_w, t, color);
    canvas.fillRect(l.panel_x, l.panel_y + l.panel_h - t, l.panel_w, t, color);
    canvas.fillRect(l.panel_x, l.panel_y, t, l.panel_h, color);
    canvas.fillRect(l.panel_x + l.panel_w - t, l.panel_y, t, l.panel_h, color);
}

fn verticalTextY(row_y: i32, row_h: i32, text_h: i32) i32 {
    const off = @divFloor(row_h - text_h, 2);
    return row_y + (if (off > 0) off else 0);
}

fn drawPasswordRow(canvas: *Canvas, l: Layout, row_y: i32, state: *const ui.UiState, cfg: *const config.Config, palette: Palette) void {
    if (state.action != .unlock) return;
    const prefix = fieldLabelPrefix(cfg.ui.uppercase);
    const prefix_m = canvas.measure(.base, prefix);
    const cell = canvas.cell_w;
    const ty = verticalTextY(row_y, canvas.line_h, canvas.measure(.base, "Ag").height);
    var x = l.content_x;
    canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), prefix, palette.muted);
    x += prefix_m.width;

    const total_bullets = state.bulletCount();
    const room = l.content_w - prefix_m.width - cell;
    const max_bullets: usize = if (room > 0) @intCast(@divTrunc(room, cell)) else 0;
    const shown: usize = @min(total_bullets, max_bullets);

    // Draw '*' mask characters on explicit cell positions so the cursor cannot
    // drift from cumulative glyph-advance rounding.
    var i: usize = 0;
    var tx = x;
    while (i < shown) : (i += 1) {
        canvas.drawText(.base, @floatFromInt(tx), @floatFromInt(ty), "*", palette.text);
        tx += cell;
    }
    if (!state.input_disabled) {
        const cursor_w = @max(2 * canvas.scale, cell - 2 * canvas.scale);
        const cursor_h = @max(2 * canvas.scale, canvas.line_h - 6 * canvas.scale);
        const cursor_y = row_y + @divFloor(canvas.line_h - cursor_h, 2);
        canvas.fillRect(tx, cursor_y, cursor_w, cursor_h, palette.accent);
    }
}

/// Render the complete lock screen (background + panel) into the canvas.
pub fn render(canvas: *Canvas, cfg: *const config.Config, state: *const ui.UiState, texts: ui.RowTexts) void {
    const palette = Palette.fromConfig(&cfg.theme);
    canvas.fill(palette.base);
    _ = canvas.drawBackgroundImage(cfg);

    var scratch: [320]u8 = undefined;
    const rows_struct = ui.buildRows(cfg, state, texts, &scratch);
    const rows = rows_struct.slice();
    const l = computeLayout(canvas, cfg, state, rows);

    canvas.fillRect(l.panel_x, l.panel_y, l.panel_w, l.panel_h, palette.panel);
    drawBorder(canvas, l, palette.border);

    var y = l.content_y;
    for (rows) |row| {
        const row_h = if (row.kind == .clock)
            (if (l.clock_block > 0) 5 * l.clock_block else rowHeight(canvas, row)) + clockGap(canvas)
        else
            rowHeight(canvas, row);
        const m = measureRow(canvas, row, state, cfg);
        switch (row.kind) {
            .spacer, .gap => {},
            .clock => {
                if (l.clock_block > 0 and l.clock_cols > 0) {
                    const block = l.clock_block;
                    const cols = l.clock_cols;
                    var cur_x = l.content_x + centeredOffset(l.content_w, cols * block);
                    for (row.text) |ch| {
                        const g = clockGlyph(ch) orelse continue;
                        drawClockGlyph(canvas, g, cur_x, y, block, palette.accent);
                        cur_x += (g.cols + 1) * block;
                    }
                } else {
                    const x = l.content_x + centeredOffset(l.content_w, m.width);
                    const ty = verticalTextY(y, row_h, m.height);
                    canvas.drawText(.big, @floatFromInt(x), @floatFromInt(ty), row.text, palette.accent);
                }
            },
            .date => {
                const x = l.content_x + centeredOffset(l.content_w, m.width);
                const ty = verticalTextY(y, row_h, m.height);
                canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, palette.muted);
            },
            .action => {
                const arrow_w = canvas.measure(.base, "<").width;
                const label_w = canvas.measure(.base, row.text).width;
                const sel_x = l.content_x + centeredOffset(l.content_w, l.selector_w);
                const ty = verticalTextY(y, row_h, m.height);
                canvas.drawText(.base, @floatFromInt(sel_x), @floatFromInt(ty), "<", palette.muted);
                canvas.drawText(.base, @floatFromInt(sel_x + l.selector_w - arrow_w), @floatFromInt(ty), ">", palette.muted);
                const label_x = sel_x + centeredOffset(l.selector_w, label_w);
                canvas.drawText(.base, @floatFromInt(label_x), @floatFromInt(ty), row.text, palette.text);
            },
            .login => {
                const label = loginLabelPrefix(cfg.ui.uppercase);
                const label_m = canvas.measure(.base, label);
                const ty = verticalTextY(y, row_h, m.height);
                canvas.drawText(.base, @floatFromInt(l.content_x), @floatFromInt(ty), label, palette.muted);
                canvas.drawText(.base, @floatFromInt(l.content_x + label_m.width), @floatFromInt(ty), row.text, palette.text);
            },
            .password => drawPasswordRow(canvas, l, y, state, cfg, palette),
            .footer => {
                const left_w = canvas.measure(.base, row.text).width;
                const right_w = canvas.measure(.base, row.right_text).width;
                const ty = verticalTextY(y, row_h, m.height);
                if (left_w > 0) {
                    const color: Rgb = if (state.action == .unlock) blk: {
                        if (state.auth_state == .failed) break :blk palette.err;
                        if (state.auth_state == .checking) break :blk palette.muted;
                        if (state.caps_lock) break :blk palette.warning;
                        break :blk palette.muted;
                    } else if (state.action_status_error) palette.err else palette.muted;
                    canvas.drawText(.base, @floatFromInt(l.content_x), @floatFromInt(ty), row.text, color);
                }
                if (right_w > 0) {
                    const rx = l.content_x + l.content_w - right_w;
                    canvas.drawText(.base, @floatFromInt(rx), @floatFromInt(ty), row.right_text, palette.accent);
                }
            },
        }
        y += row_h;
    }
}

/// Convenience for preview rendering into a caller-allocated ARGB8888 buffer.
pub fn renderPreview(
    allocator: std.mem.Allocator,
    pixels: [*]u8,
    width: i32,
    height: i32,
    scale: i32,
    cfg: *const config.Config,
    state: *const ui.UiState,
    texts: ui.RowTexts,
    out_png: []const u8,
) !void {
    var canvas = try Canvas.init(allocator, pixels, width, height, scale, cfg.font, cfg.font_size);
    defer canvas.deinit();
    render(&canvas, cfg, state, texts);
    try canvas.writePng(allocator, out_png);
}

// --- tests -------------------------------------------------------------------------

fn pixelAt(pixels: []const u8, width: i32, x: i32, y: i32) Rgb {
    const idx: usize = (@as(usize, @intCast(y)) * @as(usize, @intCast(width)) + @as(usize, @intCast(x))) * 4;
    return .{ .r = pixels[idx + 2], .g = pixels[idx + 1], .b = pixels[idx] };
}

fn colorClose(a: Rgb, b: Rgb, tol: i32) bool {
    const dr = @abs(@as(i32, a.r) - @as(i32, b.r));
    const dg = @abs(@as(i32, a.g) - @as(i32, b.g));
    const db = @abs(@as(i32, a.b) - @as(i32, b.b));
    return dr <= tol and dg <= tol and db <= tol;
}

test "palette falls back on invalid colors and parses valid ones" {
    const p = Palette.fromConfig(&.{ .background = "#010203", .border = "#ff00ff" });
    try std.testing.expectEqual(Rgb{ .r = 1, .g = 2, .b = 3 }, p.base);
    try std.testing.expectEqual(Rgb{ .r = 255, .g = 0, .b = 255 }, p.border);
    const p2 = Palette.fromConfig(&.{ .background = "nope" });
    try std.testing.expectEqual(Rgb{ .r = 0x1e, .g = 0x1e, .b = 0x2e }, p2.base);
}

test "rendered background and centered panel geometry" {
    const alloc = std.heap.page_allocator;
    const w: i32 = 960;
    const h: i32 = 540;
    const len: usize = @intCast(w * h * 4);
    const pixels = try alloc.alloc(u8, len);
    defer alloc.free(pixels);

    var cfg: config.Config = .{};
    cfg.font = "monospace";
    cfg.font_size = 12.0;
    var state: ui.UiState = .{};
    const palette = Palette.fromConfig(&cfg.theme);
    const texts: ui.RowTexts = .{ .clock = "20:56", .date = "2026-12-23", .login = "acrae@nixos", .layout = "English (US)" };

    var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font, cfg.font_size);
    const fonts_ok = canvas.fonts_ok;
    render(&canvas, &cfg, &state, texts);
    canvas.deinit();

    try std.testing.expect(colorClose(pixelAt(pixels, w, 0, 0), palette.base, 1));

    var min_x: i32 = w;
    var min_y: i32 = h;
    var max_x: i32 = -1;
    var max_y: i32 = -1;
    var yy: i32 = 0;
    while (yy < h) : (yy += 1) {
        var xx: i32 = 0;
        while (xx < w) : (xx += 1) {
            if (!colorClose(pixelAt(pixels, w, xx, yy), palette.base, 1)) {
                if (xx < min_x) min_x = xx;
                if (xx > max_x) max_x = xx;
                if (yy < min_y) min_y = yy;
                if (yy > max_y) max_y = yy;
            }
        }
    }
    try std.testing.expect(max_x >= min_x and max_y >= min_y);
    const pw = max_x - min_x + 1;
    const ph = max_y - min_y + 1;
    try std.testing.expect(pw > 100 and ph > 80);
    try std.testing.expect(@abs(min_x - @divTrunc(w - pw, 2)) <= 2);
    try std.testing.expect(@abs(min_y - @divTrunc(h - ph, 2)) <= 2);
    try std.testing.expect(!colorClose(pixelAt(pixels, w, @divTrunc(w, 2), @divTrunc(h, 2)), palette.base, 1));

    if (fonts_ok) {
        var seen_accent = false;
        var seen_border = false;
        var seen_text = false;
        yy = min_y;
        while (yy <= max_y) : (yy += 1) {
            var xx = min_x;
            while (xx <= max_x) : (xx += 1) {
                const p = pixelAt(pixels, w, xx, yy);
                if (colorClose(p, palette.accent, 60)) seen_accent = true;
                if (colorClose(p, palette.border, 20)) seen_border = true;
                if (colorClose(p, palette.text, 30)) seen_text = true;
            }
        }
        try std.testing.expect(seen_accent);
        try std.testing.expect(seen_border);
        try std.testing.expect(seen_text);
    }
}

test "failed and caps states render their accent colors" {
    const alloc = std.heap.page_allocator;
    const w: i32 = 960;
    const h: i32 = 540;
    const len: usize = @intCast(w * h * 4);
    const pixels = try alloc.alloc(u8, len);
    defer alloc.free(pixels);

    var cfg: config.Config = .{};
    cfg.font = "monospace";
    cfg.font_size = 12.0;
    const texts: ui.RowTexts = .{ .clock = "20:56", .date = "2026-12-23", .login = "acrae@nixos", .layout = "English (US)" };
    const palette = Palette.fromConfig(&cfg.theme);
    const check = struct {
        fn hasColor(buf: []u8, width: i32, height: i32, want: Rgb, tol: i32) bool {
            var i: usize = 0;
            const count = @as(usize, @intCast(width * height));
            while (i < count) : (i += 1) {
                const p = Rgb{ .r = buf[i * 4 + 2], .g = buf[i * 4 + 1], .b = buf[i * 4] };
                if (colorClose(p, want, tol)) return true;
            }
            return false;
        }
    };

    {
        var state: ui.UiState = .{ .auth_state = .failed, .attempts = 2, .error_message = "authentication failed" };
        var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font, cfg.font_size);
        const fonts_ok = canvas.fonts_ok;
        render(&canvas, &cfg, &state, texts);
        canvas.deinit();
        if (fonts_ok) {
            try std.testing.expect(check.hasColor(pixels, w, h, palette.err, 70));
            try std.testing.expect(!check.hasColor(pixels, w, h, palette.warning, 30));
        }
    }
    {
        var state: ui.UiState = .{ .caps_lock = true };
        var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font, cfg.font_size);
        const fonts_ok = canvas.fonts_ok;
        render(&canvas, &cfg, &state, texts);
        canvas.deinit();
        if (fonts_ok) {
            try std.testing.expect(check.hasColor(pixels, w, h, palette.warning, 70));
            try std.testing.expect(!check.hasColor(pixels, w, h, palette.err, 30));
        }
    }
    {
        // Non-unlock action: the password row is hidden, so the accent cursor
        // block disappears from the row below the login line.
        var state: ui.UiState = .{ .action = .@"suspend", .action_status = "Suspending…" };
        var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font, cfg.font_size);
        const fonts_ok = canvas.fonts_ok;
        render(&canvas, &cfg, &state, texts);
        canvas.deinit();
        if (fonts_ok) {
            var count_accent: usize = 0;
            var i: usize = 0;
            const count = @as(usize, @intCast(w * h));
            while (i < count) : (i += 1) {
                const p = Rgb{ .r = pixels[i * 4 + 2], .g = pixels[i * 4 + 1], .b = pixels[i * 4] };
                if (colorClose(p, palette.accent, 10)) count_accent += 1;
            }
            try std.testing.expect(count_accent > 0);
        }
    }
}
