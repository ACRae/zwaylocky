//! Cairo/Pango renderer for the ly-inspired TUI panel.
//!
//! All drawing happens in device pixels: the font description is scaled by the
//! output scale and the panel is laid out with the resulting font metrics, so
//! preview renders at scale N match live lock surfaces at output scale N.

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
extern "c" fn cairo_clip(cr: *cairo_t) void;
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
    logo: Rgb = .{ .r = 0xcb, .g = 0xa6, .b = 0xf7 },
    text: Rgb = .{ .r = 0xcd, .g = 0xd6, .b = 0xf4 },
    muted: Rgb = .{ .r = 0x7f, .g = 0x84, .b = 0x9c },
    field: Rgb = .{ .r = 0x31, .g = 0x32, .b = 0x44 },
    err: Rgb = .{ .r = 0xf3, .g = 0x8b, .b = 0xa8 },
    warning: Rgb = .{ .r = 0xf9, .g = 0xe2, .b = 0xaf },
    accent: Rgb = .{ .r = 0x89, .g = 0xb4, .b = 0xfa },

    pub fn fromConfig(theme: *const config.ThemeConfig) Palette {
        const d: Palette = .{};
        return .{
            .base = rgbOr(theme.background, d.base),
            .panel = rgbOr(theme.panel, d.panel),
            .border = rgbOr(theme.border, d.border),
            .logo = rgbOr(theme.logo, d.logo),
            .text = rgbOr(theme.text, d.text),
            .muted = rgbOr(theme.muted, d.muted),
            .field = rgbOr(theme.field, d.field),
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

    pub fn init(allocator: std.mem.Allocator, pixels: [*]u8, width: i32, height: i32, scale: i32, font: []const u8) !Canvas {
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

        const s: i32 = if (scale < 1) 1 else scale;
        const base_size = pango_font_description_get_size(font_desc);
        const scaled_size: c_int = base_size * @as(c_int, @intCast(if (s > 16) 16 else s));
        if (pango_font_description_get_size_is_absolute(font_desc) != 0) {
            pango_font_description_set_absolute_size(font_desc, @floatFromInt(scaled_size));
        } else {
            pango_font_description_set_size(font_desc, scaled_size);
        }

        const big_desc = pango_font_description_copy(font_desc) orelse return error.PangoFailed;
        errdefer pango_font_description_free(big_desc);
        const big_size = pango_font_description_get_size(big_desc);
        if (pango_font_description_get_size_is_absolute(big_desc) != 0) {
            pango_font_description_set_absolute_size(big_desc, @as(f64, @floatFromInt(big_size)) * 3.0 / 2.0);
        } else {
            pango_font_description_set_size(big_desc, @divTrunc(big_size * 3, 2));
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
        const big_line = canvas.measure(.big, "14:32");
        canvas.fonts_ok = m.width >= @max(2, s);
        canvas.cell_w = if (m.width > 0) m.width else 9 * s;
        canvas.line_h = if (line.height > 0) line.height else 20 * s;
        canvas.big_line_h = if (big_line.height > 0) big_line.height else @divTrunc(canvas.line_h * 3, 2);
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
    /// dim overlay. Returns false if the image could not be loaded (the caller
    /// already filled the solid background).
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

fn cellCount(text: []const u8) i32 {
    var n: i32 = 0;
    for (text) |b| {
        if ((b & 0xC0) != 0x80) n += 1;
    }
    return n;
}

fn countLeadingSpaces(text: []const u8) i32 {
    var n: i32 = 0;
    for (text) |b| {
        if (b == ' ') n += 1 else break;
    }
    return n;
}

fn isBlockLogoRow(text: []const u8) bool {
    if (text.len == 0) return false;
    var saw_block = false;
    var i: usize = 0;
    while (i < text.len) {
        if (text[i] == ' ') {
            i += 1;
        } else if (i + 3 <= text.len and text[i] == 0xe2 and text[i + 1] == 0x96 and text[i + 2] == 0x88) {
            saw_block = true;
            i += 3;
        } else {
            return false;
        }
    }
    return saw_block;
}

fn logoBlockPx(canvas: *const Canvas) i32 {
    const b = @divTrunc(canvas.cell_w * 3 + 1, 2);
    return if (b < 2) 2 else b;
}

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
    frame: i32,
    pad_x: i32,
    pad_y: i32,
    field_pad_y: i32,
    logo_block: i32,
};

fn rowHeight(canvas: *Canvas, row: ui.Row, logo_block: i32) i32 {
    return switch (row.kind) {
        .spacer => @max(1, @divTrunc(canvas.line_h, 2)),
        .clock => canvas.big_line_h,
        .field => canvas.line_h + 2 * (@max(2 * canvas.scale, @divTrunc(canvas.line_h, 4))),
        .logo => if (isBlockLogoRow(row.text)) logo_block else canvas.line_h,
        else => canvas.line_h,
    };
}

fn fieldPadY(canvas: *Canvas) i32 {
    return @max(2 * canvas.scale, @divTrunc(canvas.line_h, 4));
}

fn fieldMetrics(canvas: *Canvas, state: *const ui.UiState) struct { prefix: Extents, bullet_w: i32, cursor_w: i32, bullets: usize } {
    const prefix = canvas.measure(.base, "Password: ");
    var bullet_w = canvas.measure(.base, "•").width;
    if (bullet_w <= 0) bullet_w = canvas.cell_w;
    var cursor_w = canvas.measure(.base, "█").width;
    if (cursor_w <= 0) cursor_w = canvas.cell_w;
    return .{ .prefix = prefix, .bullet_w = bullet_w, .cursor_w = cursor_w, .bullets = state.bulletCount() };
}

fn measureRow(canvas: *Canvas, row: ui.Row, state: *const ui.UiState, logo_block: i32) RowMetric {
    const h = rowHeight(canvas, row, logo_block);
    switch (row.kind) {
        .spacer => return .{ .width = 0, .height = h },
        .logo => {
            if (isBlockLogoRow(row.text)) {
                return .{ .width = cellCount(row.text) * logo_block, .height = h };
            }
            return .{ .width = canvas.measure(.base, row.text).width, .height = h };
        },
        .field => {
            const m = fieldMetrics(canvas, state);
            const w = m.prefix.width + @as(i32, @intCast(m.bullets)) * m.bullet_w + m.cursor_w + 2 * canvas.cell_w;
            return .{ .width = w, .height = h };
        },
        .clock => return .{ .width = canvas.measure(.big, row.text).width, .height = h },
        .footer => {
            const left = canvas.measure(.base, row.text).width;
            const right = canvas.measure(.base, row.right_text).width;
            const gap = if (left > 0 and right > 0) 2 * canvas.cell_w else 0;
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
    const frame = 3 * canvas.scale;
    const pad_x = cfg.ui.padding_x * canvas.cell_w;
    const pad_y = cfg.ui.padding_y * canvas.line_h;

    var max_logo_cols: i32 = 0;
    for (rows) |row| {
        if (row.kind == .logo and isBlockLogoRow(row.text)) {
            const cols = cellCount(row.text);
            if (cols > max_logo_cols) max_logo_cols = cols;
        }
    }
    var logo_block = logoBlockPx(canvas);
    if (max_logo_cols > 0) {
        const avail = canvas.width - 2 * (frame + pad_x) - 16 * canvas.scale;
        if (avail > 0) {
            const max_block = @divTrunc(avail, max_logo_cols);
            if (max_block >= 2 and max_block < logo_block) logo_block = max_block;
        }
    }

    var content_w: i32 = 0;
    var content_h: i32 = 0;
    for (rows) |row| {
        const m = measureRow(canvas, row, state, logo_block);
        if (m.width > content_w) content_w = m.width;
        content_h += m.height;
    }
    const min_content = 20 * canvas.cell_w;
    if (content_w < min_content) content_w = min_content;
    if (cfg.ui.panel_width > 0) {
        const target = cfg.ui.panel_width * canvas.cell_w;
        const current = content_w + 2 * pad_x + 2 * frame;
        if (target > current) content_w += target - current;
    }

    const panel_w = content_w + 2 * pad_x + 2 * frame;
    const panel_h = content_h + 2 * pad_y + 2 * frame;
    const panel_x = centeredOffset(canvas.width, panel_w);
    const panel_y = centeredOffset(canvas.height, panel_h);
    return .{
        .panel_x = panel_x,
        .panel_y = panel_y,
        .panel_w = panel_w,
        .panel_h = panel_h,
        .content_x = panel_x + frame + pad_x,
        .content_y = panel_y + frame + pad_y,
        .content_w = content_w,
        .content_h = content_h,
        .frame = frame,
        .pad_x = pad_x,
        .pad_y = pad_y,
        .field_pad_y = fieldPadY(canvas),
        .logo_block = logo_block,
    };
}

fn drawFrame(canvas: *Canvas, l: Layout, color: Rgb) void {
    const s = canvas.scale;
    // Outer line.
    canvas.fillRect(l.panel_x, l.panel_y, l.panel_w, s, color);
    canvas.fillRect(l.panel_x, l.panel_y + l.panel_h - s, l.panel_w, s, color);
    canvas.fillRect(l.panel_x, l.panel_y, s, l.panel_h, color);
    canvas.fillRect(l.panel_x + l.panel_w - s, l.panel_y, s, l.panel_h, color);
    // Inner line, with a one-cell(scale) gap.
    const inset = 2 * s;
    canvas.fillRect(l.panel_x + inset, l.panel_y + inset, l.panel_w - 2 * inset, s, color);
    canvas.fillRect(l.panel_x + inset, l.panel_y + l.panel_h - inset - s, l.panel_w - 2 * inset, s, color);
    canvas.fillRect(l.panel_x + inset, l.panel_y + inset, s, l.panel_h - 2 * inset, color);
    canvas.fillRect(l.panel_x + l.panel_w - inset - s, l.panel_y + inset, s, l.panel_h - 2 * inset, color);
}

fn drawPasswordField(canvas: *Canvas, l: Layout, y: i32, state: *const ui.UiState, palette: Palette) void {
    const pad_y = l.field_pad_y;
    canvas.fillRect(l.content_x, y, l.content_w, canvas.line_h + 2 * pad_y, palette.field);
    const m = fieldMetrics(canvas, state);
    const text_x = l.content_x + canvas.cell_w;
    const text_y = y + pad_y;
    var x = text_x;
    canvas.drawText(.base, @floatFromInt(x), @floatFromInt(text_y), "Password: ", palette.muted);
    x += m.prefix.width;

    var bullet_buf: [ui.max_password_bytes * 3 + 1]u8 = undefined;
    var len: usize = 0;
    var i: usize = 0;
    while (i < m.bullets) : (i += 1) {
        bullet_buf[len] = 0xe2;
        bullet_buf[len + 1] = 0x80;
        bullet_buf[len + 2] = 0xa2;
        len += 3;
    }
    if (len > 0) {
        canvas.drawText(.base, @floatFromInt(x), @floatFromInt(text_y), bullet_buf[0..len], palette.text);
        x += @as(i32, @intCast(m.bullets)) * m.bullet_w;
    }
    if (!state.input_disabled) {
        canvas.drawText(.base, @floatFromInt(x), @floatFromInt(text_y), "█", palette.accent);
    }
}

/// Render the complete lock screen (background + panel) into the canvas.
pub fn render(canvas: *Canvas, cfg: *const config.Config, state: *const ui.UiState, texts: ui.RowTexts) void {
    const palette = Palette.fromConfig(&cfg.theme);
    canvas.fill(palette.base);
    _ = canvas.drawBackgroundImage(cfg);

    var scratch: [192]u8 = undefined;
    const rows_struct = ui.buildRows(cfg, state, texts, &scratch);
    const rows = rows_struct.slice();
    const l = computeLayout(canvas, cfg, state, rows);

    // Panel background and double frame.
    canvas.fillRect(l.panel_x, l.panel_y, l.panel_w, l.panel_h, palette.panel);
    drawFrame(canvas, l, palette.border);

    var y = l.content_y;
    for (rows) |row| {
        const row_h = rowHeight(canvas, row, l.logo_block);
        const m = measureRow(canvas, row, state, l.logo_block);
        switch (row.kind) {
            .spacer => {},
            .logo => {
                if (isBlockLogoRow(row.text)) {
                    const block = l.logo_block;
                    const cols = cellCount(row.text);
                    const x = l.content_x + centeredOffset(l.content_w, cols * block);
                    var col: i32 = 0;
                    var i: usize = 0;
                    while (i < row.text.len) {
                        if (row.text[i] == ' ') {
                            i += 1;
                            col += 1;
                        } else if (i + 3 <= row.text.len and row.text[i] == 0xe2 and row.text[i + 1] == 0x96 and row.text[i + 2] == 0x88) {
                            canvas.fillRect(x + col * block, y, block, block, palette.logo);
                            i += 3;
                            col += 1;
                        } else {
                            i += 1;
                            col += 1;
                        }
                    }
                } else {
                    const x = l.content_x + centeredOffset(l.content_w, m.width);
                    const ty = y + @divFloor(canvas.line_h - m.height, 2);
                    canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, palette.logo);
                }
            },
            .clock => {
                const x = l.content_x + centeredOffset(l.content_w, m.width);
                const ty = y + @divFloor(canvas.big_line_h - m.height, 2);
                canvas.drawText(.big, @floatFromInt(x), @floatFromInt(ty), row.text, palette.accent);
            },
            .date => {
                const x = l.content_x + centeredOffset(l.content_w, m.width);
                const ty = y + @divFloor(canvas.line_h - m.height, 2);
                canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, palette.muted);
            },
            .user_host => {
                const x = l.content_x + centeredOffset(l.content_w, m.width);
                const ty = y + @divFloor(canvas.line_h - m.height, 2);
                canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, palette.text);
            },
            .field => drawPasswordField(canvas, l, y, state, palette),
            .status => {
                const x = l.content_x + canvas.cell_w;
                const ty = y + @divFloor(canvas.line_h - m.height, 2);
                const color = if (state.auth_state == .failed) palette.err else palette.muted;
                canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, color);
            },
            .caps => {
                const x = l.content_x + canvas.cell_w;
                const ty = y + @divFloor(canvas.line_h - m.height, 2);
                canvas.drawText(.base, @floatFromInt(x), @floatFromInt(ty), row.text, palette.warning);
            },
            .footer => {
                const left_w = canvas.measure(.base, row.text).width;
                const right_w = canvas.measure(.base, row.right_text).width;
                const ty = y + @divFloor(canvas.line_h - m.height, 2);
                if (left_w > 0) {
                    canvas.drawText(.base, @floatFromInt(l.content_x + canvas.cell_w), @floatFromInt(ty), row.text, palette.muted);
                }
                if (right_w > 0) {
                    const rx = l.content_x + l.content_w - canvas.cell_w - right_w;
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
    var canvas = try Canvas.init(allocator, pixels, width, height, scale, cfg.font);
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
    cfg.font = "monospace 12";
    var state: ui.UiState = .{};
    const palette = Palette.fromConfig(&cfg.theme);
    const texts: ui.RowTexts = .{ .clock = "14:32", .date = "Tue 23/12", .user_host = "acrae@nixos", .layout = "English (US)" };

    var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font);
    render(&canvas, &cfg, &state, texts);
    canvas.deinit();

    // Corner equals solid theme background.
    try std.testing.expect(colorClose(pixelAt(pixels, w, 0, 0), palette.base, 1));

    // Find bounding box of pixels differing from the background: that is the panel.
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
    // Centered within 2 px.
    try std.testing.expect(@abs(min_x - @divTrunc(w - pw, 2)) <= 2);
    try std.testing.expect(@abs(min_y - @divTrunc(h - ph, 2)) <= 2);
    // Center pixel is inside the panel (not background).
    try std.testing.expect(!colorClose(pixelAt(pixels, w, @divTrunc(w, 2), @divTrunc(h, 2)), palette.base, 1));

    // Text-dependent color assertions run only when fonts are available (skipped in
    // a font-less Nix sandbox; the local visual_check.sh matrix covers those).
    if (canvas.fonts_ok) {
        var seen_logo = false;
        var seen_border = false;
        yy = min_y;
        while (yy <= max_y) : (yy += 1) {
            var xx = min_x;
            while (xx <= max_x) : (xx += 1) {
                const p = pixelAt(pixels, w, xx, yy);
                if (colorClose(p, palette.logo, 60)) seen_logo = true;
                if (colorClose(p, palette.border, 20)) seen_border = true;
            }
        }
        try std.testing.expect(seen_logo);
        try std.testing.expect(seen_border);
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
    cfg.font = "monospace 12";
    const texts: ui.RowTexts = .{ .clock = "14:32", .date = "Tue 23/12", .user_host = "acrae@nixos", .layout = "English (US)" };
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
        var state: ui.UiState = .{ .auth_state = .failed, .attempts = 2, .error_message = "Authentication failed" };
        var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font);
        render(&canvas, &cfg, &state, texts);
        const fonts_ok = canvas.fonts_ok;
        canvas.deinit();
        if (fonts_ok) {
            try std.testing.expect(check.hasColor(pixels, w, h, palette.err, 70));
            try std.testing.expect(!check.hasColor(pixels, w, h, palette.warning, 30));
        }
    }
    {
        var state: ui.UiState = .{ .caps_lock = true };
        var canvas = try Canvas.init(alloc, pixels.ptr, w, h, 1, cfg.font);
        render(&canvas, &cfg, &state, texts);
        const fonts_ok = canvas.fonts_ok;
        canvas.deinit();
        if (fonts_ok) {
            try std.testing.expect(check.hasColor(pixels, w, h, palette.warning, 70));
            try std.testing.expect(!check.hasColor(pixels, w, h, palette.err, 30));
        }
    }
}
