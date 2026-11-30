#!/usr/bin/env python3
"""AirBridge mark: one drawing, every icon file generated from it.

The mark is a rounded-stroke "A" in near-black ink on a white tile. The top of
the letter is sharp; from about a third of the way down, the strokes dissolve
into a progressive blur towards the feet, as if the letter fades into the air.

Geometry before placement (108-unit adaptive-icon grid, y grows downwards; the 72-unit visible
area is 18..90):

  Legs     apex (54, 34.3), feet (37.1, 74.25) and (70.9, 74.25), stroke 7.6.
  Crossbar a quadratic arc from (43.9, 59.6) through control (54, 64.7) to
           (64.1, 59.6), stroke 5.9, sagging like a bridge deck.
  Blur     the sharp drawing is faded out by a vertical mask from y 44 to
           y 77; under it two blurred copies (deviation 1 and 2.5 units)
           fade in by the inverse mask, the stronger one at half opacity.

Android vector drawables cannot blur, so the launcher foreground and the
in-app logo are PNGs rendered per density; the monochrome layer (themed
icons, tinted by the system) stays a sharp vector.

Run from the repo root: python3 scripts/generate-logo.py [--preview DIR]
Needs rsvg-convert (librsvg) and, for macOS, iconutil.
"""
import os
import subprocess
import sys
import tempfile

INK = "#151517"
APEX, FOOT_L, FOOT_R = (54.0, 34.3), (37.1, 74.25), (70.9, 74.25)
BAR = ((43.9, 59.6), (54.0, 64.7), (64.1, 59.6))
LEG_W, BAR_W = 7.6, 5.9
FADE = (44.0, 77.0)
BLUR = ((1.0, 0.9), (2.5, 0.5))  # (deviation, opacity) of the blurred copies
# Optical placement: the drawing above is scaled about the grid centre (at full
# size its apex crowded the top of a round launcher mask) and lifted. An A is a
# triangle with its weight at the bottom, so it reads centred only with its ink
# a little above the axis: visible ink 32.2..73.5 on the 108 grid (mid 52.9),
# its mass centre at 55.1.
MARK_SCALE, MARK_DY = 0.86, -1.4
PLACE = f"translate(54 {54 + MARK_DY:g}) scale({MARK_SCALE:g}) translate(-54 -54)"


def f(v):
    s = f"{v:.2f}".rstrip("0").rstrip(".")
    return "0" if s == "-0" else s


def pt(p):
    return f"{f(p[0])},{f(p[1])}"


LEGS = f"M{pt(FOOT_L)} L{pt(APEX)} L{pt(FOOT_R)}"
CROSSBAR = f"M{pt(BAR[0])} Q{pt(BAR[1])} {pt(BAR[2])}"


def strokes(color):
    return (f'<path d="{LEGS}" stroke="{color}" stroke-width="{f(LEG_W)}"/>'
            f'<path d="{CROSSBAR}" stroke="{color}" stroke-width="{f(BAR_W)}"/>')


def svg_mark(p="m"):
    """The blurred mark on the 108 grid, as SVG defs + body (ids prefixed with p)."""
    y0, y1 = FADE
    grad = lambda gid, a, b: (
        f'<linearGradient id="{gid}" gradientUnits="userSpaceOnUse" x1="0" y1="{f(y0)}" x2="0" y2="{f(y1)}">'
        f'<stop offset="0" stop-color="{a}"/><stop offset="1" stop-color="{b}"/></linearGradient>')
    mask = lambda mid, gid: (
        f'<mask id="{mid}" maskUnits="userSpaceOnUse" x="0" y="0" width="108" height="108">'
        f'<rect width="108" height="108" fill="url(#{gid})"/></mask>')
    defs = (grad(p + "gs", "#fff", "#000") + grad(p + "gb", "#000", "#fff")
            + mask(p + "ms", p + "gs") + mask(p + "mb", p + "gb"))
    body = f'<g transform="{PLACE}" fill="none" stroke-linecap="round" stroke-linejoin="round">'
    body += f'<g mask="url(#{p}ms)">{strokes(INK)}</g>'
    for i, (dev, op) in enumerate(BLUR):
        defs += (f'<filter id="{p}b{i}" filterUnits="userSpaceOnUse" x="0" y="0" width="108" height="108">'
                 f'<feGaussianBlur stdDeviation="{f(dev)}"/></filter>')
        body += (f'<g mask="url(#{p}mb)"><g filter="url(#{p}b{i})" opacity="{f(op)}">'
                 f'{strokes(INK)}</g></g>')
    body += "</g>"
    return defs, body


def svg_doc(view, defs, body):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{view}">'
            f"<defs>{defs}</defs>{body}</svg>\n")


