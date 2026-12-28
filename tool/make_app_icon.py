"""Draws the app icon (option P, "Elements": water, fire and leaf cards, chosen
2026-12-12 after "K card") and writes every size Android and the About dialog need.

    uvx --with cairosvg --with pillow python -I tool/make_app_icon.py

Writes android/app/src/main/res/mipmap-*/ (adaptive layers: background,
foreground, monochrome for Android 13+ themed icons; plus the legacy
ic_launcher.png) and assets/icon/app_icon.png. Layers use the adaptive-icon
canvas: 108x108 dp, everything that matters inside the centre 66 dp circle.
"""
import io
import pathlib

import cairosvg
from PIL import Image, ImageChops, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
RES = ROOT / 'android/app/src/main/res'
DENSITIES = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}

BG_TOP, BG_BOTTOM = '#FFE08A', '#F9B93E'
WATER, FIRE, LEAF = '#3F8CFF', '#F0524A', '#2FAE66'


def card(symbol, colour, mono):
    """One 22x32 card at the top of the hand. Mono: white ink, black holes."""
    outline = 'stroke="#000" stroke-width="1.6"' if mono else ''
    face = '' if mono else f'<rect x="44.8" y="34.8" width="18.4" height="28.4" rx="1.5" fill="{colour}"/>'
    return f'<rect x="43" y="33" width="22" height="32" rx="2.8" fill="#fff" {outline}/>{face}{symbol}'


def hand(mono=False):
    """Water and leaf fanned behind fire, turned about a point below the hand."""
    ink, vein = ('#000', '#fff') if mono else ('#fff', LEAF)
    drop = f'<path d="M54 40 Q61 49 61 53 A7 7 0 0 1 47 53 Q47 49 54 40 Z" fill="{ink}"/>'
    fire = ('<path d="M54 39 Q62 47 60 53 Q58.5 59 54 59 Q49 59 48 53.5 Q47.5 49.5 50.5 47 '
            f'Q51 50 52.8 50 Q51.5 44 54 39 Z" fill="{ink}"/>')
    leaf = (f'<path d="M47.5 57 Q45.5 43 61 41 Q62 57 49.5 56 Z" fill="{ink}"/>'
            f'<path d="M47 59 L56 47.5" stroke="{vein}" stroke-width="1.5"/>')
    return (f'<g transform="rotate(-24 54 84)">{card(drop, WATER, mono)}</g>'
            f'<g transform="rotate(24 54 84)">{card(leaf, LEAF, mono)}</g>'
            f'<g transform="translate(0 3)">{card(fire, FIRE, mono)}</g>')


def svg(body, defs=''):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108">'
            f'<defs>{defs}</defs>{body}</svg>')


def background():
    return svg('<rect width="108" height="108" fill="url(#bg)"/>',
               f'<linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" '
               f'stop-color="{BG_TOP}"/><stop offset="1" stop-color="{BG_BOTTOM}"/></linearGradient>')


def foreground():
    return svg(hand())


def monochrome():
    # White = ink, black = hole; render_mono turns that into alpha.
    return svg(hand(mono=True))


def render(s, px):
    data = cairosvg.svg2png(bytestring=s.encode(), output_width=px, output_height=px)
    return Image.open(io.BytesIO(data)).convert('RGBA')


def render_mono(s, px):
    """Android tints this layer by its alpha only, so black must become
    transparent. Done here because cairosvg's <mask> ignores luminance (it
    left a solid card with no K in 0.7.4)."""
    img = render(s, px)
    alpha = ImageChops.multiply(img.getchannel('A'), img.convert('L'))
    out = Image.new('RGBA', img.size, (255, 255, 255, 0))
    out.putalpha(alpha)
    return out


def composite(px, radius):
    """Full icon (background + foreground), cropped to the visible 72 dp and rounded."""
    big = round(px * 108 / 72)
    img = render(background(), big)
    img.alpha_composite(render(foreground(), big))
    off = (big - px) // 2
    img = img.crop((off, off, off + px, off + px))
    mask = Image.new('L', (px, px), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, px - 1, px - 1), radius=px * radius, fill=255)
    img.putalpha(mask)
    return img


def main():
    for name, scale in DENSITIES.items():
        out = RES / f'mipmap-{name}'
        out.mkdir(exist_ok=True)
        layer = round(108 * scale)
        render(background(), layer).convert('RGB').save(out / 'ic_launcher_background.png')
        render(foreground(), layer).save(out / 'ic_launcher_foreground.png')
        render_mono(monochrome(), layer).save(out / 'ic_launcher_monochrome.png')
        composite(round(48 * scale), 0.22).save(out / 'ic_launcher.png')  # before Android 8
    assets = ROOT / 'assets/icon'
    assets.mkdir(parents=True, exist_ok=True)
    composite(288, 0.22).save(assets / 'app_icon.png')


if __name__ == '__main__':
    main()
