#!/usr/bin/env bash
# Render the zwaylocky preview matrix (states x sizes x scales x configs) and
# run automated pixel/layout checks with ImageMagick.
#
# Always open the generated PNGs in zig-out/preview/ and inspect them: the
# checks below catch gross regressions, not typography/alignment taste.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

zig build
bin=zig-out/bin/zwaylocky
out=zig-out/preview
rm -rf "$out"
mkdir -p "$out"

render() {
    local name=$1 state=$2 size=$3 scale=$4
    shift 4
    "$bin" --preview "$out/$name.png" --preview-state "$state" --preview-size "$size" --preview-scale "$scale" "$@" >/dev/null
}

# Core state matrix at 1920x1080@1x.
render idle idle 1920x1080 1
render typing typing 1920x1080 1
render checking checking 1920x1080 1
render failed failed 1920x1080 1
render caps caps 1920x1080 1
render minimal minimal 1920x1080 1
# Other sizes/scales: small screen and 2x HiDPI.
render small idle 800x600 1
render scale2 typing 1280x720 2

# Alternate theme/config: no logo/clock, wider padding, panel_width override.
cat > "$out/alt.zon" <<'ZON'
.{
    .font = "DejaVu Sans Mono 15",
    .theme = .{
        .background = "#000000",
        .panel = "#101010",
        .border = "#a6e3a1",
        .logo = "#a6e3a1",
        .text = "#f2f2f2",
        .muted = "#8a8a8a",
        .field = "#222222",
        .error_color = "#ff5555",
        .warning = "#ffcc66",
        .accent = "#a6e3a1",
    },
    .ui = .{ .show_logo = false, .show_clock = false, .show_date = false, .padding_x = 3, .panel_width = 44 },
    .time_format = "%H:%M:%S",
}
ZON
render alt-theme failed 1920x1080 1 -C "$out/alt.zon"

# Custom non-block text logo + toggles off.
cat > "$out/textlogo.zon" <<'ZON'
.{
    .logo = .{ "/\\", "\\/" },
    .ui = .{ .show_clock = false, .show_date = false, .show_hints = false },
}
ZON
render text-logo idle 1280x720 1 -C "$out/textlogo.zon"

if command -v magick >/dev/null 2>&1; then
    # Wallpaper cases: fill (cover), fit (contain, letterboxed on base color), dim overlay.
    # 4:3 source so `fill` crops and `fit` letterboxes visibly.
    magick -size 1600x1200 gradient:'#89b4fa'-'#cba6f7' "$out/wallpaper-src.png"
    render image-fill idle 1920x1080 1 -i "$out/wallpaper-src.png" -s fill
    render image-fit idle 1920x1080 1 -i "$out/wallpaper-src.png" -s fit
    render image-center idle 1920x1080 1 -i "$out/wallpaper-src.png" -s center
    cat > "$out/dim.zon" <<'ZON'
.{
    .background = .{ .dim = 0.55 },
}
ZON
    render image-dim idle 1920x1080 1 -i "$out/wallpaper-src.png" -s fill -C "$out/dim.zon"

    fail=0
    check_dim() {
        local name=$1 want=$2
        local got
        got=$(magick identify -format '%wx%h' "$out/$name.png")
        if [ "$got" != "$want" ]; then echo "FAIL $name dimensions: got $got want $want"; fail=1; fi
    }
    check_pixel() {
        local name=$1 x=$2 y=$3 want=$4
        local got
        got=$(magick "$out/$name.png" -format "%[pixel:p{$x,$y}]" info:)
        if [ "$got" != "$want" ]; then echo "FAIL $name pixel($x,$y): got $got want $want"; fail=1; fi
    }
    check_color_present() {
        local name=$1 hex=$2
        if ! magick "$out/$name.png" -format %c histogram:info:- | grep -i "$hex" >/dev/null; then
            echo "FAIL $name: expected color #$hex not found"; fail=1
        fi
    }
    check_color_absent() {
        local name=$1 hex=$2
        if magick "$out/$name.png" -format %c histogram:info:- | grep -i "$hex" >/dev/null; then
            echo "FAIL $name: unexpected color #$hex found"; fail=1
        fi
    }
    check_centered() {
        local name=$1
        local trim geom
        trim=$(magick "$out/$name.png" -trim -format '%wx%h%O' info:)
        geom=$(magick identify -format '%wx%h' "$out/$name.png")
        local w=${geom%x*} h=${geom#*x}
        local tw=${trim%%x*} rest=${trim#*x}
        local th=${rest%%+*} off=${rest#*+}
        local ox=${off%%+*} oy=${off#*+}
        local ex=$(( (w - tw) / 2 )) ey=$(( (h - th) / 2 ))
        if [ "${ox#+}" -lt $((ex - 2)) ] || [ "${ox#+}" -gt $((ex + 2)) ] || [ "${oy#+}" -lt $((ey - 2)) ] || [ "${oy#+}" -gt $((ey + 2)) ]; then
            echo "FAIL $name not centered: panel $trim in ${w}x${h} (expected offset $ex,$ey)"; fail=1
        fi
    }

    check_dim idle 1920x1080
    check_dim small 800x600
    check_dim scale2 2560x1440
    check_dim image-fill 1920x1080

    # Solid background, panel center, and centered panel bounding box.
    for name in idle typing checking failed caps minimal; do
        check_pixel "$name" 0 0 'srgb(30,30,46)'
        check_centered "$name"
    done
    if [ "$(magick "$out/idle.png" -format '%[pixel:p{960,540}]' info:)" = 'srgb(30,30,46)' ]; then
        echo "FAIL idle: center pixel is background (panel missing)"; fail=1
    fi

    # State/color assertions.
    check_color_present failed F38BA8
    check_color_absent idle F38BA8
    check_color_present caps F9E2AF
    check_color_absent idle F9E2AF
    check_color_present idle CBA6F7
    check_color_present idle 89B4FA
    check_color_present idle 313244

    # Minimal has no logo/clock/footer.
    check_color_absent minimal CBA6F7
    check_color_present minimal 313244

    # Custom config: black background and green border from alt.zon.
    check_pixel alt-theme 0 0 'srgb(0,0,0)'
    check_color_present alt-theme A6E3A1
    check_color_present alt-theme FF5555

    # Wallpaper: corner is gradient/imagery, not the solid base color.
    if [ "$(magick "$out/image-fill.png" -format '%[pixel:p{0,0}]' info:)" = 'srgb(30,30,46)' ]; then
        echo "FAIL image-fill: corner still solid background"; fail=1
    fi
    check_pixel image-fit 0 0 'srgb(30,30,46)'

    # Scale-2 preview: corner background and centered panel; crisp dimensions.
    check_pixel scale2 0 0 'srgb(30,30,46)'
    check_centered scale2

    if [ "$fail" -ne 0 ]; then
        echo "visual_check: FAILED"
        exit 1
    fi
    echo "visual_check: all pixel/layout checks passed"
else
    echo "visual_check: magick not found; rendered previews only (inspect $out/*.png)"
fi

echo "visual_check: rendered $(find "$out" -maxdepth 1 -name '*.png' | wc -l) PNGs in $out"
echo "visual_check: now open/inspect the PNGs (fonts, logo alignment, frame, spacing, colors, clipping)"
