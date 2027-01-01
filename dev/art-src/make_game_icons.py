# Menu icons for every CowCasino game but Craps (make_craps_icon.py), painted
# in the same style: a scene on a colored backdrop inside a WoW-style icon
# frame. Each is 64x64, 32-bit TGA, so it works on 1.12 and WoW Forever.
#   python3 make_game_icons.py <Art folder> <preview.png>
from PIL import Image, ImageDraw, ImageFilter, ImageFont
import sys, math, os

S = 512
SERIF = "/usr/share/fonts/truetype/dejavu/DejaVuSerif-Bold.ttf"
SANS = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
OUT, PREVIEW = sys.argv[1], sys.argv[2]

RED = (175, 22, 22, 255)
INK = (25, 22, 20, 255)
IVORY = (246, 240, 222, 255)
GOLD = (222, 178, 64, 255)
DARKGOLD = (120, 86, 24, 255)


def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def backdrop(inner, outer):
    img = Image.new("RGBA", (S, S), outer)
    d = ImageDraw.Draw(img)
    for r in range(int(S * 0.75), 0, -2):
        d.ellipse((S / 2 - r, S / 2 - r, S / 2 + r, S / 2 + r), fill=lerp(inner, outer, r / (S * 0.75)))
    return img


def shadow(img, shape_fn, off=(14, 20), blur=14, alpha=150):
    sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    shape_fn(ImageDraw.Draw(sh), off, (0, 0, 0, alpha))
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(blur)))


def frame(img):
    fr = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fr)
    for i in range(26):
        t = i / 25
        fd.rectangle((i, i, S - 1 - i, S - 1 - i),
                     outline=lerp((40, 28, 12, 255), (150, 118, 52, 0), t) if i > 3 else (20, 14, 6, 255))
    img.alpha_composite(fr)
    return img


def rotated_card(img, cx, cy, w, h, angle, rank, suit, color):
    card = Image.new("RGBA", (w + 40, h + 40), (0, 0, 0, 0))
    cd = ImageDraw.Draw(card)
    cd.rounded_rectangle((20, 20, 20 + w, 20 + h), radius=int(w * 0.12), fill=IVORY, outline=(90, 80, 60, 255), width=5)
    f = ImageFont.truetype(SERIF, int(h * 0.26))
    cd.text((20 + w * 0.12, 20 + h * 0.05), rank, font=f, fill=color)
    fs = ImageFont.truetype(SERIF, int(h * 0.20))
    cd.text((20 + w * 0.13, 20 + h * 0.31), suit, font=fs, fill=color)
    fb = ImageFont.truetype(SERIF, int(h * 0.48))
    tw = cd.textlength(suit, font=fb)
    cd.text((20 + w * 0.58 - tw / 2, 20 + h * 0.40), suit, font=fb, fill=color)
    card = card.rotate(angle, resample=Image.BICUBIC, expand=True)
    sh = Image.new("RGBA", card.size, (0, 0, 0, 0))
    sh.putalpha(card.getchannel("A").point(lambda a: int(a * 0.6)))
    sh = sh.filter(ImageFilter.GaussianBlur(10))
    img.alpha_composite(sh, (int(cx - card.width / 2 + 12), int(cy - card.height / 2 + 16)))
    img.alpha_composite(card, (int(cx - card.width / 2), int(cy - card.height / 2)))


def chip(d, cx, cy, r, color, edge=(240, 235, 225, 255)):
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=color, outline=(30, 20, 10, 255), width=4)
    for k in range(8):
        a = k * math.pi / 4
        x, y = cx + math.cos(a) * r * 0.82, cy + math.sin(a) * r * 0.82
        d.ellipse((x - r * 0.12, y - r * 0.12, x + r * 0.12, y + r * 0.12), fill=edge)
    d.ellipse((cx - r * 0.55, cy - r * 0.55, cx + r * 0.55, cy + r * 0.55), outline=edge, width=4)


def chip_stack(img, cx, base_y, r, n, color):
    d = ImageDraw.Draw(img)
    shadow(img, lambda sd, o, c: sd.ellipse((cx - r + o[0], base_y - r * 0.45 + o[1], cx + r + o[0], base_y + r * 0.45 + o[1]), fill=c))
    for k in range(n):
        y = base_y - k * r * 0.22
        d.ellipse((cx - r, y - r * 0.42 + r * 0.16, cx + r, y + r * 0.42 + r * 0.16), fill=lerp(color, (0, 0, 0, 255), 0.45))
        d.ellipse((cx - r, y - r * 0.42, cx + r, y + r * 0.42), fill=color, outline=(30, 20, 10, 255), width=3)
        for j in range(6):
            a = j * math.pi / 3
            x = cx + math.cos(a) * r * 0.85
            yy = y + math.sin(a) * r * 0.36
            d.ellipse((x - r * 0.08, yy - r * 0.05, x + r * 0.08, yy + r * 0.05), fill=(240, 235, 225, 255))


# --- Blackjack: an ace and a king fanned, a blackjack --------------------------
def blackjack():
    img = backdrop((40, 140, 70, 255), (10, 50, 25, 255))
    rotated_card(img, 205, 270, 200, 280, 12, "A", "♠", INK)
    rotated_card(img, 305, 265, 200, 280, -10, "K", "♥", RED)
    return frame(img)


