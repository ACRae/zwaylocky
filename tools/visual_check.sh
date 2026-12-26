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
# Render the built-in defaults, unaffected by the user's ~/.config/zwaylocky/config.zon.
export XDG_CONFIG_HOME="$out/xdg"
mkdir -p "$XDG_CONFIG_HOME"

render() {
    local name=$1 state=$2 size=$3 scale=$4
    shift 4
    "$bin" --preview "$out/$name.png" --preview-state "$state" --preview-size "$size" --preview-scale "$scale" "$@" >/dev/null
}

# Core state matrix at 1920x1080@1x: unlock (idle/typing/auth states), every
# action selection, and the minimal toggles-off view.
for state in unlock typing checking failed caps suspend shutdown logout reboot minimal; do
    render "$state" "$state" 1920x1080 1
done
# Other sizes/scales: small screen and 2x HiDPI.
render small unlock 800x600 1
render scale2 typing 1280x720 2

# Alternate theme/config: black/green palette, DejaVu font, wider panel,
# seconds in the clock, different date format.
cat > "$out/alt.zon" <<'ZON'
.{
    .font = "DejaVu Sans Mono",
    .font_size = 15.0,
    .theme = .{
        .background = "#000000",
        .panel = "#101010",
        .border = "#a6e3a1",
        .text = "#f2f2f2",
        .muted = "#8a8a8a",
        .error_color = "#ff5555",
        .warning = "#ffcc66",
        .accent = "#a6e3a1",
    },
    .ui = .{ .uppercase = false, .padding_x = 3, .panel_width = 60, .selector_width = 44 },
    .time_format = "%H:%M:%S",
    .date_format = "%Y/%m/%d",
}
ZON
render alt-theme failed 1920x1080 1 -C "$out/alt.zon"

if command -v magick >/dev/null 2>&1; then
    # Wallpaper cases: fill (cover), fit (contain, letterboxed on base color),
    # center (native size), and dim overlay.
    # 4:3 source so `fill` crops and `fit` letterboxes visibly.
    magick -size 1600x1200 gradient:'#89b4fa'-'#cba6f7' "$out/wallpaper-src.png"
    render image-fill unlock 1920x1080 1 -i "$out/wallpaper-src.png" -s fill
    render image-fit unlock 1920x1080 1 -i "$out/wallpaper-src.png" -s fit
    render image-center unlock 1920x1080 1 -i "$out/wallpaper-src.png" -s center
    cat > "$out/dim.zon" <<'ZON'
.{
    .background = .{ .dim = 0.55 },
}
ZON
    render image-dim unlock 1920x1080 1 -i "$out/wallpaper-src.png" -s fill -C "$out/dim.zon"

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
        local name=$1 want_w=${2:-} want_h=${3:-}
        local trim geom
        trim=$(magick "$out/$name.png" -trim -format '%wx%h%O' info:)
        geom=$(magick identify -format '%wx%h' "$out/$name.png")
        local w=${geom%x*} h=${geom#*x}
        local tw=${trim%%x*} rest=${trim#*x}
        local th=${rest%%+*} off=${rest#*+}
        local ox=${off%%+*} oy=${off#*+}
        if [ -n "$want_w" ] && { [ "$tw" != "$want_w" ] || [ "$th" != "$want_h" ]; }; then
            echo "FAIL $name panel size: got ${tw}x${th} want ${want_w}x${want_h}"; fail=1
        fi
        local ex=$(( (w - tw) / 2 )) ey=$(( (h - th) / 2 ))
        if [ "${ox#+}" -lt $((ex - 2)) ] || [ "${ox#+}" -gt $((ex + 2)) ] || [ "${oy#+}" -lt $((ey - 2)) ] || [ "${oy#+}" -gt $((ey + 2)) ]; then
            echo "FAIL $name not centered: panel $trim in ${w}x${h} (expected offset $ex,$ey)"; fail=1
        fi
    }

    check_dim unlock 1920x1080
    check_dim small 800x600
    check_dim scale2 2560x1440
    check_dim image-fill 1920x1080

    # Solid background, panel center and centered panel bbox. Action views have
    # the same panel size as unlock (password row is reserved but hidden).
    for name in unlock typing checking failed caps suspend shutdown logout reboot minimal; do
        check_pixel "$name" 0 0 'srgb(30,30,46)'
        check_centered "$name"
    done
    check_centered unlock 495 283
    check_centered suspend 495 283
    check_centered shutdown 495 283
    check_centered logout 495 283
    check_centered reboot 495 283
    if [ "$(magick "$out/unlock.png" -format '%[pixel:p{960,540}]' info:)" = 'srgb(30,30,46)' ]; then
        echo "FAIL unlock: center pixel is background (panel missing)"; fail=1
    fi

    # State/action color assertions.
    check_color_present unlock 89B4FA
    check_color_present unlock 181825
    check_color_present unlock CDD6F4
    check_color_present unlock 7F849C
    check_color_present failed F38BA8
    check_color_absent unlock F38BA8
    check_color_present caps F9E2AF
    check_color_absent unlock F9E2AF
    check_color_absent suspend F38BA8
    check_color_absent reboot F9E2AF
    check_color_present minimal 89B4FA
    check_color_absent minimal F38BA8
    check_color_absent minimal F9E2AF

    # Action selection changes the rendered action label (images differ).
    for action in suspend shutdown logout reboot; do
        if [ "$(magick compare -metric AE "$out/unlock.png" "$out/$action.png" null: 2>&1 || true)" = "0" ]; then
            echo "FAIL $action: image identical to unlock"; fail=1
        fi
    done
    # A typed password adds bullets (images differ).
    if [ "$(magick compare -metric AE "$out/unlock.png" "$out/typing.png" null: 2>&1 || true)" = "0" ]; then
        echo "FAIL typing: image identical to unlock"; fail=1
    fi

    # Alternate theme/config.
    check_pixel alt-theme 0 0 'srgb(0,0,0)'
    check_centered alt-theme
    check_color_present alt-theme A6E3A1
    check_color_present alt-theme FF5555

    # Wallpaper: corner is gradient/imagery, not the solid base color; fit
    # letterboxes on the solid base color.
    if [ "$(magick "$out/image-fill.png" -format '%[pixel:p{0,0}]' info:)" = 'srgb(30,30,46)' ]; then
        echo "FAIL image-fill: corner still solid background"; fail=1
    fi
    check_pixel image-fit 0 0 'srgb(30,30,46)'
    check_centered image-fill
    check_centered image-fit
    check_centered image-center
    check_centered image-dim

    # Scale-2 preview: corner background and centered panel.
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
echo "visual_check: now open/inspect the PNGs (clock/logotype, spacing, centering, actions, footer, colors)"
