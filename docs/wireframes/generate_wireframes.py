"""Grayscale wireframes of every SafeCircle mobile screen, as Figma-friendly SVG.

Writes one SVG per screen plus a board with all of them. Group ids become Figma layer names.
Usage: python docs/wireframes/generate_wireframes.py docs/wireframes
"""
import os
import sys
from xml.sax.saxutils import escape

W, H = 390, 844
FONT = "Inter, Arial, sans-serif"

BG = "#FFFFFF"
SURFACE = "#F4F4F5"
LINE = "#D4D4D8"
MID = "#A1A1AA"
TEXT = "#27272A"
SUB = "#71717A"
DARK = "#3F3F46"
MAPC = "#E4E4E7"


def esc(s):
    return escape(s, {'"': "&quot;"})


def wrap(s, width, size):
    per = max(4, int(width / (size * 0.53)))
    words, lines, cur = s.split(), [], ""
    for w in words:
        if len(cur) + len(w) + (1 if cur else 0) > per:
            lines.append(cur)
            cur = w
        else:
            cur = f"{cur} {w}" if cur else w
    if cur:
        lines.append(cur)
    return lines


class Screen:
    def __init__(self, num, name, route, h=H, dark=False):
        self.num, self.name, self.route, self.h = num, name, route, h
        self.e = []
        self.stack = []
        self.rect(0, 0, W, h, fill=DARK if dark else BG, name="Background")

    # ---- primitives ----
    def raw(self, s):
        self.e.append(s)

    def begin(self, name):
        self.raw(f'<g id="{esc(name)}">')

    def end(self):
        self.raw("</g>")

    def rect(self, x, y, w, h, fill=SURFACE, stroke=None, r=0, name=None, dash=False, sw=1):
        st = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ""
        if dash:
            st += ' stroke-dasharray="4 4"'
        nid = f' id="{esc(name)}"' if name else ""
        self.raw(f'<rect{nid} x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{st}/>')

    def circle(self, cx, cy, r, fill=SURFACE, stroke=None, name=None, sw=1):
        st = f' stroke="{stroke}" stroke-width="{sw}"' if stroke else ""
        nid = f' id="{esc(name)}"' if name else ""
        self.raw(f'<circle{nid} cx="{cx}" cy="{cy}" r="{r}" fill="{fill}"{st}/>')

    def line(self, x1, y1, x2, y2, stroke=LINE, sw=1, dash=False):
        d = ' stroke-dasharray="6 5"' if dash else ""
        self.raw(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{stroke}" stroke-width="{sw}"{d}/>')

    def text(self, x, y, s, size=14, weight=400, fill=TEXT, anchor="start"):
        self.raw(
            f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" '
            f'fill="{fill}" text-anchor="{anchor}">{esc(s)}</text>'
        )

    def para(self, x, y, s, width=W - 48, size=14, fill=SUB, weight=400, lh=1.45, anchor="start"):
        lines = wrap(s, width, size)
        for i, ln in enumerate(lines):
            self.text(x, y + i * size * lh, ln, size, weight, fill, anchor)
        return y + len(lines) * size * lh

    # ---- components ----
    def status_bar(self, dark=False):
        c = "#FFFFFF" if dark else TEXT
        self.begin("Status bar")
        self.text(28, 30, "9:41", 15, 600, c)
        self.rect(330, 20, 30, 12, fill="none", stroke=c, r=3)
        self.rect(333, 23, 20, 6, fill=c, r=1)
        self.end()

    def app_header(self):
        self.begin("App header")
        self.circle(36, 72, 12, fill=DARK)
        self.text(56, 78, "SafeCircle", 18, 700)
        self.text(W - 24, 77, "Settings", 14, 600, SUB, "end")
        self.line(0, 100, W, 100)
        self.end()

    def back_header(self, title, action=None):
        self.begin("Header")
        self.text(24, 80, "<", 20, 500)
        self.text(48, 79, title, 18, 700)
        if action:
            self.text(W - 24, 78, action, 14, 600, SUB, "end")
        self.line(0, 100, W, 100)
        self.end()

    def bottom_nav(self, active):
        y = self.h - 84
        self.begin("Bottom navigation")
        self.rect(0, y, W, 84, fill=BG)
        self.line(0, y, W, y)
        items = ["Home", "Trip", "Circles", "Places"]
        xs = [40, 108, 176, 244]
        for lab, x in zip(items, xs):
            on = lab == active
            if on:
                self.rect(x - 26, y + 12, 52, 28, fill=LINE, r=14)
            self.rect(x - 9, y + 17, 18, 18, fill=DARK if on else "none", stroke=DARK, r=4)
            self.text(x, y + 56, lab, 12, 700 if on else 500, TEXT if on else SUB, "middle")
        self.begin("SOS button")
        self.circle(336, y + 30, 32, fill=DARK, stroke=MID, sw=4)
        self.text(336, y + 36, "SOS", 15, 800, "#FFFFFF", "middle")
        self.end()
        self.end()

    def button(self, x, y, w, label, kind="primary", h=52, name=None):
        self.begin(name or f"Button / {label}")
        if kind == "primary":
            self.rect(x, y, w, h, fill=DARK, r=14)
            self.text(x + w / 2, y + h / 2 + 5, label, 15, 700, "#FFFFFF", "middle")
        elif kind == "secondary":
            self.rect(x, y, w, h, fill=BG, stroke=DARK, r=14, sw=1.5)
            self.text(x + w / 2, y + h / 2 + 5, label, 15, 700, TEXT, "middle")
        elif kind == "danger":
            self.rect(x, y, w, h, fill=BG, stroke=DARK, r=14, sw=2.5)
            self.text(x + w / 2, y + h / 2 + 5, label, 15, 800, TEXT, "middle")
        else:
            self.text(x + w / 2, y + h / 2 + 5, label, 15, 600, TEXT, "middle")
        self.end()
        return y + h

    def field(self, x, y, w, label, value="", hint=None, h=52):
        self.begin(f"Input / {label}")
        self.text(x, y + 14, label, 13, 600, TEXT)
        self.rect(x, y + 22, w, h, fill=BG, stroke=MID, r=12, sw=1.5)
        if value:
            self.text(x + 16, y + 22 + h / 2 + 5, value, 15, 400, SUB)
        y2 = y + 22 + h
        if hint:
            y2 = self.para(x, y2 + 18, hint, w, 12, SUB) - 4
        self.end()
        return y2 + 12

    def pin_field(self, x, y, w, label, filled=0):
        self.begin(f"PIN / {label}")
        self.text(x, y + 14, label, 13, 600)
        self.rect(x, y + 22, w, 56, fill=BG, stroke=MID, r=12, sw=1.5)
        for i in range(6):
            cx = x + w / 2 - 75 + i * 30
            self.circle(cx, y + 50, 6, fill=DARK if i < filled else "none", stroke=MID)
        self.end()
        return y + 92

    def chip(self, x, y, label, on=False):
        w = len(label) * 7.6 + 30
        self.begin(f"Chip / {label}")
        self.rect(x, y, w, 34, fill=DARK if on else BG, stroke=DARK if on else MID, r=17)
        self.text(x + w / 2, y + 22, label, 13, 600, "#FFFFFF" if on else TEXT, "middle")
        self.end()
        return x + w + 8

    def tag(self, x, y, label, anchor="start"):
        w = len(label) * 7 + 18
        x0 = x - w if anchor == "end" else x
        self.rect(x0, y, w, 24, fill=LINE, r=12)
        self.text(x0 + w / 2, y + 16, label, 12, 700, TEXT, "middle")
        return x0

    def toggle(self, x, y, on=True):
        self.rect(x, y, 48, 28, fill=DARK if on else LINE, r=14)
        self.circle(x + (34 if on else 14), y + 14, 10, fill="#FFFFFF")

    def card(self, x, y, w, h, name="Card", fill=BG):
        self.rect(x, y, w, h, fill=fill, stroke=LINE, r=16, name=name)

    def icon(self, x, y, s=24, round_=False):
        if round_:
            self.circle(x + s / 2, y + s / 2, s / 2, fill=LINE)
        else:
            self.rect(x, y, s, s, fill=LINE, r=6)

    def avatar(self, cx, cy, r, initials):
        self.circle(cx, cy, r, fill=LINE)
        self.text(cx, cy + r * 0.35, initials, r * 0.85, 700, TEXT, "middle")

    def image(self, x, y, w, h, label="Illustration"):
        self.begin(f"Image / {label}")
        self.rect(x, y, w, h, fill=SURFACE, stroke=LINE, r=16)
        self.line(x, y, x + w, y + h, LINE)
        self.line(x + w, y, x, y + h, LINE)
        self.rect(x + w / 2 - 60, y + h / 2 - 13, 120, 26, fill=SURFACE, r=6)
        self.text(x + w / 2, y + h / 2 + 5, label, 12, 600, SUB, "middle")
        self.end()

    def map(self, x, y, w, h, route=False, pin=True, me=True, label="Map"):
        self.begin(f"Map / {label}")
        self.raw(f'<clipPath id="clip{self.num}_{int(y)}"><rect x="{x}" y="{y}" width="{w}" height="{h}"/></clipPath>')
        self.raw(f'<g clip-path="url(#clip{self.num}_{int(y)})">')
        self.rect(x, y, w, h, fill=MAPC)
        for i in range(-2, 12):
            xx = x + i * 70
            self.line(xx, y, xx + 140, y + h, "#D9D9DE", 10)
        for j in range(1, 6):
            yy = y + j * h / 6
            self.line(x, yy, x + w, yy + 30, "#F4F4F5", 6)
        if route:
            self.raw(
                f'<path d="M{x + 60} {y + h - 60} C {x + 120} {y + h * 0.55}, {x + w * 0.5} {y + h * 0.6}, '
                f'{x + w - 80} {y + 70}" fill="none" stroke="{DARK}" stroke-width="4" stroke-dasharray="10 7"/>'
            )
        if pin:
            px, py = (x + w - 80, y + 70) if route else (x + w * 0.62, y + h * 0.38)
            self.circle(px, py - 14, 12, fill=DARK)
            self.raw(f'<path d="M{px - 7} {py - 8} L{px} {py + 4} L{px + 7} {py - 8} Z" fill="{DARK}"/>')
        if me:
            mx, my = (x + 60, y + h - 60) if route else (x + w * 0.4, y + h * 0.55)
            self.circle(mx, my, 18, fill="#FFFFFF", stroke=DARK, sw=1)
            self.circle(mx, my, 8, fill=DARK)
        self.raw("</g>")
        self.text(x + 10, y + h - 10, "(c) OpenStreetMap", 10, 500, SUB)
        self.end()

    def row(self, y, title, sub=None, trailing=None, x=24, w=W - 48, lead="icon", h=None, divider=True):
        h = h or (68 if sub else 54)
        self.begin(f"Row / {title}")
        tx = x
        if lead == "icon":
            self.icon(x, y + h / 2 - 12)
            tx = x + 40
        elif lead and lead.startswith("av:"):
            self.avatar(x + 20, y + h / 2, 20, lead[3:])
            tx = x + 54
        elif lead == "dot":
            self.circle(x + 5, y + h / 2, 5, fill=DARK)
            tx = x + 22
        if sub:
            self.text(tx, y + h / 2 - 3, title, 15, 600)
            self.text(tx, y + h / 2 + 17, sub, 13, 400, SUB)
        else:
            self.text(tx, y + h / 2 + 5, title, 15, 600)
        if trailing == ">":
            self.text(x + w, y + h / 2 + 6, ">", 16, 500, SUB, "end")
        elif trailing == "toggle":
            self.toggle(x + w - 48, y + h / 2 - 14)
        elif trailing:
            self.text(x + w, y + h / 2 + 5, trailing, 14, 700, TEXT, "end")
        if divider:
            self.line(x, y + h, x + w, y + h)
        self.end()
        return y + h

    def section(self, y, label, action=None, x=24):
        self.text(x, y, label, 17, 700)
        if action:
            self.text(W - 24, y, action, 14, 700, SUB, "end")
        return y + 16

    def scrim(self):
        self.raw(f'<rect id="Scrim" x="0" y="0" width="{W}" height="{self.h}" fill="#18181B" fill-opacity="0.45"/>')

    def sheet(self, y, name="Bottom sheet"):
        self.begin(name)
        self.raw(
            f'<path d="M0 {y + 24} Q0 {y} 24 {y} L{W - 24} {y} Q{W} {y} {W} {y + 24} L{W} {self.h} L0 {self.h} Z" '
            f'fill="{BG}" stroke="{LINE}"/>'
        )
        self.rect(W / 2 - 22, y + 10, 44, 5, fill=MID, r=3, name="Handle")
        self.end()

    def dialog(self, y, h, title, body=None):
        self.scrim()
        self.begin("Dialog")
        self.rect(20, y, W - 40, h, fill=BG, stroke=LINE, r=24)
        ty = self.para(44, y + 44, title, W - 88, 19, TEXT, 700, 1.3)
        ny = ty + 4
        if body:
            ny = self.para(44, ty + 4, body, W - 88, 14) + 6
        return ny

    # ---- output ----
    def svg(self):
        return "\n".join(self.e)


# --------------------------------------------------------------------------------------------
SCREENS = []


def screen(num, name, route, h=H, dark=False):
    def deco(fn):
        s = Screen(num, name, route, h, dark)
        fn(s)
        SCREENS.append(s)
        return fn
    return deco


# ---------------- Onboarding ----------------
@screen("01", "Landing", "/", h=1880)
def _(s):
    s.status_bar()
    s.begin("Top bar")
    s.circle(36, 72, 12, fill=DARK)
    s.text(56, 78, "SafeCircle", 18, 700)
    s.text(W - 24, 77, "Sign in", 14, 700, TEXT, "end")
    s.end()
    s.begin("Hero")
    s.tag(24, 120, "Safety companion for students")
    s.text(24, 200, "Get there", 40, 800)
    s.rect(22, 214, 210, 46, fill=LINE, r=6)
    s.text(24, 250, "together.", 40, 800)
    s.para(24, 292, "Quiet when things are fine, quick when they are not.", W - 48, 16)
    s.button(24, 340, W - 48, "Get started")
    s.button(24, 404, W - 48, "See how it works", "secondary")
    s.image(24, 480, W - 48, 300, "Route illustration")
    s.card(48, 720, 200, 70, "Floating card")
    s.icon(62, 740, 28, True)
    s.text(100, 750, "Arrived safely", 14, 700)
    s.text(100, 770, "Shared with 3 people", 12, 400, SUB)
    s.end()
    s.begin("How it works")
    y = s.section(850, "Three steps, every trip.")
    for i, (t, b) in enumerate([
        ("Start a trip", "Pick where you are going and when you expect to arrive."),
        ("Share with your circle", "Your trusted people follow your route live until you get there."),
        ("Check in safely", "Tap once when you arrive so everyone knows you made it."),
    ]):
        yy = y + 16 + i * 104
        s.card(24, yy, W - 48, 90)
        s.text(44, yy + 34, f"0{i + 1}", 20, 800, MID)
        s.text(88, yy + 32, t, 16, 700)
        s.para(88, yy + 54, b, W - 140, 13)
    s.end()
    s.begin("Features")
    y = s.section(1220, "Everything your trip needs.")
    feats = ["Trip sharing", "Trusted circle", "Safety check-in", "SOS alert", "Nearby places", "Shake-to-SOS"]
    for i, f in enumerate(feats):
        cx = 24 + (i % 2) * 176
        cy = y + 16 + (i // 2) * 120
        s.card(cx, cy, 166, 108)
        s.icon(cx + 16, cy + 16, 32)
        s.text(cx + 16, cy + 72, f, 15, 700)
        s.text(cx + 16, cy + 92, "One line description", 12, 400, SUB)
    s.end()
    s.begin("Closing")
    s.rect(24, 1620, W - 48, 150, fill=DARK, r=20)
    s.text(48, 1664, "Your circle. Your journey.", 20, 700, "#FFFFFF")
    s.rect(48, 1694, 140, 46, fill="#FFFFFF", r=12)
    s.text(118, 1723, "Open app", 15, 700, TEXT, "middle")
    s.end()
    s.begin("Footer")
    s.text(24, 1810, "Privacy policy    Delete account", 13, 600, SUB)
    s.text(24, 1840, "(c) SafeCircle", 12, 400, SUB)
    s.end()


@screen("02", "Sign in", "/login")
def _(s):
    s.status_bar()
    s.circle(W / 2, 150, 32, fill=DARK, name="Logo")
    s.text(W / 2, 222, "Your safety circle starts", 24, 800, TEXT, "middle")
    s.para(W / 2, 252, "Only the people you pick can see your trip.", W - 48, 14, anchor="middle")
    y = s.field(24, 300, W - 48, "Email address", "you@example.com")
    y = s.field(24, y + 4, W - 48, "Password", "********")
    s.button(24, y + 20, W - 48, "Sign in")
    s.button(24, y + 84, W - 48, "Need an account? Register", "text")


@screen("03", "Register", "/login (register mode)", h=980)
def _(s):
    s.status_bar()
    s.circle(W / 2, 130, 28, fill=DARK, name="Logo")
    s.text(W / 2, 194, "Your safety circle starts", 24, 800, TEXT, "middle")
    s.para(W / 2, 222, "Only the people you pick can see your trip.", W - 48, 14, anchor="middle")
    y = 250
    for lab, val in [("Full name", "Asha Rao"), ("Phone number", "+91 98xxx xxxxx"), ("Email address", "you@example.com"),
                     ("Password", "********"), ("Confirm password", "********")]:
        y = s.field(24, y, W - 48, lab, val) + 2
    s.begin("Checkbox / 18 or older")
    s.rect(24, y + 6, 22, 22, fill=BG, stroke=DARK, r=5, sw=1.5)
    s.text(58, y + 23, "I am 18 or older", 15, 500)
    s.end()
    s.button(24, y + 48, W - 48, "Create account")
    s.button(24, y + 108, W - 48, "Already have an account? Sign in", "text")


@screen("04", "Verify email", "/login > verify")
def _(s):
    s.status_bar()
    s.icon(24, 120, 48)
    s.text(24, 212, "Check your email", 26, 800)
    s.text(24, 244, "We sent a 6-digit code to", 15, 400, SUB)
    s.text(24, 266, "asha@example.com", 15, 700)
    s.begin("Notice")
    s.rect(24, 290, W - 48, 60, fill=SURFACE, r=12)
    s.para(40, 316, "Codes expire after 10 minutes. Check your spam folder too.", W - 80, 13)
    s.end()
    s.begin("Code input")
    s.text(24, 384, "6-digit code", 13, 600)
    for i in range(6):
        s.rect(24 + i * 57, 394, 48, 60, fill=BG, stroke=MID, r=12, sw=1.5)
    s.end()
    s.button(24, 490, W - 48, "Verify email")
    s.button(24, 552, W - 48, "Send a new code", "secondary")
    s.button(24, 620, W - 48, "Wrong email? Go back", "text")


@screen("05", "PIN setup, step 1", "/home > first trip")
def _(s):
    s.status_bar()
    s.back_header("Your two PINs")
    s.para(24, 136, "Before your first trip, choose two PINs. You only do this once.", W - 48, 14)
    s.begin("Stepper")
    s.rect(24, 172, 166, 6, fill=DARK, r=3)
    s.rect(200, 172, 166, 6, fill=LINE, r=3)
    s.end()
    s.text(24, 216, "Step 1 of 2: Safe PIN", 20, 800)
    s.para(24, 244, "Choose a PIN only you know. You will enter it to end a trip or cancel an SOS.", W - 48, 14)
    y = s.pin_field(24, 300, W - 48, "Safe PIN", 4)
    s.pin_field(24, y + 8, W - 48, "Type it again", 2)
    s.button(24, H - 100, W - 48, "Continue")


@screen("06", "PIN setup, step 2", "/home > first trip")
def _(s):
    s.status_bar()
    s.back_header("Your two PINs")
    s.begin("Stepper")
    s.rect(24, 132, 166, 6, fill=DARK, r=3)
    s.rect(200, 132, 166, 6, fill=DARK, r=3)
    s.end()
    s.text(24, 180, "Step 2 of 2: Duress PIN", 20, 800)
    y = s.para(24, 208, "If someone forces you to end a trip or cancel an SOS, enter this instead. It will look normal, but your circle gets a silent alert.", W - 48, 14)
    s.para(24, y + 6, "This must be different from your safe PIN.", W - 48, 13, TEXT, 600)
    y = s.pin_field(24, y + 30, W - 48, "Duress PIN", 4)
    s.pin_field(24, y + 8, W - 48, "Type it again", 0)
    s.button(24, H - 100, W - 48, "Save my PINs")


# ---------------- Home and trip ----------------
def home_top(s, label):
    s.map(0, 0, W, H, label="Full-screen map")
    s.status_bar()
    s.begin("Search bar")
    s.rect(16, 52, W - 92, 52, fill=BG, stroke=LINE, r=26)
    s.icon(32, 66, 22, True)
    s.text(66, 83, label, 15, 600, SUB)
    s.end()
    s.begin("Alerts button")
    s.circle(W - 42, 78, 26, fill=BG, stroke=LINE)
    s.rect(W - 51, 68, 18, 18, fill="none", stroke=DARK, r=5, sw=1.5)
    s.circle(W - 28, 62, 6, fill=DARK)
    s.end()


@screen("07", "Home", "/home")
def _(s):
    home_top(s, "Where are you going?")
    s.begin("My location button")
    s.circle(W - 40, 370, 24, fill=BG, stroke=LINE)
    s.circle(W - 40, 370, 7, fill="none", stroke=DARK, sw=2)
    s.end()
    s.sheet(410)
    s.text(24, 450, "Hi Asha", 14, 500, SUB)
    s.text(24, 478, "Where to today?", 24, 800)
    s.begin("Quick actions")
    for i, lab in enumerate(["Fake call", "Safe places", "Following"]):
        x = 24 + i * 118
        s.rect(x, 498, 108, 76, fill=SURFACE, r=16)
        s.icon(x + 14, 512, 24)
        s.text(x + 14, 560, lab, 13, 700)
    s.end()
    s.begin("Start trip card")
    s.card(24, 590, W - 48, 140)
    s.image(32, 598, 120, 124, "Route art")
    s.text(166, 626, "Walk home with", 15, 700)
    s.text(166, 646, "your circle", 15, 700)
    s.para(166, 668, "Pick a destination and who follows.", 190, 12)
    s.rect(166, 684, 110, 36, fill=DARK, r=10)
    s.text(221, 707, "Start trip", 13, 700, "#FFFFFF", "middle")
    s.end()
    s.text(W / 2, 752, "Drag up for more: Your circles", 12, 500, SUB, "middle")
    s.bottom_nav("Home")


@screen("08", "Home, trip in progress", "/home (trip open)")
def _(s):
    home_top(s, "Trip in progress. Open it")
    s.sheet(360)
    s.text(24, 400, "Hi Asha", 14, 500, SUB)
    s.text(24, 428, "Your trip is live", 24, 800)
    s.begin("Trip status card")
    s.card(24, 448, W - 48, 250)
    s.tag(44, 468, "En route")
    s.text(44, 524, "Destination", 12, 500, SUB)
    s.text(44, 546, "Central Library", 18, 700)
    s.text(44, 572, "Arrival time is now 7:40 PM", 13, 400, SUB)
    for i, lab in enumerate(["Started", "En route", "Check-in", "Arrived"]):
        x = 52 + i * 92
        s.circle(x, 604, 7, fill=DARK if i < 2 else LINE)
        if i < 3:
            s.line(x + 9, 604, x + 83, 604, DARK if i < 1 else LINE, 3)
        s.text(x, 628, lab, 11, 600, SUB, "middle")
    s.button(44, 642, 180, "Open live trip", h=44)
    s.button(234, 642, 112, "End trip", "secondary", h=44)
    s.end()
    s.bottom_nav("Home")


@screen("09", "Start trip", "/start-trip", h=1400)
def _(s):
    s.status_bar()
    s.app_header()
    s.map(0, 100, W, 230, pin=True, me=True, label="Destination picker")
    s.begin("Map buttons")
    s.rect(W - 128, 280, 112, 36, fill=BG, stroke=LINE, r=18)
    s.text(W - 72, 303, "My location", 12, 700, TEXT, "middle")
    s.end()
    y = s.section(366, "Where are you going?")
    s.begin("Search destination")
    s.rect(24, y + 4, W - 48, 52, fill=BG, stroke=MID, r=12, sw=1.5)
    s.text(44, y + 36, "Library, station, a street or an address", 14, 400, SUB)
    s.end()
    s.begin("Search results")
    s.card(24, y + 64, W - 48, 150)
    yy = y + 64
    for t, sub in [("Central Library", "MG Road, Bengaluru"), ("Central Station", "Platform road"), ("Central Mall", "Residency Road")]:
        yy = s.row(yy, t, sub, None, 36, W - 72, "icon", 50, True)
    s.end()
    y = s.section(y + 260, "When will you get there?")
    y = s.field(24, y, W - 48, "Expected arrival", "7:40 PM", "Travel time plus 10 minutes to spare")
    y = s.section(y + 24, "Share this trip with")
    x = s.chip(24, y + 4, "Family", True)
    x = s.chip(x, y + 4, "Flatmates")
    s.chip(x, y + 4, "Night shift")
    y = s.field(24, y + 52, W - 48, "Buddy (optional, nudged first)", "No buddy")
    s.para(24, y + 8, "If you press SOS, everyone in all your circles is alerted.", W - 48, 13)
    y = s.section(y + 64, "Trip note")
    y = s.field(24, y, W - 48, "Note for your circle", "Taking the 7:10 bus, wearing a blue jacket",
                "Optional. Anything that helps your circle, like the bus you are taking.", h=80)
    s.button(24, y + 20, W - 48, "Start trip")
    s.bottom_nav("Trip")


@screen("10", "Location permission", "Start trip > first time")
def _(s):
    s.status_bar()
    s.app_header()
    s.map(0, 100, W, 230, label="Destination picker")
    y = s.dialog(200, 420, "SafeCircle uses your location during a trip",
                 "Your circle sees where you are only while a trip is running. On the next screen, choose \"While using the app\".")
    s.image(44, y + 4, W - 88, 120, "Permission prompt")
    s.button(44, y + 140, W - 88, "Continue")
    s.button(44, y + 196, W - 88, "Not now", "text", h=40)
    s.end()


@screen("11", "Live trip", "/live-trip")
def _(s):
    s.status_bar()
    s.app_header()
    s.map(0, 100, W, 420, route=True, label="Live route")
    s.begin("Map controls")
    s.rect(W - 60, 116, 44, 88, fill=BG, stroke=LINE, r=12)
    s.text(W - 38, 146, "+", 20, 600, TEXT, "middle")
    s.text(W - 38, 190, "-", 20, 600, TEXT, "middle")
    s.rect(16, 116, 128, 34, fill=BG, stroke=LINE, r=17)
    s.text(80, 138, "Following you", 12, 700, TEXT, "middle")
    s.end()
    s.begin("GPS banner")
    s.rect(16, 448, 100, 36, fill=BG, stroke=LINE, r=18)
    s.circle(36, 466, 5, fill=DARK)
    s.text(50, 471, "GPS on", 13, 600)
    s.end()
    s.sheet(500, "Trip panel")
    s.tag(24, 526, "En route")
    s.text(24, 578, "Central Library", 20, 800)
    s.text(24, 602, "Arrive by 7:40 PM   Shared with: Family", 13, 400, SUB)
    s.para(24, 628, "Keep this page open and your screen on so your circle can follow you.", W - 48, 12)
    s.begin("Share links")
    s.text(24, 680, "Share links", 14, 700)
    s.row(686, "Mom", "Opened 2 min ago", "Copy", lead="av:M", h=56)
    s.end()
    s.bottom_nav("Trip")


@screen("12", "End trip (PIN)", "Live trip > End trip")
def _(s):
    s.status_bar()
    s.app_header()
    s.map(0, 100, W, 420, route=True, label="Live route")
    y = s.dialog(250, 330, "Enter your PIN to end the trip", "This tells your circle that it was you.")
    y = s.pin_field(44, y, W - 88, "Safe PIN", 3)
    s.button(44, y + 10, W - 88, "End trip")
    s.button(44, y + 70, W - 88, "Keep trip", "text", h=40)
    s.end()


@screen("13", "Check-in", "/checkin")
def _(s):
    s.status_bar()
    s.back_header("Safety check-in")
    s.icon(W / 2 - 36, 150, 72, True)
    s.text(W / 2, 270, "Did you get there?", 26, 800, TEXT, "middle")
    s.para(W / 2, 302, "Central Library, expected at 7:40 PM", W - 48, 14, anchor="middle")
    s.button(24, 380, W - 48, "I'm safe", h=64)
    s.button(24, 458, W - 48, "Need more time", "secondary", h=64)
    s.button(24, 536, W - 48, "I need help", "danger", h=64)
    s.para(W / 2, 640, "If you do not answer, your circle is alerted.", W - 48, 13, anchor="middle")


# ---------------- Emergency ----------------
@screen("14", "SOS countdown", "/sos-countdown")
def _(s):
    s.status_bar()
    s.begin("Countdown")
    s.circle(W / 2, 250, 110, fill=BG, stroke=DARK, sw=10)
    s.text(W / 2, 278, "5", 84, 800, TEXT, "middle")
    s.end()
    s.text(W / 2, 410, "Sending SOS to your circle...", 20, 800, TEXT, "middle")
    s.para(W / 2, 440, "Your SOS sends unless you enter your PIN.", W - 48, 14, anchor="middle")
    s.pin_field(24, 480, W - 48, "Enter your PIN to cancel SOS", 0)
    s.button(24, 600, W - 48, "Cancel SOS", "secondary")
    s.button(24, 664, W - 48, "Call 112", "danger")


@screen("15", "SOS sent", "/sos-countdown (sent)")
def _(s):
    s.status_bar()
    s.icon(W / 2 - 40, 120, 80, True)
    s.text(W / 2, 250, "SOS sent", 28, 800, TEXT, "middle")
    s.text(W / 2, 280, "Alerted by email and SMS", 14, 400, SUB, "middle")
    s.begin("Alerted people")
    s.card(24, 310, W - 48, 200)
    y = 310
    for n, r in [("Mom", "Family"), ("Rahul", "Flatmates"), ("Priya", "Night shift")]:
        y = s.row(y, n, r, None, 40, W - 80, "av:" + n[0], 64, n != "Priya")
    s.end()
    s.para(24, 540, "Your live location is shared with them until you cancel.", W - 48, 13)
    s.button(24, 600, W - 48, "Call 112", "danger")
    s.button(24, 664, W - 48, "Back", "text")


@screen("16", "Fake call setup", "Home > Fake call")
def _(s):
    s.status_bar()
    s.back_header("Fake call")
    s.para(24, 136, "Get a realistic incoming call to leave an awkward or unsafe moment.", W - 48, 14)
    y = s.field(24, 170, W - 48, "Caller name", "Mom")
    y = s.section(y + 24, "Delay")
    x = 24
    for i, d in enumerate(["Now", "10 s", "1 min", "5 min"]):
        x = s.chip(x, y + 4, d, i == 1)
    s.para(24, y + 70, "Keep SafeCircle open, or start a trip, so the call can ring.", W - 48, 13)
    s.button(24, H - 100, W - 48, "Start")


@screen("17", "Fake call, incoming", "Fake call > ringing", dark=True)
def _(s):
    s.status_bar(True)
    s.avatar(W / 2, 220, 56, "M")
    s.text(W / 2, 330, "Mom", 32, 700, "#FFFFFF", "middle")
    s.text(W / 2, 362, "Incoming call   Mobile", 15, 400, "#D4D4D8", "middle")
    s.begin("Decline")
    s.circle(100, 680, 36, fill="#71717A")
    s.text(100, 740, "Decline", 14, 500, "#FFFFFF", "middle")
    s.end()
    s.begin("Accept")
    s.circle(W - 100, 680, 36, fill="#FFFFFF")
    s.text(W - 100, 740, "Accept", 14, 500, "#FFFFFF", "middle")
    s.end()


@screen("18", "Fake call, in call", "Fake call > accepted", dark=True)
def _(s):
    s.status_bar(True)
    s.text(W / 2, 150, "Mom", 30, 700, "#FFFFFF", "middle")
    s.text(W / 2, 182, "00:12", 15, 400, "#D4D4D8", "middle")
    s.begin("Caption")
    s.rect(24, 230, W - 48, 90, fill="#52525B", r=16)
    s.para(44, 266, "Hi, where are you right now?", W - 88, 16, "#FFFFFF")
    s.end()
    s.begin("Call controls")
    for i, lab in enumerate(["Mute", "Keypad", "Speaker"]):
        cx = 85 + i * 110
        s.circle(cx, 480, 32, fill="#52525B")
        s.text(cx, 536, lab, 13, 500, "#FFFFFF", "middle")
    s.end()
    s.begin("End call")
    s.circle(W / 2, 680, 36, fill="#71717A")
    s.text(W / 2, 740, "End", 14, 500, "#FFFFFF", "middle")
    s.end()
    s.para(W / 2, 790, "A long press here can send a quiet SOS.", W - 48, 11, "#A1A1AA", anchor="middle")


# ---------------- Circles and following ----------------
@screen("19", "Following", "/following")
def _(s):
    s.status_bar()
    s.app_header()
    s.text(24, 142, "Following", 24, 800)
    y = s.section(184, "On a trip now")
    s.begin("Trip card / Priya")
    s.card(24, y + 4, W - 48, 210)
    s.avatar(60, y + 44, 20, "P")
    s.text(92, y + 40, "Priya", 16, 700)
    s.text(92, y + 60, "To Hostel Block C", 13, 400, SUB)
    s.tag(W - 44, y + 28, "En route", "end")
    s.map(40, y + 82, W - 80, 100, route=True, label="Mini map")
    s.text(40, y + 202, "Open to see the live map", 12, 600, SUB)
    s.end()
    y = s.section(y + 260, "Last 48 hours")
    y = s.row(y + 4, "Rahul", "Arrived safe at Station, 6:10 PM", ">", lead="av:R")
    s.row(y, "Mom", "Not on a trip", ">", lead="av:M")
    s.bottom_nav("Home")


@screen("20", "Circle member trip", "/family/person/:userId")
def _(s):
    s.status_bar()
    s.back_header("Priya", "Call")
    s.map(0, 100, W, 290, route=True, label="Member route")
    s.begin("Status")
    s.tag(24, 410, "En route")
    s.text(24, 462, "Hostel Block C", 20, 800)
    s.text(24, 486, "Expected 8:15 PM   Last seen 1 min ago", 13, 400, SUB)
    s.end()
    s.button(24, 510, 166, "Call Priya", "secondary", h=48)
    s.button(200, 510, 166, "Call 112", "danger", h=48)
    s.begin("Respond")
    s.text(24, 588, "Tell the others", 14, 700)
    x = s.chip(24, 600, "I am on my way")
    s.chip(x, 600, "I am checking on them")
    s.chip(24, 644, "I have reached them")
    s.end()
    s.section(714, "Who is helping")
    s.row(724, "Rahul is on the way", "2 min ago", None, lead="av:R", divider=False)


@screen("21", "Notifications", "/notifications")
def _(s):
    s.status_bar()
    s.back_header("Notifications")
    y = 110
    for t, sub, unread in [
        ("Priya started a trip to Hostel Block C.", "2 min ago", True),
        ("Rahul arrived safely at Station.", "1 h ago", True),
        ("Mom joined Family.", "Yesterday", False),
        ("Asha invited you to Night shift.", "Yesterday", False),
        ("Rahul has not confirmed arrival at Gym.", "2 days ago", False),
    ]:
        y = s.row(y, t, sub, None, lead="dot" if unread else None, h=72)
    s.button(24, H - 100, W - 48, "Open Following", "secondary")


@screen("22", "Circles", "/circle (Circles tab)")
def _(s):
    s.status_bar()
    s.app_header()
    s.text(24, 142, "Circles", 24, 800)
    s.begin("Tabs")
    s.text(100, 186, "Circles", 15, 700, TEXT, "middle")
    s.text(290, 186, "Contacts", 15, 500, SUB, "middle")
    s.line(0, 200, W, 200)
    s.rect(24, 197, 152, 3, fill=DARK)
    s.end()
    s.button(24, 220, 166, "New circle", h=46)
    s.button(200, 220, 166, "Join with code", "secondary", h=46)
    s.begin("Invite")
    s.card(24, 284, W - 48, 106, fill=SURFACE)
    s.text(44, 316, "Asha invited you to Night shift", 15, 700)
    s.button(44, 332, 140, "Accept", h=42)
    s.button(194, 332, 140, "Decline", "secondary", h=42)
    s.end()
    for i, (n, c, m) in enumerate([("Family", "K7P2QX", 4), ("Flatmates", "M3ZT8A", 3)]):
        y = 408 + i * 150
        s.begin(f"Circle card / {n}")
        s.card(24, y, W - 48, 136)
        s.text(44, y + 36, n, 18, 700)
        s.tag(W - 44, y + 20, "Owner", "end")
        s.text(44, y + 62, f"{m} members", 13, 400, SUB)
        for k in range(m):
            s.avatar(56 + k * 26, y + 96, 14, "ABCD"[k])
        s.text(W - 44, y + 102, f"Code {c}   Copy   Share", 12, 700, SUB, "end")
        s.end()
    s.bottom_nav("Circles")


@screen("23", "Contacts", "/circle (Contacts tab)")
def _(s):
    s.status_bar()
    s.app_header()
    s.text(24, 142, "Circles", 24, 800)
    s.begin("Tabs")
    s.text(100, 186, "Circles", 15, 500, SUB, "middle")
    s.text(290, 186, "Contacts", 15, 700, TEXT, "middle")
    s.line(0, 200, W, 200)
    s.rect(214, 197, 152, 3, fill=DARK)
    s.end()
    s.begin("Search")
    s.rect(24, 220, W - 48, 48, fill=SURFACE, r=24)
    s.text(52, 250, "Search by name", 14, 400, SUB)
    s.end()
    y = 284
    for n, c in [("Mom", "Family"), ("Priya", "Night shift"), ("Rahul", "Flatmates, Family"), ("Zoya", "Flatmates")]:
        y = s.row(y, n, c, "Call", lead="av:" + n[0], h=72)
    s.bottom_nav("Circles")


@screen("24", "Circle detail", "/circle/:id", h=1060)
def _(s):
    s.status_bar()
    s.back_header("Circle")
    s.begin("Title row")
    s.text(24, 150, "Family", 24, 800)
    s.text(240, 148, "Rename", 14, 700, TEXT)
    s.tag(W - 24, 132, "Owner", "end")
    s.end()
    s.begin("Join code")
    s.card(24, 176, W - 48, 170, fill=SURFACE)
    s.text(44, 208, "Join code", 14, 700)
    s.para(44, 230, "Anyone with this code joins at once, so share it only with people you trust.", W - 88, 12)
    s.text(44, 296, "K7P2QX", 24, 800)
    s.text(W - 44, 294, "Copy   Share", 14, 700, TEXT, "end")
    s.text(44, 330, "Rotate code", 13, 700, SUB)
    s.end()
    y = s.section(386, "Members")
    for n, r, own in [("Asha (you)", "Owner", True), ("Mom", "Joined 3 Nov", False), ("Rahul", "Joined 5 Nov", False)]:
        y = s.row(y + (4 if n.startswith("Asha") else 0), n, r, None if own else "Remove", lead="av:" + n[0], h=64)
    y = s.section(y + 36, "Add people")
    s.begin("Add people search")
    s.rect(24, y + 4, W - 48, 52, fill=BG, stroke=MID, r=12, sw=1.5)
    s.text(44, y + 36, "Their full name", 14, 400, SUB)
    s.end()
    s.para(24, y + 76, "Type at least 3 letters. They must have a SafeCircle account.", W - 48, 12)
    s.row(y + 104, "Priya Nair", None, "Invite", lead="av:P")
    s.text(24, y + 186, "Get email alerts only (no app)", 14, 700)
    s.button(24, y + 220, W - 48, "Leave circle", "secondary")
    s.button(24, y + 284, W - 48, "Delete circle", "secondary")


@screen("25", "New circle (dialog)", "Circles > New circle")
def _(s):
    s.status_bar()
    s.app_header()
    y = s.dialog(260, 270, "New circle")
    y = s.field(44, y + 4, W - 88, "Circle name", "Family, Flatmates, Night shift")
    s.button(44, y + 30, (W - 100) / 2, "Cancel", "secondary")
    s.button(56 + (W - 100) / 2, y + 30, (W - 100) / 2, "Create")
    s.end()


@screen("26", "Join with code (dialog)", "Circles > Join with code")
def _(s):
    s.status_bar()
    s.app_header()
    y = s.dialog(260, 290, "Join with code", "Ask the circle owner for their 6-letter code.")
    y = s.field(44, y + 4, W - 88, "Circle code", "ABC123")
    s.button(44, y + 30, (W - 100) / 2, "Cancel", "secondary")
    s.button(56 + (W - 100) / 2, y + 30, (W - 100) / 2, "Join")
    s.end()


# ---------------- Places and settings ----------------
@screen("27", "Safe places", "/places")
def _(s):
    s.status_bar()
    s.app_header()
    s.text(24, 142, "Safe places", 24, 800)
    x = s.chip(24, 162, "Police", True)
    x = s.chip(x, 162, "Hospitals")
    s.chip(x, 162, "Open shops")
    s.begin("View toggle")
    s.rect(24, 210, W - 48, 40, fill=SURFACE, r=20)
    s.rect(28, 214, (W - 56) / 2, 32, fill=BG, r=16)
    s.text(24 + (W - 48) / 4, 236, "List view", 13, 700, TEXT, "middle")
    s.text(24 + 3 * (W - 48) / 4, 236, "Map view", 13, 600, SUB, "middle")
    s.end()
    y = 262
    for n, d in [("Cubbon Park Police Station", "0.6 km   Open now"), ("Halasuru Police Station", "1.4 km"),
                 ("Ashok Nagar Police Station", "2.1 km"), ("Women Police Station", "3.0 km")]:
        y = s.row(y, n, d, "Directions", h=76)
    s.bottom_nav("Places")


@screen("28", "Settings", "/settings", h=1180)
def _(s):
    s.status_bar()
    s.back_header("Settings")
    y = s.section(140, "Safety")
    y = s.row(y, "Shake to trigger SOS", "Shake your phone to start an SOS", "toggle", lead=None, h=72)
    s.para(24, y + 22, "The SOS button on screen always works, with or without shake.", W - 48, 12)
    s.button(24, y + 44, W - 48, "Save safety settings", "secondary", h=48)
    y = s.section(y + 132, "Your PINs")
    y = s.row(y, "Safe PIN", "Ends a trip or cancels an SOS.", "Change", lead=None, h=72)
    y = s.row(y, "Duress PIN", "Looks the same, but silently alerts your circle.", "Change", lead=None, h=72)
    y = s.section(y + 40, "Display")
    y = s.row(y, "High contrast mode", None, "toggle", lead=None)
    y = s.section(y + 40, "Learned routes")
    s.para(24, y + 6, "Routes you take often, used to spot an unusual trip.", W - 48, 13)
    y = s.row(y + 22, "Home to Library", "Taken 12 times", None, lead="icon")
    s.button(24, y + 16, W - 48, "Delete learned routes", "secondary", h=48)
    y = s.section(y + 112, "Your data")
    y = s.row(y, "Privacy policy", None, ">", lead=None)
    y = s.row(y, "Delete account", None, ">", lead=None)
    s.button(24, y + 30, W - 48, "Sign out", "secondary")


@screen("29", "Change PIN", "Settings > Change")
def _(s):
    s.status_bar()
    s.back_header("Change safe PIN")
    y = s.pin_field(24, 130, W - 48, "Current safe PIN", 4)
    y = s.pin_field(24, y + 10, W - 48, "New safe PIN", 4)
    y = s.pin_field(24, y + 10, W - 48, "Type it again", 0)
    s.para(24, y + 14, "This must be different from your duress PIN.", W - 48, 13)
    s.button(24, H - 100, W - 48, "Save")


@screen("30", "Privacy policy", "/privacy")
def _(s):
    s.status_bar()
    s.back_header("Privacy policy")
    y = 140
    for heading in ["What we collect", "Who can see your trip", "How long we keep it", "Your choices"]:
        s.text(24, y, heading, 17, 700)
        for k in range(4):
            s.rect(24, y + 18 + k * 20, (W - 48) * (0.95 if k < 3 else 0.6), 9, fill=LINE, r=4)
        y += 140


@screen("31", "Delete account", "/delete-account", h=960)
def _(s):
    s.status_bar()
    s.back_header("Delete account")
    s.text(24, 140, "Deleting your account removes:", 16, 700)
    y = 166
    for b in ["Your account: name, email address, phone number, password and PINs.",
              "All your trips, with their locations, check-ins, SOS events and alerts.",
              "Live trip links and responses you gave on other people's trips.",
              "Notifications to and from you, learned routes and circle invites."]:
        s.circle(30, y - 4, 3, fill=DARK)
        y = s.para(44, y, b, W - 68, 13, TEXT) + 8
    y = s.field(24, y + 8, W - 48, "Email", "you@example.com")
    y = s.field(24, y, W - 48, "Password", "********")
    y = s.field(24, y, W - 48, "Safe PIN", "", "Leave empty only if you never set a PIN.")
    s.button(24, y + 24, W - 48, "Delete my account", "danger")
    s.button(24, y + 88, W - 48, "Back", "text")


@screen("32", "Update required", "/update")
def _(s):
    s.status_bar()
    s.icon(W / 2 - 40, 240, 80)
    s.text(W / 2, 380, "Update SafeCircle", 26, 800, TEXT, "middle")
    s.para(W / 2, 412, "This version is too old to keep you safe. Install the latest version to continue.", W - 64, 14, anchor="middle")
    s.button(24, H - 120, W - 48, "Open Play Store")


# --------------------------------------------------------------------------------------------
GROUPS = [
    ("Onboarding", ["01", "02", "03", "04", "05", "06"]),
    ("Home and trip", ["07", "08", "09", "10", "11", "12", "13"]),
    ("Emergency", ["14", "15", "16", "17", "18"]),
    ("Circles and following", ["19", "20", "21", "22", "23", "24", "25", "26"]),
    ("Places and settings", ["27", "28", "29", "30", "31", "32"]),
]


def frame_svg(s):
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{s.h}" viewBox="0 0 {W} {s.h}">\n'
        f'<g id="{esc(s.num + " " + s.name)}">\n{s.svg()}\n</g>\n</svg>\n'
    )


def slug(s):
    return "".join(c if c.isalnum() else "-" for c in s.name.lower()).strip("-").replace("--", "-")


def main(out):
    os.makedirs(os.path.join(out, "screens"), exist_ok=True)
    by = {s.num: s for s in SCREENS}
    for s in SCREENS:
        with open(os.path.join(out, "screens", f"{s.num}-{slug(s)}.svg"), "w", encoding="utf-8") as f:
            f.write(frame_svg(s))

    gap, pad, title_h = 80, 120, 150
    cols = max(len(ids) for _, ids in GROUPS)
    bw = pad * 2 + cols * W + (cols - 1) * gap
    parts, y = [], pad + 140
    parts.append(f'<text x="{pad}" y="{pad + 40}" font-family="{FONT}" font-size="56" font-weight="800" fill="{TEXT}">SafeCircle mobile wireframes</text>')
    parts.append(f'<text x="{pad}" y="{pad + 86}" font-family="{FONT}" font-size="24" fill="{SUB}">{len(SCREENS)} screens, 390 x 844 (iPhone 14). Grayscale on purpose: apply the palette in Figma. Coral stays SOS only.</text>')
    for gname, ids in GROUPS:
        parts.append(f'<g id="{esc(gname)}">')
        parts.append(f'<text x="{pad}" y="{y + 50}" font-family="{FONT}" font-size="40" font-weight="800" fill="{TEXT}">{esc(gname)}</text>')
        rowh = max(by[i].h for i in ids)
        for k, i in enumerate(ids):
            s = by[i]
            x = pad + k * (W + gap)
            fy = y + title_h
            parts.append(f'<text x="{x}" y="{fy - 44}" font-family="{FONT}" font-size="22" font-weight="700" fill="{TEXT}">{esc(s.num + "  " + s.name)}</text>')
            parts.append(f'<text x="{x}" y="{fy - 16}" font-family="{FONT}" font-size="16" fill="{SUB}">{esc(s.route)}</text>')
            parts.append(f'<g id="{esc(s.num + " " + s.name)}" transform="translate({x} {fy})">')
            parts.append(f'<clipPath id="frame{s.num}"><rect x="0" y="0" width="{W}" height="{s.h}" rx="28"/></clipPath>')
            parts.append(f'<g clip-path="url(#frame{s.num})">{s.svg()}</g>')
            parts.append(f'<rect x="0" y="0" width="{W}" height="{s.h}" rx="28" fill="none" stroke="{MID}" stroke-width="2"/>')
            parts.append("</g>")
        parts.append("</g>")
        y += title_h + rowh + 160
    bh = y + pad
    board = (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{bw}" height="{bh}" viewBox="0 0 {bw} {bh}">\n'
        f'<rect width="{bw}" height="{bh}" fill="#FAFAFA"/>\n' + "\n".join(parts) + "\n</svg>\n"
    )
    with open(os.path.join(out, "safecircle-wireframes-board.svg"), "w", encoding="utf-8") as f:
        f.write(board)
    print(f"{len(SCREENS)} screens, board {bw}x{bh}")


if __name__ == "__main__":
    main(sys.argv[1])