# --- Texas Hold'em: two aces and a stack of chips ------------------------------
def holdem():
    img = backdrop((40, 90, 150, 255), (12, 24, 60, 255))
    rotated_card(img, 190, 225, 170, 240, 14, "A", "♠", INK)
    rotated_card(img, 280, 215, 170, 240, -8, "A", "♦", RED)
    chip_stack(img, 360, 420, 80, 5, (170, 25, 25, 255))
    chip_stack(img, 165, 435, 70, 3, (30, 30, 30, 255))
    return frame(img)


# --- Five-Card Draw: a full house fanned out, five cards ----------------------
def draw():
    img = backdrop((120, 50, 120, 255), (40, 12, 45, 255))
    fan = [("K", "♠", INK), ("K", "♥", RED), ("K", "♣", INK), ("7", "♦", RED), ("7", "♠", INK)]
    for i, (rank, suit, color) in enumerate(fan):
        k = i - 2
        rotated_card(img, 256 + k * 62, 270 + abs(k) * 14, 150, 212, -k * 13, rank, suit, color)
    return frame(img)


# --- Video Poker: a machine screen, five cards, two of them HELD --------------
def videopoker():
    img = backdrop((30, 50, 140, 255), (8, 10, 45, 255))
    d = ImageDraw.Draw(img)
    # the cabinet and its screen
    shadow(img, lambda sd, o, c: sd.rounded_rectangle((52 + o[0], 110 + o[1], 460 + o[0], 410 + o[1]), radius=30, fill=c))
    d.rounded_rectangle((52, 110, 460, 410), radius=30, fill=(170, 135, 55, 255), outline=(60, 45, 15, 255), width=6)
    d.rounded_rectangle((74, 132, 438, 388), radius=16, fill=(10, 20, 110, 255), outline=(20, 15, 5, 255), width=5)
    fan = [("A", "♠", INK), ("A", "♥", RED), ("7", "♣", INK), ("A", "♦", RED), ("3", "♠", INK)]
    for i, (rank, suit, color) in enumerate(fan):
        rotated_card(img, 120 + i * 68, 238, 62, 96, 0, rank, suit, color)
    d = ImageDraw.Draw(img)
    for i in (0, 1, 3):     # HELD bars under the kept cards
        x = 120 + i * 68
        d.rounded_rectangle((x - 30, 312, x + 30, 334), radius=6, fill=(255, 210, 40, 255))
    return frame(img)


# --- Three Card Poker: three queens fanned, a chip in front -------------------
def threecard():
    img = backdrop((40, 150, 90, 255), (8, 45, 22, 255))
    fan = [("Q", "♣", INK), ("Q", "♥", RED), ("Q", "♠", INK)]
    for i, (rank, suit, color) in enumerate(fan):
        k = i - 1
        rotated_card(img, 256 + k * 82, 240 + abs(k) * 16, 180, 254, -k * 15, rank, suit, color)
    d = ImageDraw.Draw(img)
    shadow(img, lambda sd, o, c: sd.ellipse((330 + o[0], 330 + o[1], 450 + o[0], 450 + o[1]), fill=c))
    chip(d, 390, 390, 60, (190, 30, 30, 255))
    return frame(img)


# --- Keno: a board of numbers, some caught in gold, and a drawn ball ----------
def keno():
    img = backdrop((95, 60, 150, 255), (25, 12, 50, 255))
    d = ImageDraw.Draw(img)
    f = ImageFont.truetype(SANS, 34)
    caught = {(0, 1), (1, 3), (2, 0), (2, 2), (3, 1)}
    picked = {(0, 3), (1, 0), (3, 3)}
    x0, y0, cw, gap = 70, 82, 80, 12
    shadow(img, lambda sd, o, c: sd.rounded_rectangle((x0 - 14 + o[0], y0 - 14 + o[1], x0 + 4 * cw + 3 * gap + 14 + o[0],
                                                    y0 + 4 * cw + 3 * gap + 14 + o[1]), radius=18, fill=c))
    d.rounded_rectangle((x0 - 14, y0 - 14, x0 + 4 * cw + 3 * gap + 14, y0 + 4 * cw + 3 * gap + 14), radius=18,
                        fill=(20, 16, 30, 255), outline=(150, 118, 52, 255), width=6)
    n = 1
    for r in range(4):
        for c in range(4):
            x, y = x0 + c * (cw + gap), y0 + r * (cw + gap)
            if (r, c) in caught:
                fill, ink = (240, 190, 40, 255), INK
            elif (r, c) in picked:
                fill, ink = (40, 110, 230, 255), IVORY
            else:
                fill, ink = (45, 42, 60, 255), (200, 200, 210, 255)
            d.rounded_rectangle((x, y, x + cw, y + cw), radius=10, fill=fill)
            t = str(n * 5)
            tw = d.textlength(t, font=f)
            d.text((x + cw / 2 - tw / 2, y + cw / 2 - 20), t, font=f, fill=ink)
            n += 1
    # a drawn ball
    cx, cy, r = 392, 392, 78
    shadow(img, lambda sd, o, c: sd.ellipse((cx - r + o[0], cy - r + o[1], cx + r + o[0], cy + r + o[1]), fill=c))
    for k in range(r, 0, -2):
        d.ellipse((cx - k, cy - k, cx + k, cy + k), fill=lerp((255, 255, 255, 255), (190, 25, 25, 255), k / r))
    d.ellipse((cx - r * 0.55, cy - r * 0.55, cx + r * 0.55, cy + r * 0.55), fill=IVORY)
    fb = ImageFont.truetype(SANS, 56)
    tw = d.textlength("42", font=fb)
    d.text((cx - tw / 2, cy - 34), "42", font=fb, fill=INK)
    return frame(img)


