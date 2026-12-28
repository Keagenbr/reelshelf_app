# Draws the pictures used by the Windows installer (installer/images/*.bmp).
# Run it again after changing the look:  python installer/make_images.py   (needs: pip install pillow)
# The colours are the app's: dark background, amber accent.
from PIL import Image, ImageDraw, ImageFont
import os

BG = (15, 17, 21)        # #0F1115
CARD = (24, 27, 34)      # #181B22
AMBER = (242, 169, 59)   # #F2A93B
TEXT = (242, 240, 234)   # #F2F0EA
MUTED = (163, 168, 179)  # #A3A8B3
HERE = os.path.dirname(os.path.abspath(__file__))

def font(size, bold=True):
    for p in ['/usr/share/fonts/opentype/inter/Inter-Bold.otf' if bold else '/usr/share/fonts/opentype/inter/Inter-Regular.otf',
              'C:/Windows/Fonts/segoeuib.ttf' if bold else 'C:/Windows/Fonts/segoeui.ttf']:
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()

def play_badge(d, cx, cy, r):
    # An amber rounded square with a dark play triangle.
    d.rounded_rectangle([cx - r, cy - r, cx + r, cy + r], radius=int(r * 0.32), fill=AMBER)
    t = r * 0.42
    d.polygon([(cx - t * 0.6, cy - t), (cx - t * 0.6, cy + t), (cx + t * 1.0, cy)], fill=BG)

def big(scale):
    # The tall picture on the welcome and finish pages. Base size 164 x 314.
    w, h = 164 * scale, 314 * scale
    im = Image.new('RGB', (w, h), BG)
    d = ImageDraw.Draw(im)
    # Poster-like cards stacked behind the badge.
    for i, (dx, dy, col) in enumerate([(-18, 34, (36, 40, 51)), (14, 20, (31, 35, 45)), (0, 0, CARD)]):
        x0, y0 = (22 + dx) * scale, (60 + dy) * scale
        d.rounded_rectangle([x0, y0, x0 + 120 * scale, y0 + 150 * scale], radius=10 * scale, fill=col)
    play_badge(d, w // 2, 135 * scale, 30 * scale)
    d.text((w // 2, 232 * scale), 'Reelshelf', font=font(24 * scale), fill=TEXT, anchor='mm')
    d.text((w // 2, 256 * scale), 'Your movies and series', font=font(10 * scale, False), fill=MUTED, anchor='mm')
    d.rectangle([0, h - 6 * scale, w, h], fill=AMBER)
    return im

def small(scale):
    # The little picture at the top right of the other pages. Base size 55 x 55.
    s = 55 * scale
    im = Image.new('RGB', (s, s), BG)
    play_badge(ImageDraw.Draw(im), s // 2, s // 2, 18 * scale)
    return im

os.makedirs(os.path.join(HERE, 'images'), exist_ok=True)
for pct in (100, 125, 150, 200):
    k = pct / 100
    # scale() needs integers, so draw at 4x and shrink for the in-between sizes
    b = big(4).resize((round(164 * k), round(314 * k)), Image.LANCZOS)
    b.save(os.path.join(HERE, 'images', f'wizard-{pct}.bmp'))
    s = small(4).resize((round(55 * k), round(55 * k)), Image.LANCZOS)
    s.save(os.path.join(HERE, 'images', f'small-{pct}.bmp'))
print('done')