def svg_foreground():
    """Adaptive-icon foreground: the mark alone on the full 108 grid."""
    return svg_doc("0 0 108 108", *svg_mark())


def svg_tile():
    """In-app logo: the visible 72-unit area as a white rounded tile with the mark."""
    defs, body = svg_mark()
    return svg_doc("18 18 72 72", defs,
                   '<rect x="18" y="18" width="72" height="72" rx="16" fill="#FFFFFF"/>' + body)


# macOS: Apple icon grid, 1024 canvas, 824 body.
MAC_BODY, MAC_RX = 824.0, 185.4
MAC_SCALE = MAC_BODY / 72.0  # the 72-unit visible area maps onto the body


def svg_mac():
    o = (1024 - MAC_BODY) / 2
    defs, body = svg_mark("mac")
    defs += ('<filter id="sh" x="-20%" y="-20%" width="140%" height="140%">'
             '<feDropShadow dx="0" dy="10" stdDeviation="10" flood-color="#000" flood-opacity="0.22"/></filter>')
    return svg_doc("0 0 1024 1024", defs,
                   f'<rect x="{f(o)}" y="{f(o)}" width="{f(MAC_BODY)}" height="{f(MAC_BODY)}" rx="{f(MAC_RX)}" fill="#FFFFFF" filter="url(#sh)"/>'
                   f'<g transform="translate(512 512) scale({MAC_SCALE:.6f}) translate(-54 -54)">{body}</g>')


def vd_monochrome():
    """Themed-icon layer: the sharp mark; the system tints it."""
    return ("""<?xml version="1.0" encoding="utf-8"?>
<!-- Generated by scripts/generate-logo.py; edit the script, not this file.
     AirBridge mark for themed icons: the sharp "A" (the colour icon blurs
     its lower half, which a tinted icon cannot show). -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
"""
            f'    <group android:translateX="{f(54 * (1 - MARK_SCALE))}" android:translateY="{f(54 * (1 - MARK_SCALE) + MARK_DY)}"\n'
            f'        android:scaleX="{MARK_SCALE:g}" android:scaleY="{MARK_SCALE:g}">\n'
            f'    <path android:pathData="{LEGS}" android:strokeWidth="{f(LEG_W)}"\n'
            '        android:strokeLineCap="round" android:strokeLineJoin="round" android:strokeColor="#000000" />\n'
            f'    <path android:pathData="{CROSSBAR}" android:strokeWidth="{f(BAR_W)}"\n'
            '        android:strokeLineCap="round" android:strokeColor="#000000" />\n'
            "    </group>\n</vector>\n")


# ---- write ------------------------------------------------------------------
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android/Airbridge/app/src/main/res")
MAC = os.path.join(ROOT, "macos/Airbridge/Sources/AirbridgeApp")
DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as fh:
        fh.write(text)


def render(svg_path, png_path, size):
    os.makedirs(os.path.dirname(png_path), exist_ok=True)
    subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size), "-o", png_path, svg_path], check=True)


def main():
    if "--preview" in sys.argv:
        out = sys.argv[sys.argv.index("--preview") + 1]
        write(os.path.join(out, "foreground.svg"), svg_foreground())
        write(os.path.join(out, "tile.svg"), svg_tile())
        write(os.path.join(out, "mac.svg"), svg_mac())
        return
    tmp = tempfile.mkdtemp(prefix="airbridge-logo-")
    fg, tile = os.path.join(tmp, "foreground.svg"), os.path.join(tmp, "tile.svg")
    write(fg, svg_foreground())
    write(tile, svg_tile())
    for name, scale in DENSITIES.items():
        render(fg, os.path.join(RES, f"mipmap-{name}/ic_launcher_foreground.png"), round(108 * scale))
        render(tile, os.path.join(RES, f"drawable-{name}/ic_app_logo.png"), round(140 * scale))
    write(os.path.join(RES, "drawable/ic_launcher_monochrome.xml"), vd_monochrome())

    svg = os.path.join(MAC, "Resources/AppIcon.svg")
    write(svg, svg_mac())
    iconset = os.path.join(tmp, "AirBridge.iconset")
    for s in (16, 32, 128, 256, 512):
        render(svg, os.path.join(iconset, f"icon_{s}x{s}.png"), s)
        render(svg, os.path.join(iconset, f"icon_{s}x{s}@2x.png"), s * 2)
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", os.path.join(MAC, "Resources/AppIcon.icns")], check=True)
    for s in (128, 256, 512, 1024):
        render(svg, os.path.join(MAC, f"Assets.xcassets/AppIcon.appiconset/icon_{s}.png"), s)


if __name__ == "__main__":
    main()
