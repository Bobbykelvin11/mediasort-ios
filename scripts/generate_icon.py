#!/usr/bin/env python3
"""Draws the MediaSort app icon (1024x1024, no alpha): stacked colored album cards with a tag."""
import os
from PIL import Image, ImageDraw

S = 1024
out = os.path.join(os.path.dirname(__file__), "..", "MediaSort", "Assets.xcassets", "AppIcon.appiconset", "icon-1024.png")
img = Image.new("RGB", (S, S))
px = img.load()
top, bottom = (98, 87, 246), (255, 64, 129)
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] * (1 - t) + bottom[i] * t) for i in range(3))
    for x in range(S):
        px[x, y] = c
d = ImageDraw.Draw(img)
cards = [((37, 211, 102), 250, 230), ((255, 252, 0), 310, 330), ((17, 17, 17), 370, 430)]
for color, x0, y0 in cards:
    d.rounded_rectangle([x0 - 90, y0, x0 + 430, y0 + 360], radius=60, fill=color, outline=(255, 255, 255), width=14)
# tag
d.rounded_rectangle([560, 640, 860, 780], radius=70, fill=(255, 255, 255))
d.ellipse([590, 685, 640, 735], fill=(98, 87, 246))
d.rectangle([665, 695, 820, 725], fill=(98, 87, 246))
img.save(out, "PNG")
print("wrote", os.path.abspath(out))
