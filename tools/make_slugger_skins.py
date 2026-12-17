"""Makes jersey colour variants of the batter sprites by shifting the blue jersey hues.
Run: python3 tools/make_slugger_skins.py"""
from PIL import Image
import colorsys, os
here = os.path.join(os.path.dirname(__file__), "..", "sprites")
targets = {"red": 0.0, "green": 0.33, "gold": 0.12, "purple": 0.78}
for frame in ["batter_stance", "batter_contact", "batter_follow"]:
    src = Image.open(os.path.join(here, frame + ".png")).convert("RGBA")
    for name, hue in targets.items():
        im = src.copy(); px = im.load()
        for y in range(im.height):
            for x in range(im.width):
                r, g, b, a = px[x, y]
                if a == 0:
                    continue
                h, s, v = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
                if 0.53 < h < 0.75 and s > 0.35:   # the blue jersey and helmet
                    nr, ng, nb = colorsys.hsv_to_rgb(hue, min(1.0, s * (1.1 if name == "gold" else 1.0)), min(1.0, v * (1.25 if name == "gold" else 1.0)))
                    px[x, y] = (int(nr * 255), int(ng * 255), int(nb * 255), a)
        im.save(os.path.join(here, f"{frame}_{name}.png"))
print("ok")
