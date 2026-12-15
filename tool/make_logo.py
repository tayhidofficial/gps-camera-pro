# Generates app logo/icon assets (needs Pillow): python3 tool/make_logo.py
from PIL import Image, ImageDraw, ImageFilter
import math

S = 2048

def art(d, k, brackets=True):
    def P(x, y): return (S/2 + (x-0.5)*S*k, S/2 + (y-0.5)*S*k)
    def L(v): return v*S*k
    cx, cy, R = 0.5, 0.40, 0.19
    tipy = cy + 2.1*R
    phi = math.acos(1/2.1)
    lx, ly = cx - R*math.sin(phi), cy + R*math.cos(phi)
    rx = cx + R*math.sin(phi)
    # pin body
    d.polygon([P(lx, ly), P(rx, ly), P(cx, tipy)], fill=(255, 255, 255, 255))
    a, b = P(cx-R, cy-R), P(cx+R, cy+R)
    d.ellipse([a, b], fill=(255, 255, 255, 255))
    # lens
    for r, col in [(0.135, (11, 79, 108, 255)), (0.105, (127, 227, 227, 255)),
                   (0.088, (6, 44, 58, 255)), (0.045, (20, 120, 150, 255))]:
        d.ellipse([P(cx-r, cy-r), P(cx+r, cy+r)], fill=col)
    h = 0.03
    d.ellipse([P(cx-0.045, cy-0.055), P(cx-0.045+2*h*0.7, cy-0.055+2*h*0.7)], fill=(255, 255, 255, 235))
    if brackets:
        c, n, w = (255, 255, 255, 215), 0.11, int(L(0.028))
        x0, y0, x1, y1 = 0.15, 0.13, 0.85, 0.87
        for (x, y, sx, sy) in [(x0, y0, 1, 1), (x1, y0, -1, 1), (x0, y1, 1, -1), (x1, y1, -1, -1)]:
            d.line([P(x, y+sy*n), P(x, y), P(x+sx*n, y)], fill=c, width=w, joint='curve')

def finish(im, size): return im.resize((size, size), Image.LANCZOS)

# full icon: gradient rounded square
g = Image.linear_gradient('L').resize((S, S))
bg = Image.composite(Image.new('RGBA', (S, S), (11, 79, 108, 255)),
                     Image.new('RGBA', (S, S), (15, 163, 163, 255)), g)
mask = Image.new('L', (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([0, 0, S-1, S-1], radius=int(S*0.22), fill=255)
icon = Image.new('RGBA', (S, S), (0, 0, 0, 0)); icon.paste(bg, (0, 0), mask)
layer = Image.new('RGBA', (S, S), (0, 0, 0, 0)); art(ImageDraw.Draw(layer), 1.0)
shadow = Image.new('RGBA', (S, S), (0, 0, 0, 0))
shadow.paste((0, 0, 0, 90), (0, 0), layer.split()[3]); shadow = shadow.filter(ImageFilter.GaussianBlur(S*0.012))
icon = Image.alpha_composite(icon, shadow)
icon = Image.alpha_composite(icon, layer)
finish(icon, 1024).save('assets/icons/app_icon.png')
finish(icon, 512).save('assets/logos/logo.png')

# adaptive foreground: transparent, art inside safe zone
fg = Image.new('RGBA', (S, S), (0, 0, 0, 0)); art(ImageDraw.Draw(fg), 0.62)
finish(fg, 1024).save('assets/icons/icon_foreground.png')
print('done')
