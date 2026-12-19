#!/usr/bin/env python3
"""Draw "Side A, 1987" in the three label fonts as small pictures for the page.

Usage: make_font_samples.py FONT_DIR   (the BoomBox repo's art/fonts; needs pillow)
"""
import pathlib
import sys

from PIL import Image, ImageDraw, ImageFont

OUT = pathlib.Path(__file__).resolve().parent.parent / "Cassette/HTML/EN/plugins/Cassette/html"
FONTS = {"marker": ("PermanentMarker-Regular.ttf", 50), "kalam": ("Kalam-Regular.ttf", 56),
         "caveat": ("Caveat-Variable.ttf", 66)}
for name, (file, size) in FONTS.items():
    font = ImageFont.truetype(str(pathlib.Path(sys.argv[1]) / file), size)
    img = Image.new("RGBA", (400, 96), (7, 70, 95, 0))
    ImageDraw.Draw(img).text((200, 62), "Side A, 1987", font=font, fill=(7, 70, 95, 255), anchor="ms")
    img.save(OUT / f"font-{name}.png", optimize=True)
