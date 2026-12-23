"""Avalanche for Windows and Linux (X11). pip install PySide6 python-xlib"""
import math, os, random, sys, time
WIN = sys.platform == "win32"
if not WIN:  # XWayland allows window positioning and always-on-top
    os.environ.setdefault("QT_QPA_PLATFORM", "xcb")
from PySide6.QtCore import Qt, QTimer, QRectF, QPointF
from PySide6.QtGui import QColor, QPainter, QIcon, QPixmap, QPolygonF, QPen, QGuiApplication, QCursor
from PySide6.QtWidgets import (QApplication, QWidget, QVBoxLayout, QHBoxLayout, QPushButton, QSlider,
                               QLabel, QCheckBox, QSystemTrayIcon)

MODES = ["❄️ Snow", "🌧 Rain", "🍂 Autumn", "🌸 Sakura", "🎆 New Year"]
COLORS = ["#ffffff", "#8db8ff", "#d96a1b", "#ffb3d1", "#ffffff"]
FESTIVE = ["#ff4040", "#ffcc33", "#4dd966", "#4d99ff", "#ff73d9"]
S = dict(mode=0, amount=400, buildup=2.5, lights=False, tree=True, paused=False)
STEP = 4


class Desktop:
    """Window rectangles (front to back) and the Control+Shift+Tab hotkey."""
    def __init__(self):
        self.x = None
        if not WIN:
            try:
                from Xlib import display, X, XK
                self.x, self.X = display.Display(), X
                self.keys = [self.x.keysym_to_keycode(XK.string_to_keysym(k)) for k in ("Control_L", "Shift_L", "Tab")]
            except Exception as e:
                print("No X11 window list:", e)

    def windows(self, own):
        out = []
        if WIN:
            import ctypes
            from ctypes import wintypes
            u, dwm = ctypes.windll.user32, ctypes.windll.dwmapi
            scale = QGuiApplication.primaryScreen().devicePixelRatio()
            def visit(h, _):
                cloaked, r = ctypes.c_int(0), wintypes.RECT()
                dwm.DwmGetWindowAttribute(wintypes.HWND(h), 14, ctypes.byref(cloaked), 4)
                if u.IsWindowVisible(h) and not u.IsIconic(h) and not cloaked.value and u.GetWindowTextLengthW(h) and h not in own:
                    dwm.DwmGetWindowAttribute(wintypes.HWND(h), 9, ctypes.byref(r), ctypes.sizeof(r))
                    if r.right - r.left > 120:
                        out.append((h, QRectF(r.left / scale, r.top / scale, (r.right - r.left) / scale, (r.bottom - r.top) / scale)))
                return True
            proc = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)(visit)
            u.EnumWindows(proc, 0)
        elif self.x:
            try:
                root = self.x.screen().root
                ids = root.get_full_property(self.x.intern_atom("_NET_CLIENT_LIST_STACKING"), self.X.AnyPropertyType)
                for i in reversed(list(ids.value) if ids else []):
                    w = self.x.create_resource_object("window", i)
                    if i in own or w.get_attributes().map_state != self.X.IsViewable:
                        continue
                    g, p = w.get_geometry(), root.translate_coords(w, 0, 0)
                    scale = QGuiApplication.primaryScreen().devicePixelRatio()
                    if g.width > 120:
                        out.append((i, QRectF(p.x / scale, p.y / scale, g.width / scale, g.height / scale)))
            except Exception:
                pass  # a window closed while we were reading it
        return out

    def hotkey(self):
        if WIN:
            import ctypes
            return all(ctypes.windll.user32.GetAsyncKeyState(k) & 0x8000 for k in (0x11, 0x10, 0x09))
        if self.x:
            m = self.x.query_keymap()
            return all(m[k // 8] & (1 << (k % 8)) for k in self.keys)
        return False


class Overlay(QWidget):
    def __init__(self, screen):
        super().__init__(None, Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool
                         | Qt.WindowTransparentForInput | Qt.X11BypassWindowManagerHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.area = screen.availableGeometry()
        self.setGeometry(self.area)
        self.flakes, self.sparks, self.piles, self.wins, self.sweep, self.t = [], [], {}, [], None, 0
        self.show()

    def ledges(self):
        """(key, left, right, y, depth), all in overlay coordinates."""
        ox, oy, W, H = self.area.x(), self.area.y(), self.width(), self.height()
        out = [(h, r.left() - ox, r.right() - ox, r.top() - oy, n)
               for n, (h, r) in enumerate(self.wins) if r.top() - oy > 8]
        return out + [("floor", 0, W, H, 0)]

    def covered(self, x, y, depth=None):
        p = QPointF(x + self.area.x(), y + self.area.y())
        return any(r.contains(p) for _, r in self.wins[:depth])

    def tick(self):
        W, H, mode = self.width(), self.height(), S["mode"]
        self.t += 1
        want = 0 if mode == 4 else S["amount"] // (4 if mode > 1 else 1)
        while len(self.flakes) < want:
            self.flakes.append([random.uniform(0, W), random.uniform(-H, 0), random.uniform(1.2, 2.8), random.random() * 6])
        del self.flakes[want:]
        ledges = self.ledges()
        for f in self.flakes:
            old = f[1]
            f[1] += f[2] * [1.4, 12, 1.1, 0.9, 0][mode]
            f[3] += 0.05
            f[0] = (f[0] + math.sin(f[3]) * [0.6, 0, 1.8, 1.5, 0][mode]) % W
            landed = f[1] > H
            if mode != 1 and self.sweep is None:
                for key, left, right, y, depth in ledges:
                    if not left <= f[0] < right:
                        continue
                    n = int((right - left) / STEP) + 1
                    pile = self.piles.setdefault(key, [0.0] * n)
                    if len(pile) != n:
                        pile[:] = (pile + [0.0] * n)[:n]
                    c = int((f[0] - left) / STEP)
                    top = y - pile[c]
                    if (old <= top or key == "floor") and f[1] >= top and not self.covered(f[0], y - 1, depth):
                        for k in range(max(0, c - 3), min(n, c + 4)):
                            cap = y if key == "floor" else min(y, min(k, n - 1 - k) * 12 + 6)
                            pile[k] = min(cap, pile[k] + f[2] * 0.25 * S["buildup"] * (1 - abs(k - c) / 4))
                        landed = True
                        break
            if landed:
                f[0], f[1] = random.uniform(0, W), -5
        live = {l[0] for l in ledges}
        for key in [k for k in self.piles if k not in live]:
            del self.piles[key]
        if self.sweep is not None:
            self.sweep += W / 150
            for key, left, *_ in ledges:
                pile = self.piles.get(key, [])
                for c in range(len(pile)):
                    if left + c * STEP < self.sweep:
                        pile[c] = 0
            if self.sweep > W + 150:
                self.sweep, self.piles = None, {}
        if mode == 4 and random.random() < 0.04:
            x, y, col = random.uniform(100, W - 100), random.uniform(80, H * 0.5), random.choice(FESTIVE)
            for _ in range(90):
                a, v = random.random() * 6.283, 7 * math.sqrt(random.random())
                self.sparks.append([x, y, math.cos(a) * v, math.sin(a) * v, random.randint(20, 45), col])
        for s in self.sparks:
            s[0] += s[2]; s[1] += s[3]; s[2] *= 0.95; s[3] = s[3] * 0.95 + 0.12; s[4] -= 1
        self.sparks = [s for s in self.sparks if s[4] > 0]
        self.update()

    def paintEvent(self, _):
        p = QPainter(self)
        p.setRenderHint(QPainter.Antialiasing)
        p.setPen(Qt.NoPen)
        mode, W, H = S["mode"], self.width(), self.height()
        p.setBrush(QColor(COLORS[mode]))
        for key, left, right, y, depth in self.ledges():
            run = []
            for c, h in enumerate(self.piles.get(key, []) + [0]):
                x = left + c * STEP
                if h > 0.5 and not self.covered(x, y - 1, depth):
                    run.append(QPointF(x, y - h))
                elif run:
                    p.drawPolygon(QPolygonF([QPointF(run[0].x(), y)] + run + [QPointF(run[-1].x(), y)]))
                    run = []
        for x, y, r, phase in self.flakes:
            if self.covered(x, y):
                continue
            if mode == 1:
                p.setPen(QPen(QColor(COLORS[1]), 1.3)); p.drawLine(QPointF(x, y), QPointF(x, y + r * 7)); p.setPen(Qt.NoPen)
            elif mode == 0:
                p.drawEllipse(QPointF(x, y), r, r)
            else:
                p.save(); p.translate(x, y); p.rotate(math.sin(phase) * 70)
                k = 4 if mode == 2 else 2.6
                p.drawEllipse(QPointF(0, 0), r * k, r * k * 0.5 * (0.3 + abs(math.cos(phase))))
                p.restore()
        for x, y, vx, vy, life, col in self.sparks:
            if not self.covered(x, y):
                c = QColor(col); c.setAlpha(min(255, life * 9))
                p.setPen(QPen(c, 3, Qt.SolidLine, Qt.RoundCap)); p.drawLine(QPointF(x, y), QPointF(x - vx * 3, y - vy * 3))
        p.setPen(Qt.NoPen)
        if S["tree"] and not self.covered(70, H - 60):
            p.setBrush(QColor("#6b3f1f")); p.drawRect(QRectF(62, H - 30, 16, 30))
            for n, w in enumerate((68, 52, 36)):
                low = H - 24 - n * 36
                p.setBrush(QColor("#10603a")); p.drawPolygon(QPolygonF([QPointF(70 - w, low), QPointF(70 + w, low), QPointF(70, low - 60)]))
                for k in range(3):
                    p.setBrush(QColor(FESTIVE[(n + k + self.t // 20) % 5])); p.drawEllipse(QPointF(70 + (k - 1) * w * 0.45, low - 9), 4, 4)
        if S["lights"]:
            for n, x in enumerate(range(16, W, 34)):
                y = 4 + 18 * math.sin((x % 170) / 170 * math.pi)
                if self.covered(x, y):
                    continue
                c = QColor(FESTIVE[n % 5]); glow = QColor(c); glow.setAlpha(int(70 + 40 * math.sin(self.t / 9 + n * 2)))
                p.setBrush(glow); p.drawEllipse(QPointF(x, y + 10), 14, 14)
                p.setBrush(c); p.drawEllipse(QPointF(x, y + 10), 5, 8)
        if self.sweep is not None:
            x = self.sweep
            p.setBrush(QColor("#ffad1f")); p.drawRoundedRect(QRectF(x - 130, H - 55, 110, 34), 6, 6)
            p.drawRoundedRect(QRectF(x - 90, H - 90, 50, 44), 6, 6)
            p.setBrush(QColor("#bfe0ff")); p.drawRect(QRectF(x - 80, H - 84, 32, 20))
            p.setBrush(QColor("#222228")); p.drawEllipse(QPointF(x - 108, H - 20), 20, 20); p.drawEllipse(QPointF(x - 46, H - 20), 20, 20)
            p.setBrush(QColor("#c0c8d4")); p.drawPolygon(QPolygonF([QPointF(x - 14, H), QPointF(x + 18, H), QPointF(x + 4, H - 66), QPointF(x - 8, H - 60)]))


class Snowball(QWidget):
    """Each ball is its own tiny window, so it can be dragged and thrown."""
    balls = []

    def __init__(self):
        super().__init__(None, Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.Tool | Qt.X11BypassWindowManagerHint)
        self.setAttribute(Qt.WA_TranslucentBackground)
        self.r, self.vx, self.vy, self.grab, self.face = random.randint(22, 40), 0.0, 0.0, False, False
        area = QGuiApplication.primaryScreen().availableGeometry()
        self.fx, self.fy = float(random.randint(area.x() + 100, area.right() - 200)), float(area.y() + 80)
        self.resize(self.r * 4, self.r * 4)
        self.place()
        self.show()
        Snowball.balls.append(self)

    def place(self):  # fx, fy is the centre of the ball
        self.move(int(self.fx - self.r * 2), int(self.fy - self.r * 2))

    def mousePressEvent(self, e):
        if e.button() == Qt.RightButton:
            Snowball.balls.remove(self); self.close(); return
        self.grab, self.last = True, QCursor.pos()

    def mouseReleaseEvent(self, _):
        self.grab = False

    def tick(self):
        area = QGuiApplication.primaryScreen().availableGeometry()
        if self.grab:
            now = QCursor.pos()
            self.vx, self.vy = (now.x() - self.last.x()) * 0.8, (now.y() - self.last.y()) * 0.8
            self.fx += now.x() - self.last.x(); self.fy += now.y() - self.last.y()
            self.last = now
        else:
            old = self.fy
            self.vy += 1.2; self.fx += self.vx; self.fy += self.vy; self.vx *= 0.97
            floor = area.bottom() - self.r
            for o in Snowball.balls:
                if o is not self and abs(o.fx - self.fx) < o.r * 0.8 and old < o.fy:
                    floor = min(floor, o.fy - o.r * 0.85 - self.r)
            if self.fy >= floor:
                self.fy, self.vy, self.vx = floor, 0, self.vx * 0.6
            if not area.x() + self.r < self.fx < area.right() - self.r:
                self.fx = min(max(self.fx, area.x() + self.r), area.right() - self.r); self.vx *= -0.4
        under = any(o is not self and abs(o.fx - self.fx) < o.r and 0 < o.fy - self.fy < (o.r + self.r) for o in Snowball.balls)
        over = any(o is not self and abs(o.fx - self.fx) < self.r and 0 < self.fy - o.fy < (o.r + self.r) for o in Snowball.balls)
        self.face = under and not over  # the top ball of a stack becomes a snowman's head
        self.place(); self.update()

    def paintEvent(self, _):
        p = QPainter(self); p.setRenderHint(QPainter.Antialiasing); p.setPen(QPen(QColor("#a9bedb"), 2))
        r, c = self.r, self.r * 2
        p.setBrush(QColor("#f8fbff")); p.drawEllipse(QPointF(c, c), r - 1, r - 1)
        if self.face:
            p.setPen(Qt.NoPen); p.setBrush(QColor("#222"))
            for side in (-1, 1):
                p.drawEllipse(QPointF(c + side * r * 0.32, c - r * 0.2), r * 0.1, r * 0.1)
            p.setBrush(QColor("#f28c28")); p.drawPolygon(QPolygonF([QPointF(c, c), QPointF(c + r * 0.8, c + r * 0.12), QPointF(c, c + r * 0.22)]))
            p.setBrush(QColor("#c4314b")); p.drawRoundedRect(QRectF(c - r * 0.75, c + r * 0.6, r * 1.5, r * 0.28), 4, 4)
            p.setBrush(QColor("#262b3d")); p.drawRect(QRectF(c - r * 0.8, c - r * 0.95, r * 1.6, r * 0.18)); p.drawRect(QRectF(c - r * 0.5, c - r * 1.7, r, r * 0.8))


def icon():
    pm = QPixmap(128, 128); pm.fill(Qt.transparent)
    p = QPainter(pm); p.setRenderHint(QPainter.Antialiasing); p.setPen(Qt.NoPen)
    p.setBrush(QColor("#1b2450")); p.drawRoundedRect(0, 0, 128, 128, 28, 28)
    p.setBrush(QColor("#dbe8ff")); p.drawPolygon(QPolygonF([QPointF(10, 108), QPointF(64, 28), QPointF(118, 108)])); p.end()
    return QIcon(pm)


def main():
    app = QApplication(sys.argv)
    app.setQuitOnLastWindowClosed(False)
    app.setWindowIcon(icon())
    desk = Desktop()
    overlays = [Overlay(s) for s in app.screens()]

    panel = QWidget(); panel.setWindowTitle("Avalanche")
    panel.setStyleSheet("QWidget{background:#171f45;color:#fff;font-size:14px}"
                        "QPushButton{background:#2c3668;border-radius:10px;padding:10px}"
                        "QPushButton:checked,QPushButton:pressed{background:#d9772b}")
    box = QVBoxLayout(panel)
    title = QLabel("AVALANCHE"); title.setAlignment(Qt.AlignCenter); title.setStyleSheet("font-size:28px;font-weight:800")
    box.addWidget(title)
    row, buttons = QHBoxLayout(), []
    def pick(i):
        S["mode"] = i
        for n, b in enumerate(buttons):
            b.setChecked(n == i)
        for o in overlays:
            o.flakes, o.piles, o.sparks = [], {}, []
    for i, name in enumerate(MODES):
        b = QPushButton(name); b.setCheckable(True); b.clicked.connect(lambda _, i=i: pick(i)); row.addWidget(b); buttons.append(b)
    box.addLayout(row); pick(0)
    for key, text, low, high, scale in (("amount", "Amount", 50, 1000, 1), ("buildup", "Buildup", 1, 40, 2)):
        line, sl = QHBoxLayout(), QSlider(Qt.Horizontal)
        sl.setRange(low, high); sl.setValue(int(S[key] * scale))
        sl.valueChanged.connect(lambda v, k=key, s=scale: S.update({k: v // s if s == 1 else v / s}))
        line.addWidget(QLabel(text)); line.addWidget(sl); box.addLayout(line)
    for key, text in (("tree", "🎄 Christmas tree"), ("lights", "💡 Christmas lights")):
        c = QCheckBox(text); c.setChecked(S[key]); c.toggled.connect(lambda on, k=key: S.update({k: on})); box.addWidget(c)

    def sweep():
        for o in overlays:
            o.sweep = 0 if o.sweep is None else o.sweep
    def clear_balls():
        for b in Snowball.balls:
            b.close()
        Snowball.balls.clear()
    actions = QHBoxLayout()
    for text, fn in (("⛄ Snowball", Snowball), ("🚜 Plow", sweep), ("Clear balls", clear_balls),
                     ("⏯ Pause", lambda: S.update(paused=not S["paused"])), ("Quit", app.quit)):
        b = QPushButton(text); b.clicked.connect(lambda _, f=fn: f()); actions.addWidget(b)
    box.addLayout(actions)

    def show():
        panel.show(); panel.raise_(); panel.activateWindow()
    tray = QSystemTrayIcon(icon(), app); tray.setToolTip("Avalanche")
    tray.activated.connect(lambda _: show()); tray.show()
    panel.closeEvent = lambda e: (None if QSystemTrayIcon.isSystemTrayAvailable() else app.quit())
    show()

    state = {"n": 0, "down": False}
    def tick():
        down = desk.hotkey()
        if down and not state["down"]:
            sweep()
        state["down"] = down
        if S["paused"]:
            return
        if state["n"] % 6 == 0:
            own = {int(w.winId()) for w in overlays + Snowball.balls}
            wins = desk.windows(own)
            for o in overlays:
                o.wins = wins
        state["n"] += 1
        for o in overlays:
            o.tick()
        for b in list(Snowball.balls):
            b.tick()
    timer = QTimer(); timer.timeout.connect(tick); timer.start(33)

    if "--selftest" in sys.argv:  # used to check a build starts and runs
        def check():
            for i in range(len(MODES)):
                pick(i)
                for _ in range(60):
                    tick()
                    for o in overlays:
                        o.grab()
            pick(0); Snowball(); Snowball(); sweep(); S.update(lights=True)
            for _ in range(200):
                tick()
            for o in overlays:
                o.grab()
            panel.grab().save("selftest.png")
            print("selftest ok"); app.quit()
        QTimer.singleShot(200, check)
    sys.exit(app.exec())


if __name__ == "__main__":
    main()
