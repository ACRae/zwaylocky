//! Pure background scaling math (fill/fit/stretch/center) and dim overlay alpha.

const std = @import("std");
const config = @import("config.zig");

pub const RectF = struct {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
};

/// Destination rectangle for drawing an image of `img_w`×`img_h` into a
/// `dest_w`×`dest_h` surface. Coordinates are in device pixels.
pub fn scaledRect(dest_w: f64, dest_h: f64, img_w: f64, img_h: f64, mode: config.Scaling) RectF {
    if (dest_w <= 0 or dest_h <= 0 or img_w <= 0 or img_h <= 0) {
        return .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    }
    switch (mode) {
        .stretch => return .{ .x = 0, .y = 0, .w = dest_w, .h = dest_h },
        .center => return .{
            .x = (dest_w - img_w) / 2.0,
            .y = (dest_h - img_h) / 2.0,
            .w = img_w,
            .h = img_h,
        },
        .fill => {
            const s = @max(dest_w / img_w, dest_h / img_h);
            const w = img_w * s;
            const h = img_h * s;
            return .{ .x = (dest_w - w) / 2.0, .y = (dest_h - h) / 2.0, .w = w, .h = h };
        },
        .fit => {
            const s = @min(dest_w / img_w, dest_h / img_h);
            const w = img_w * s;
            const h = img_h * s;
            return .{ .x = (dest_w - w) / 2.0, .y = (dest_h - h) / 2.0, .w = w, .h = h };
        },
    }
}

pub fn dimAlpha(dim: f64) u8 {
    const clamped = @max(0.0, @min(1.0, dim));
    const v: i32 = @intFromFloat(@round(clamped * 255.0));
    return @intCast(@min(255, @max(0, v)));
}

test "scaledRect fill covers and centers" {
    const r = scaledRect(1920, 1080, 1000, 1000, .fill);
    try std.testing.expectApproxEqAbs(@as(f64, 1920), r.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 1920), r.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 0), r.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, -420), r.y, 0.01);
}

test "scaledRect fit contains and centers" {
    const r = scaledRect(1920, 1080, 1000, 2000, .fit);
    try std.testing.expectApproxEqAbs(@as(f64, 1080), r.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 540), r.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 690), r.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 0), r.y, 0.01);

    const r2 = scaledRect(1000, 1000, 2000, 500, .fit);
    try std.testing.expectApproxEqAbs(@as(f64, 1000), r2.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 250), r2.h, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 0), r2.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 375), r2.y, 0.01);
}

test "scaledRect stretch and center" {
    const st = scaledRect(1920, 1080, 800, 600, .stretch);
    try std.testing.expectApproxEqAbs(@as(f64, 1920), st.w, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 1080), st.h, 0.01);

    const c = scaledRect(1920, 1080, 800, 600, .center);
    try std.testing.expectApproxEqAbs(@as(f64, 560), c.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 240), c.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f64, 800), c.w, 0.01);
}

test "dimAlpha clamps and rounds" {
    try std.testing.expectEqual(@as(u8, 0), dimAlpha(0));
    try std.testing.expectEqual(@as(u8, 255), dimAlpha(1));
    try std.testing.expectEqual(@as(u8, 102), dimAlpha(0.4));
    try std.testing.expectEqual(@as(u8, 0), dimAlpha(-2));
    try std.testing.expectEqual(@as(u8, 255), dimAlpha(2));
}