# --- Deathroll: a die showing the dreaded 1, on blood red ----------------------
def deathroll():
    img = backdrop((150, 30, 25, 255), (40, 5, 5, 255))
    d = ImageDraw.Draw(img)
    cx, cy, R = 256, 262, 175
    hexagon = [(cx + R * math.cos(math.pi / 6 + k * math.pi / 3), cy + R * math.sin(math.pi / 6 + k * math.pi / 3)) for k in range(6)]
    shadow(img, lambda sd, o, c: sd.polygon([(x + o[0], y + o[1]) for x, y in hexagon], fill=c), off=(16, 22), blur=16)
    d.polygon(hexagon, fill=IVORY, outline=(60, 50, 40, 255))
    # the facets of a d20 seen face on
    inner = [(cx + R * 0.5 * math.cos(-math.pi / 2 + k * 2 * math.pi / 3), cy + R * 0.5 * math.sin(-math.pi / 2 + k * 2 * math.pi / 3)) for k in range(3)]
    shade = [(225, 215, 195, 255), (205, 195, 175, 255), (230, 222, 205, 255)]
    for k in range(6):
        a, b = hexagon[k], hexagon[(k + 1) % 6]
        tip = inner[((k + 2) // 2) % 3]
        d.polygon([a, b, tip], fill=shade[k % 3])
    d.polygon(inner, fill=(250, 245, 232, 255))
    for k in range(6):
        d.line([hexagon[k], inner[((k + 1) // 2) % 3]], fill=(120, 105, 85, 255), width=4)
    d.polygon(inner, outline=(120, 105, 85, 255), width=4)
    d.polygon(hexagon, outline=(60, 50, 40, 255), width=8)
    f = ImageFont.truetype(SERIF, 120)
    tw = d.textlength("1", font=f)
    d.text((cx - tw / 2, cy - 78), "1", font=f, fill=(185, 15, 15, 255))
    return frame(img)


# --- Roulette: the wheel from above, with the ball -----------------------------
def roulette():
    img = backdrop((95, 60, 30, 255), (35, 18, 8, 255))
    d = ImageDraw.Draw(img)
    cx, cy, R = 256, 256, 205
    shadow(img, lambda sd, o, c: sd.ellipse((cx - R + o[0], cy - R + o[1], cx + R + o[0], cy + R + o[1]), fill=c))
    d.ellipse((cx - R, cy - R, cx + R, cy + R), fill=(92, 52, 22, 255), outline=(40, 20, 6, 255), width=6)
    r1, r2 = R * 0.88, R * 0.58
    n = 18
    for k in range(n):
        a0, a1 = 360 / n * k - 90, 360 / n * (k + 1) - 90
        col = (20, 140, 50, 255) if k == 0 else ((185, 25, 25, 255) if k % 2 else (25, 22, 22, 255))
        d.pieslice((cx - r1, cy - r1, cx + r1, cy + r1), a0, a1, fill=col, outline=GOLD, width=3)
    d.ellipse((cx - r2, cy - r2, cx + r2, cy + r2), fill=(130, 78, 32, 255), outline=GOLD, width=5)
    for k in range(4):
        a = k * math.pi / 2 + 0.3
        d.line((cx, cy, cx + math.cos(a) * r2 * 0.85, cy + math.sin(a) * r2 * 0.85), fill=GOLD, width=12)
    d.ellipse((cx - 30, cy - 30, cx + 30, cy + 30), fill=GOLD, outline=DARKGOLD, width=4)
    bx, by = cx + math.cos(-0.9) * R * 0.74, cy + math.sin(-0.9) * R * 0.74
    d.ellipse((bx - 20, by - 20, bx + 20, by + 20), fill=(250, 250, 250, 255), outline=(120, 120, 120, 255), width=3)
    d.ellipse((bx - 10, by - 12, bx - 2, by - 4), fill=(255, 255, 255, 255))
    return frame(img)


# --- Slots: a machine window showing three red sevens --------------------------
def slots():
    img = backdrop((150, 40, 110, 255), (40, 8, 30, 255))
    d = ImageDraw.Draw(img)
    shadow(img, lambda sd, o, c: sd.rounded_rectangle((70 + o[0], 120 + o[1], 442 + o[0], 392 + o[1]), radius=36, fill=c))
    d.rounded_rectangle((70, 120, 442, 392), radius=36, fill=GOLD, outline=DARKGOLD, width=8)
    d.rounded_rectangle((100, 160, 412, 352), radius=16, fill=(40, 25, 15, 255))
    f = ImageFont.truetype(SANS, 150)
    for k in range(3):
        x0 = 108 + k * 102
        d.rectangle((x0, 168, x0 + 94, 344), fill=IVORY)
        tw = d.textlength("7", font=f)
        d.text((x0 + 47 - tw / 2 + 4, 182 + 4), "7", font=f, fill=(60, 10, 10, 255))
        d.text((x0 + 47 - tw / 2, 182), "7", font=f, fill=RED)
    d.line((100, 256, 412, 256), fill=(255, 210, 60, 200), width=4)
    # lights on top
    for k in range(5):
        x = 120 + k * 68
        d.ellipse((x - 16, 92, x + 16, 124), fill=(255, 230, 120, 255) if k % 2 == 0 else (255, 120, 60, 255),
                  outline=DARKGOLD, width=3)
    return frame(img)


# --- Mines: a lit bomb on the tiles, with a gem --------------------------------
def mines():
    img = backdrop((70, 80, 110, 255), (16, 18, 30, 255))
    d = ImageDraw.Draw(img)
    for row in range(4):
        for col in range(4):
            x0, y0 = 50 + col * 106, 50 + row * 106
            fill = (30, 80, 45, 255) if (row, col) in ((0, 0), (3, 1), (2, 3)) else (42, 46, 62, 255)
            d.rounded_rectangle((x0, y0, x0 + 96, y0 + 96), radius=10, fill=fill, outline=(95, 100, 125, 255), width=4)
    # gem
    gx, gy = 98, 98
    d.polygon([(gx - 30, gy - 8), (gx - 14, gy - 28), (gx + 14, gy - 28), (gx + 30, gy - 8), (gx, gy + 30)], fill=(90, 210, 240, 255),
              outline=(20, 70, 100, 255))
    d.polygon([(gx - 14, gy - 28), (gx + 14, gy - 28), (gx, gy - 8)], fill=(190, 245, 255, 255))
    # bomb
    cx, cy, r = 280, 300, 135
    shadow(img, lambda sd, o, c: sd.ellipse((cx - r + o[0], cy - r + o[1], cx + r + o[0], cy + r + o[1]), fill=c))
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(32, 32, 38, 255), outline=(10, 10, 12, 255), width=6)
    d.ellipse((cx - r * 0.6, cy - r * 0.7, cx - r * 0.05, cy - r * 0.25), fill=(95, 95, 110, 255))
    d.rectangle((cx + r * 0.35, cy - r * 1.05, cx + r * 0.8, cy - r * 0.7), fill=(70, 70, 80, 255), outline=(10, 10, 12, 255), width=4)
    d.line([(cx + r * 0.6, cy - r * 1.05), (cx + r * 0.75, cy - r * 1.35), (cx + r * 1.0, cy - r * 1.45)], fill=(160, 120, 70, 255), width=10)
    sx, sy = cx + r * 1.05, cy - r * 1.5
    for k in range(10):
        a = k * math.pi / 5
        d.line((sx, sy, sx + math.cos(a) * 42, sy + math.sin(a) * 42), fill=(255, 220, 80, 255), width=7)
    d.ellipse((sx - 18, sy - 18, sx + 18, sy + 18), fill=(255, 250, 200, 255))
    return frame(img)


# --- Plinko: pegs, a falling ball and the slots --------------------------------
def plinko():
    img = backdrop((60, 50, 140, 255), (14, 10, 40, 255))
    d = ImageDraw.Draw(img)
    rows, dx, dy = 4, 80, 74
    for r in range(1, rows + 1):
        for k in range(r + 2):
            x = 256 + (k - (r + 1) / 2) * dx
            y = 40 + r * dy
            d.ellipse((x - 15, y - 15, x + 15, y + 15), fill=(225, 225, 245, 255))
    colors = [(240, 70, 40), (245, 160, 40), (250, 225, 90), (245, 160, 40), (240, 70, 40)]
    for i, c in enumerate(colors):
        x = 256 + (i - 2) * dx
        d.rounded_rectangle((x - dx / 2 + 5, 395, x + dx / 2 - 5, 470), radius=10, fill=c + (255,), outline=(60, 30, 10, 255), width=4)
    bx, by = 256 + 0.5 * dx, 40 + 2.5 * dy
    for k, a in enumerate((70, 120)):
        tx, ty = bx - (2 - k) * 14, by - (2 - k) * 36
        d.ellipse((tx - 22, ty - 22, tx + 22, ty + 22), fill=(255, 90, 140, a))
    d.ellipse((bx - 40, by - 40, bx + 40, by + 40), fill=(255, 90, 140, 255), outline=(120, 20, 60, 255), width=5)
    d.ellipse((bx - 22, by - 24, bx - 6, by - 8), fill=(255, 220, 235, 255))
    return frame(img)


# --- Crash: a climbing curve that ends in a burst ------------------------------
def crash():
    img = backdrop((40, 60, 90, 255), (8, 12, 22, 255))
    d = ImageDraw.Draw(img)
    for k in range(1, 5):
        d.line((60, 60 + k * 90, 452, 60 + k * 90), fill=(70, 90, 120, 255), width=2)
        d.line((60 + k * 90, 60, 60 + k * 90, 452), fill=(70, 90, 120, 255), width=2)
    d.line((60, 452, 452, 452), fill=(150, 160, 190, 255), width=5)
    d.line((60, 60, 60, 452), fill=(150, 160, 190, 255), width=5)
    pts = []
    for i in range(60):
        t = i / 59
        x = 60 + t * 290
        y = 452 - (math.exp(2.6 * t) - 1) / (math.exp(2.6) - 1) * 300
        pts.append((x, y))
    d.line(pts, fill=(255, 200, 60, 255), width=28, joint="curve")
    ex, ey = pts[-1]
    for k in range(14):
        a = k * math.pi / 7
        L = 115 if k % 2 == 0 else 70
        d.line((ex, ey, ex + math.cos(a) * L, ey + math.sin(a) * L), fill=(255, 120, 40, 255), width=18)
    d.ellipse((ex - 58, ey - 58, ex + 58, ey + 58), fill=(255, 80, 40, 255))
    d.ellipse((ex - 32, ey - 32, ex + 32, ey + 32), fill=(255, 235, 150, 255))
    return frame(img)


# --- Hi-Lo: a card between an up arrow and a down arrow -------------------------
def hilo():
    img = backdrop((30, 110, 130, 255), (8, 30, 40, 255))
    rotated_card(img, 256, 256, 190, 270, 0, "7", "\u2663", INK)

    def arrow(cx, cy, up, col):
        w, h, stem = 120, 170, 52
        sgn = -1 if up else 1
        tip, base = cy + sgn * h / 2, cy - sgn * h / 2
        mid = cy + sgn * h * 0.02
        poly = [(cx, tip), (cx + w / 2, mid), (cx + stem / 2, mid), (cx + stem / 2, base),
                (cx - stem / 2, base), (cx - stem / 2, mid), (cx - w / 2, mid)]
        sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ImageDraw.Draw(sh).polygon([(x + 8, y + 12) for x, y in poly], fill=(0, 0, 0, 150))
        img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(8)))
        ImageDraw.Draw(img).polygon(poly, fill=col, outline=(20, 20, 20, 255), width=6)

    arrow(96, 190, True, (70, 220, 90, 255))
    arrow(416, 322, False, (235, 70, 60, 255))
    return frame(img)


# --- Checkers and Chess: pieces on a slice of board ---------------------------
def board_backdrop(light, dark, n=4):
    img = Image.new("RGBA", (S, S), dark)
    d = ImageDraw.Draw(img)
    step = S / n
    for r in range(n):
        for c in range(n):
            if (r + c) % 2 == 0:
                d.rectangle((c * step, r * step, (c + 1) * step, (r + 1) * step), fill=light)
    # darken toward the corners so the pieces stand out
    vig = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    vd = ImageDraw.Draw(vig)
    for r in range(int(S * 0.75), int(S * 0.3), -4):
        a = int(150 * (r - S * 0.3) / (S * 0.45))
        vd.ellipse((S / 2 - r, S / 2 - r, S / 2 + r, S / 2 + r), outline=(0, 0, 0, a), width=6)
    img.alpha_composite(vig.filter(ImageFilter.GaussianBlur(8)))
    return img


def checker(img, cx, cy, R, base, rim, crown=False):
    shadow(img, lambda sd, o, c: sd.ellipse((cx - R + o[0], cy - R + o[1], cx + R + o[0], cy + R + o[1] + 22), fill=c))
    d = ImageDraw.Draw(img)
    d.ellipse((cx - R, cy - R + 22, cx + R, cy + R + 22), fill=rim)
    d.ellipse((cx - R, cy - R, cx + R, cy + R), fill=base, outline=rim, width=8)
    for rr in (R * 0.75, R * 0.52):
        d.ellipse((cx - rr, cy - rr, cx + rr, cy + rr), outline=rim, width=7)
    if crown:
        k = R / 100
        pts = [(cx - 50 * k, cy + 28 * k), (cx - 56 * k, cy - 30 * k), (cx - 24 * k, cy), (cx, cy - 46 * k),
               (cx + 24 * k, cy), (cx + 56 * k, cy - 30 * k), (cx + 50 * k, cy + 28 * k)]
        d.polygon(pts, fill=GOLD, outline=DARKGOLD, width=6)
        d.rectangle((cx - 50 * k, cy + 24 * k, cx + 50 * k, cy + 40 * k), fill=GOLD, outline=DARKGOLD, width=6)


def checkers():
    img = board_backdrop((214, 196, 156, 255), (58, 88, 54, 255))
    checker(img, 196, 300, 120, (40, 38, 36, 255), (12, 10, 10, 255))
    checker(img, 318, 214, 120, (190, 30, 28, 255), (90, 10, 10, 255), crown=True)
    return frame(img)


def chess():
    img = board_backdrop((230, 214, 176, 255), (140, 94, 56, 255))
    f = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 330)
    for glyph, x, y, fill, edge in (("\u265e", 30, 120, (38, 34, 32, 255), (205, 196, 178, 255)),
                                    ("\u265a", 158, 70, (246, 240, 222, 255), (35, 28, 22, 255))):
        layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        ld = ImageDraw.Draw(layer)
        ld.text((x, y), glyph, font=f, fill=fill, stroke_width=12, stroke_fill=edge)
        ld.text((x, y), glyph, font=f, fill=fill)
        sh = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        sh.putalpha(layer.split()[3].point(lambda v: v * 150 // 255))
        img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(12)), (14, 20))
        img.alpha_composite(layer)
    return frame(img)


# --- Battleship: a warship on a gridded sea, a hit burning ------------------
def battleship():
    img = Image.new("RGBA", (S, S), (24, 62, 104, 255))
    d = ImageDraw.Draw(img)
    for i in range(0, S, S // 6):
        d.line((i, 0, i, S), fill=(52, 98, 146, 255), width=3)
        d.line((0, i, S, i), fill=(52, 98, 146, 255), width=3)
    # the ship, side on
    hull = [(40, 270), (472, 270), (430, 340), (82, 340)]
    shadow(img, lambda sd, o, c: sd.polygon([(x + o[0], y + o[1]) for x, y in hull], fill=c))
    d = ImageDraw.Draw(img)
    d.polygon(hull, fill=(120, 128, 140, 255), outline=(40, 44, 50, 255), width=6)
    d.rectangle((150, 220, 330, 272), fill=(140, 148, 160, 255), outline=(40, 44, 50, 255), width=6)
    d.rectangle((210, 168, 268, 222), fill=(150, 158, 170, 255), outline=(40, 44, 50, 255), width=6)
    d.rectangle((232, 120, 246, 170), fill=(60, 64, 70, 255))
    for x in (100, 380):
        d.ellipse((x - 26, 236, x + 26, 274), fill=(110, 118, 128, 255), outline=(40, 44, 50, 255), width=5)
        d.line((x, 250, x + (60 if x > 200 else -60), 236), fill=(60, 64, 70, 255), width=10)
    # a hit: fire on the bow
    import math as _m
    c = (392, 262)
    for r1, r2, col in ((80, 36, (190, 20, 10, 255)), (58, 26, (255, 110, 20, 255)), (34, 14, (255, 220, 70, 255))):
        pts = []
        for i in range(18):
            r = r1 if i % 2 == 0 else r2
            a = i * _m.pi / 9
            pts.append((c[0] + r * _m.cos(a), c[1] + r * _m.sin(a)))
        d.polygon(pts, fill=col)
    # a splash where a shot missed
    for dx, dy, r in ((-70, -60, 16), (-40, -88, 10), (-100, -84, 9)):
        d.ellipse((150 + dx - r, 420 + dy - r, 150 + dx + r, 420 + dy + r), fill=(225, 240, 255, 230))
    d.ellipse((60, 380, 140, 400), outline=(225, 240, 255, 220), width=6)
    return frame(img)


def sketch():
    img = backdrop((70, 120, 150, 255), (22, 40, 58, 255))
    d = ImageDraw.Draw(img)
    # a sheet of paper, a little turned, with a doodled dragon-ish face
    sheet = [(92, 120), (400, 92), (424, 400), (116, 428)]
    shadow(img, lambda sd, o, c: sd.polygon([(x + o[0], y + o[1]) for x, y in sheet], fill=c))
    d = ImageDraw.Draw(img)
    d.polygon(sheet, fill=(246, 240, 224, 255), outline=(120, 100, 70, 255), width=5)
    d.arc((150, 170, 330, 350), 200, 520, fill=(30, 26, 24, 255), width=12)          # a head
    d.ellipse((200, 220, 226, 246), fill=(30, 26, 24, 255))                       # eyes
    d.ellipse((262, 214, 288, 240), fill=(30, 26, 24, 255))
    d.arc((205, 250, 290, 310), 20, 160, fill=(200, 30, 24, 255), width=10)      # a grin
    d.line([(178, 186), (150, 120), (214, 172)], fill=(30, 26, 24, 255), width=11, joint="curve")   # horns
    d.line([(296, 168), (330, 104), (318, 182)], fill=(30, 26, 24, 255), width=11, joint="curve")
    d.line([(150, 372), (190, 352), (230, 380), (270, 352), (310, 378), (350, 356)], fill=(40, 90, 200, 255), width=9, joint="curve")
    # a pencil across the corner
    pencil = [(330, 470), (470, 330), (494, 354), (354, 494)]
    shadow(img, lambda sd, o, c: sd.polygon([(x + o[0], y + o[1]) for x, y in pencil], fill=c), blur=10)
    d = ImageDraw.Draw(img)
    d.polygon(pencil, fill=GOLD, outline=DARKGOLD, width=5)
    d.polygon([(330, 470), (354, 494), (300, 506)], fill=(238, 206, 160, 255), outline=DARKGOLD, width=4)
    d.polygon([(312, 488), (318, 500), (300, 506)], fill=INK)
    d.polygon([(470, 330), (494, 354), (506, 342), (482, 318)], fill=(220, 120, 140, 255), outline=DARKGOLD, width=4)
    return frame(img)


def hangman():
    img = backdrop((150, 110, 70, 255), (48, 30, 18, 255))
    wood, dark = (120, 78, 40, 255), (60, 36, 16, 255)
    def gallows(d, o, c=None):
        for box in ((70, 430, 330, 462), (110, 70, 142, 450), (110, 70, 380, 100)):
            d.rectangle([box[0] + o[0], box[1] + o[1], box[2] + o[0], box[3] + o[1]], fill=c or wood)
        d.line([(126 + o[0], 170 + o[1]), (210 + o[0], 86 + o[1])], fill=c or wood, width=26)
    shadow(img, lambda sd, o, c: gallows(sd, o, c))
    d = ImageDraw.Draw(img)
    gallows(d, (0, 0))
    for box in ((70, 430, 330, 462), (110, 70, 142, 450), (110, 70, 380, 100)):
        d.rectangle(box, outline=dark, width=5)
    d.line([(350, 100), (350, 168)], fill=(220, 200, 150, 255), width=8)            # the rope
    ink = (250, 246, 236, 255)
    d.ellipse((316, 166, 384, 234), outline=ink, width=12)                          # the figure, chalk white
    d.line([(350, 234), (350, 340)], fill=ink, width=12)
    d.line([(350, 262), (304, 304)], fill=ink, width=12)
    d.line([(350, 262), (396, 304)], fill=ink, width=12)
    d.line([(350, 340), (312, 404)], fill=ink, width=12)
    # a word in blanks along the bottom, one letter found
    for i in range(5):
        x = 170 + i * 56
        d.rectangle((x, 476, x + 38, 484), fill=GOLD)
    d.text((228, 420), "A", fill=GOLD, font=ImageFont.truetype(SERIF, 54))
    return frame(img)


def mafia():
    img = backdrop((90, 30, 34, 255), (24, 8, 10, 255))
    hat, band, edge = (34, 32, 36, 255), (150, 24, 28, 255), (8, 8, 10, 255)
    def fedora(d, o, c=None):
        d.ellipse((60 + o[0], 300 + o[1], 452 + o[0], 392 + o[1]), fill=c or hat)          # the brim
        d.rounded_rectangle((140 + o[0], 150 + o[1], 372 + o[0], 352 + o[1]), radius=60, fill=c or hat)  # the crown
    shadow(img, lambda sd, o, c: fedora(sd, o, c))
    d = ImageDraw.Draw(img)
    fedora(d, (0, 0))
    d.ellipse((60, 300, 452, 392), outline=edge, width=6)
    d.rounded_rectangle((140, 150, 372, 352), radius=60, outline=edge, width=6)
    d.polygon([(200, 158), (256, 196), (312, 158)], fill=(20, 18, 22, 255))             # the pinch
    d.rectangle((143, 288, 369, 326), fill=band)                                          # the hat band
    d.line([(143, 288), (369, 288)], fill=edge, width=4); d.line([(143, 326), (369, 326)], fill=edge, width=4)
    # a playing card tucked in the band, face down
    d.rounded_rectangle((300, 232, 352, 316), radius=8, fill=(240, 232, 214, 255), outline=edge, width=4)
    d.rectangle((310, 244, 342, 304), outline=band, width=4)
    return frame(img)


def oddcow():
    img = backdrop((96, 150, 70, 255), (26, 50, 20, 255))
    def heads(d, o, c=None):
        for cx, cy, r in ((130, 300, 72), (256, 250, 80), (382, 300, 72)):
            d.ellipse((cx - r + o[0], cy - r + o[1], cx + r + o[0], cy + r + o[1]), fill=c or IVORY)
    shadow(img, lambda sd, o, c: heads(sd, o, c))
    d = ImageDraw.Draw(img)
    heads(d, (0, 0))
    # three cows: two spotted alike, the middle one the odd one out (orange spots, a question mark)
    for cx, cy, r in ((130, 300, 72), (382, 300, 72)):
        d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=INK, width=6)
        d.ellipse((cx - 40, cy - 46, cx - 2, cy - 12), fill=INK)
        d.ellipse((cx + 12, cy + 6, cx + 50, cy + 40), fill=INK)
        d.ellipse((cx - 30, cy + 28, cx + 30, cy + 62), fill=(236, 170, 170, 255), outline=INK, width=4)   # muzzle
    cx, cy, r = 256, 250, 80
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=INK, width=6)
    d.ellipse((cx - 50, cy - 52, cx - 8, cy - 14), fill=(220, 110, 30, 255))
    d.ellipse((cx + 18, cy - 10, cx + 58, cy + 30), fill=(220, 110, 30, 255))
    for hx in (-56, 56):                                                                            # horns
        d.polygon([(cx + hx - 14, cy - 62), (cx + hx + 14, cy - 62), (cx + hx * 1.5, cy - 112)], fill=GOLD, outline=DARKGOLD)
    d.text((cx - 22, cy + 70), "?", fill=GOLD, font=ImageFont.truetype(SERIF, 110), stroke_width=4, stroke_fill=DARKGOLD)
    return frame(img)


def categories():
    img = backdrop((70, 110, 160, 255), (16, 28, 52, 255))
    sheet = [(96, 84), (380, 84), (380, 440), (96, 440)]
    shadow(img, lambda sd, o, c: sd.polygon([(x + o[0], y + o[1]) for x, y in sheet], fill=c))
    d = ImageDraw.Draw(img)
    d.polygon(sheet, fill=(246, 240, 224, 255), outline=(120, 100, 70, 255))
    for i in range(5):                                       # the list: lines with a tick or a cross
        y = 168 + i * 56
        d.line([(150, y), (330 if i % 2 else 300, y)], fill=(70, 70, 90, 255), width=10)
        if i in (0, 2, 3):
            d.line([(110, y - 6), (122, y + 6), (138, y - 14)], fill=(40, 150, 50, 255), width=8)
        else:
            d.line([(112, y - 12), (136, y + 10)], fill=(200, 40, 30, 255), width=8)
            d.line([(136, y - 12), (112, y + 10)], fill=(200, 40, 30, 255), width=8)
    # the round's letter, on a gold tile
    tile = (300, 300, 470, 470)
    shadow(img, lambda sd, o, c: sd.rounded_rectangle((tile[0] + o[0], tile[1] + o[1], tile[2] + o[0], tile[3] + o[1]), radius=26, fill=c))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle(tile, radius=26, fill=GOLD, outline=DARKGOLD, width=8)
    d.text((385, 388), "B", fill=INK, font=ImageFont.truetype(SERIF, 130), anchor="mm")
    return frame(img)


def telephone():
    img = backdrop((150, 90, 150, 255), (40, 20, 44, 255))
    # two sheets: words on one, the doodle they became on the other, a dashed arrow between
    left = [(60, 120), (236, 100), (252, 300), (76, 320)]
    right = [(270, 210), (452, 226), (440, 430), (258, 414)]
    for sh in (left, right):
        shadow(img, lambda sd, o, c, sh=sh: sd.polygon([(x + o[0], y + o[1]) for x, y in sh], fill=c))
    d = ImageDraw.Draw(img)
    for sh in (left, right):
        d.polygon(sh, fill=(246, 240, 224, 255), outline=(120, 100, 70, 255))
    for i in range(3):
        y = 160 + i * 44
        d.line([(96, y + 6 - i * 2), (210 - i * 26, y - 6 - i * 2)], fill=INK, width=12)
    # the doodle: a cow-ish face with wings
    d.ellipse((310, 268, 410, 368), outline=INK, width=9)
    d.ellipse((336, 300, 350, 314), fill=INK); d.ellipse((370, 300, 384, 314), fill=INK)
    d.arc((334, 316, 388, 352), 20, 160, fill=(200, 30, 24, 255), width=7)
    d.line([(312, 300), (282, 270), (310, 288)], fill=(40, 90, 200, 255), width=8, joint="curve")
    d.line([(408, 300), (438, 270), (410, 288)], fill=(40, 90, 200, 255), width=8, joint="curve")
    for i in range(4):                                        # the arrow
        x = 170 + i * 34
        d.line([(x, 360 + i * 8), (x + 20, 364 + i * 8)], fill=GOLD, width=10)
    d.polygon([(306, 392), (282, 372), (278, 404)], fill=GOLD)
    return frame(img)


def cowtapult():
    img = backdrop((92, 136, 190, 255), (22, 34, 66, 255))
    d = ImageDraw.Draw(img)
    d.ellipse((-160, 340, 672, 900), fill=(58, 108, 44, 255))                      # the hill
    for i in range(6):                                                             # the first of the flight
        x, y = 196 + i * 24, 268 - i * 27 + i * i
        d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=(255, 226, 120, 255))
    d.line([(108, 392), (186, 284)], fill=(120, 78, 36, 255), width=24)            # the catapult
    d.polygon([(60, 420), (216, 420), (186, 372), (90, 372)], fill=(96, 60, 28, 255))
    for x in (92, 184):
        d.ellipse((x - 30, 396, x + 30, 456), fill=(70, 44, 20, 255), outline=GOLD, width=6)
    cow = Image.new("RGBA", (S, S), (0, 0, 0, 0))                                  # the cow
    c = ImageDraw.Draw(cow)
    for x in (238, 268, 332, 360):
        c.rounded_rectangle((x, 180, x + 20, 262), radius=6, fill=IVORY, outline=INK, width=4)
    c.rounded_rectangle((224, 104, 392, 206), radius=44, fill=IVORY, outline=INK, width=6)
    c.ellipse((250, 116, 304, 162), fill=INK)
    c.ellipse((318, 146, 366, 190), fill=INK)
    c.polygon([(384, 70), (376, 40), (402, 66)], fill=GOLD)
    c.polygon([(436, 66), (454, 38), (450, 76)], fill=GOLD)
    c.rounded_rectangle((370, 62, 456, 146), radius=26, fill=IVORY, outline=INK, width=6)
    c.rounded_rectangle((404, 110, 470, 152), radius=18, fill=(236, 160, 160, 255), outline=INK, width=5)
    c.ellipse((408, 82, 422, 98), fill=INK)
    img.alpha_composite(cow.rotate(18, resample=Image.BICUBIC, center=(320, 170)))
    return frame(img)


ICONS = [("BlackjackIcon", blackjack), ("HiLoIcon", hilo), ("HoldemIcon", holdem), ("DrawIcon", draw), ("RouletteIcon", roulette), ("SlotsIcon", slots),
         ("MinesIcon", mines), ("PlinkoIcon", plinko), ("CrashIcon", crash), ("VideoPokerIcon", videopoker),
         ("ThreeCardIcon", threecard), ("KenoIcon", keno), ("DeathrollIcon", deathroll),
         ("CheckersIcon", checkers), ("ChessIcon", chess),
         ("BattleshipIcon", battleship), ("SketchIcon", sketch), ("HangmanIcon", hangman), ("MafiaIcon", mafia),
         ("OddCowIcon", oddcow), ("CategoriesIcon", categories), ("TelephoneIcon", telephone),
         ("CowtapultIcon", cowtapult)]

if __name__ == "__main__":
    big = []
    for name, fn in ICONS:
        img = fn()
        img.resize((64, 64), Image.LANCZOS).save(os.path.join(OUT, name + ".tga"))
        big.append(img)
    craps = os.path.join(OUT, "CrapsIcon.tga")
    sheet = Image.new("RGBA", ((len(big) + 1) * 150 + 10, 210), (30, 30, 30, 255))
    for i, img in enumerate(big + ([Image.open(craps).convert("RGBA").resize((512, 512), Image.NEAREST)] if os.path.exists(craps) else [])):
        sheet.paste(img.resize((140, 140), Image.LANCZOS), (10 + i * 150, 10))
        small = img.resize((64, 64), Image.LANCZOS).resize((40, 40), Image.LANCZOS)
        sheet.paste(small, (60 + i * 150, 160))
    sheet.save(PREVIEW)
