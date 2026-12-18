#!/usr/bin/env python3
"""Scan one Mass livestream: every cut, which camera angle was up, what the slides
said, and which part of the Mass each stretch belongs to.

  python scan_mass.py frames SOURCE [-c parish.json]          contact sheets, to check the overlay box
  python scan_mass.py scan   SOURCE  -c parish.json [-o DIR]  rundown.md, shots.csv, timeline.csv, cameras.jpg

SOURCE is a YouTube URL or a video file. One frame per second is sampled, so every
time is to the second. See README.md.
"""
import argparse, csv, hashlib, json, re, shutil, subprocess, sys
from collections import Counter
from pathlib import Path

import cv2
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import liturgy  # noqa: E402

W, H = 640, 360          # sampled frame size
TW, TH = 64, 36          # thumbnail for cut detection and grouping
GRID = (9, 16)           # cells over the thumbnail (rows, cols), 4x4 px each = 40x40 px of the frame

# Measured on St. Mary of the Hills, 2026-11-22 (see README "How it decides"):
CUT = 0.55               # share of cells that change between seconds at a cut (cuts: >= 0.77)
CELL_DELTA = 10.0        # Lab colour distance at which one cell counts as changed
STILL = 0.001            # share of pixels that change between seconds: graphics 0.000, a camera on an
                         # empty sanctuary 0.003 (sensor noise), live shots 0.07-0.21
SIDEBAR_MATCH = 0.85     # share of sidebar pixels that must match the learned lyrics sidebar
PAGE_CHANGE = 2.0        # mean grey change on the slide area that means a new page
SAME_ANGLE = 0.80        # similarity at which two shots are the same camera angle
SAME_WALLS = 15          # matching background points that make two groups the same angle (different
                         # cameras: <= 8; same camera, different people: 22-200)
MIN_SHOT = 2             # shorter runs are fades and fold into the next shot
EMPTY_WINDOW = 6.0       # grey spread below which the camera window is blank


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def stamp(sec):
    return f"{sec // 3600}:{sec % 3600 // 60:02d}:{sec % 60:02d}"


def length(sec):
    return f"{sec // 60}:{sec % 60:02d}"


def seconds(text):
    total = 0
    for part in str(text).split(":"):
        total = total * 60 + int(part)
    return total


# ---------------------------------------------------------------- input
def ffmpeg():
    exe = shutil.which("ffmpeg")
    if exe:
        return exe
    try:
        import imageio_ffmpeg
        return imageio_ffmpeg.get_ffmpeg_exe()
    except ImportError:
        sys.exit("ffmpeg not found: put it on PATH or pip install imageio-ffmpeg")


def prepare(src, root):
    """Download if needed, sample one frame a second. Cached per source under root."""
    d = Path(root) / hashlib.sha1(src.encode()).hexdigest()[:12]
    d.mkdir(parents=True, exist_ok=True)
    if src.startswith(("http://", "https://")):
        found = [p for p in d.glob("video.*") if p.suffix not in (".part", ".ytdl")]
        if not found:
            subprocess.run([sys.executable, "-m", "yt_dlp", "--no-playlist",
                            "-f", "bv*[height<=720]/b[height<=720]",
                            "-o", str(d / "video.%(ext)s"), src], check=True)
            found = [p for p in d.glob("video.*") if p.suffix not in (".part", ".ytdl")]
        video = found[0]
        if not (d / "title.txt").exists():
            r = subprocess.run([sys.executable, "-m", "yt_dlp", "--no-playlist", "--skip-download",
                                "--print", "%(title)s", src], capture_output=True, text=True)
            if r.returncode == 0 and r.stdout.strip():
                (d / "title.txt").write_text(r.stdout.strip().splitlines()[-1], encoding="utf-8")
    else:
        video = Path(src)
        if not video.exists():
            sys.exit(f"No such file: {src}")
    frames = d / "frames"
    if not frames.exists():
        tmp = d / "frames.tmp"
        shutil.rmtree(tmp, ignore_errors=True)
        tmp.mkdir()
        subprocess.run([ffmpeg(), "-v", "error", "-i", str(video), "-an",
                        "-vf", f"fps=1,scale={W}:{H}", "-q:v", "2",
                        str(tmp / "%06d.jpg")], check=True)
        tmp.rename(frames)
    paths = sorted(frames.glob("*.jpg"))
    if not paths:
        sys.exit("No frames extracted.")
    title_file = d / "title.txt"
    title = title_file.read_text(encoding="utf-8") if title_file.exists() else video.name
    return d, paths, video, title


# ---------------------------------------------------------------- overlay
class Overlay:
    """The lyrics layout: a sidebar down the left with a live camera window in it."""

    def __init__(self, cfg):
        o = cfg.get("overlay") or {}
        self.sidebar = float(o.get("sidebar_width", 0))
        self.box = None
        if o.get("window"):
            x, y, w, h = o["window"]
            self.box = (int(x * W), int(y * H), int(w * W), int(h * H))

    def window_cells(self):
        keep = np.ones(GRID, bool)
        if self.box:
            x, y, w, h = self.box
            ch, cw = H / GRID[0], W / GRID[1]
            for r in range(GRID[0]):
                for c in range(GRID[1]):
                    if r * ch < y + h and (r + 1) * ch > y and c * cw < x + w and (c + 1) * cw > x:
                        keep[r, c] = False
        return keep

    def window_pixels(self, w, h):
        """Bool mask, True outside the window, at a w x h scale of the frame."""
        keep = np.ones((h, w), bool)
        if self.box:
            x, y, bw, bh = self.box
            sx, sy = w / W, h / H
            keep[int(y * sy):int(np.ceil((y + bh) * sy)), int(x * sx):int(np.ceil((x + bw) * sx))] = False
        return keep


def window_present(img, box, edge_frac=0.6):
    """The camera window has a hard straight edge along at least 3 of its sides."""
    x, y, w, h = box
    a = img.astype(np.int16)
    sides = []
    for pos, limit, vertical in ((x, W, True), (x + w, W, True), (y, H, False), (y + h, H, False)):
        if pos < 3 or pos > limit - 3:
            continue
        if vertical:
            diff = np.abs(a[y:y + h, pos + 2] - a[y:y + h, pos - 3]).max(axis=1)
        else:
            diff = np.abs(a[pos + 2, x:x + w] - a[pos - 3, x:x + w]).max(axis=1)
        sides.append((diff > 20).mean() >= edge_frac)
    return sum(sides) >= min(3, len(sides))


# ---------------------------------------------------------------- per-frame pass
def extract(paths, ov):
    n = len(paths)
    f = {"thumb": np.zeros((n, TH, TW, 3), np.uint8),
         "window": np.zeros((n, TH, TW, 3), np.uint8),
         "has_window": np.zeros(n, bool),
         "grey": np.zeros((n, 72, 128), np.uint8),
         "side": None}
    sw = int(W * ov.sidebar)
    if sw:
        f["side"] = np.zeros((n, H // 4, sw // 4, 3), np.uint8)
    for i, p in enumerate(paths):
        img = cv2.imread(str(p))
        f["thumb"][i] = cv2.resize(img, (TW, TH), interpolation=cv2.INTER_AREA)
        f["grey"][i] = cv2.resize(cv2.cvtColor(img, cv2.COLOR_BGR2GRAY), (128, 72), interpolation=cv2.INTER_AREA)
        if ov.box:
            x, y, w, h = ov.box
            f["has_window"][i] = window_present(img, ov.box)
            f["window"][i] = cv2.resize(img[y + 3:y + h - 3, x + 3:x + w - 3], (TW, TH), interpolation=cv2.INTER_AREA)
        if sw:
            f["side"][i] = cv2.resize(img[:, :sw], (sw // 4, H // 4), interpolation=cv2.INTER_AREA)
        if i % 600 == 0:
            log(f"  read {stamp(i)}")
    return f


def lyrics_layout(f, ov):
    """True where the frame shows the lyrics sidebar. The sidebar's look is learned
    from frames that show the camera window, so no reference frame is needed."""
    n = len(f["thumb"])
    side = f["side"]
    if side is None or f["has_window"].sum() < 10:
        return np.zeros(n, bool)
    sh, sw = side.shape[1:3]
    valid = ov.window_pixels(W // 4, H // 4)[:sh, :sw]     # the strip is the frame's left edge at 1/4 scale
    # one pixel of slack round the window, so its border does not count
    valid = cv2.erode(valid.astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool)
    template = cv2.GaussianBlur(np.median(side[f["has_window"]], axis=0).astype(np.uint8), (3, 3), 0)
    out = np.zeros(n, bool)
    for i in range(n):
        diff = cv2.absdiff(cv2.GaussianBlur(side[i], (3, 3), 0), template).max(axis=2)
        out[i] = (diff[valid] < 30).mean() >= SIDEBAR_MATCH
    return out


def cell_means(thumbs):
    lab = np.stack([cv2.cvtColor(t, cv2.COLOR_BGR2LAB) for t in thumbs]).astype(np.float32)
    r, c = GRID
    return lab.reshape(len(lab), r, TH // r, c, TW // c, 3).mean(axis=(2, 4))


def changed(ca, cb, keep):
    return float((np.linalg.norm(ca - cb, axis=-1) > CELL_DELTA)[keep].mean())


# ---------------------------------------------------------------- segments
def runs(idx, brk):
    """Contiguous runs of idx, starting a new run at every break or gap."""
    segs, prev = [], None
    for i in idx:
        if prev is None or i != prev + 1 or brk[i]:
            segs.append([i, i])
        else:
            segs[-1][1] = i
        prev = i
    return segs


def absorb(segs):
    """Runs shorter than MIN_SHOT are fades: fold them into the shot that follows,
    so the cut is dated to the first second that left the old shot."""
    out, carry = [], None
    for a, b in segs:
        short = b - a + 1 < MIN_SHOT
        if carry and carry[1] + 1 == a:
            a = carry[0]
        elif carry:
            out.append(carry)
        carry = None
        if short:
            carry = [a, b]
        else:
            out.append([a, b])
    if carry:
        if out and out[-1][1] + 1 == carry[0]:
            out[-1][1] = carry[1]
        else:
            out.append(carry)
    return out


def merge(segs, same):
    out = []
    for s in segs:
        if out and out[-1]["b"] + 1 == s["a"] and same(out[-1], s):
            out[-1]["b"] = s["b"]
        else:
            out.append(s)
    return out


# ---------------------------------------------------------------- camera angles
def features(img):
    g = cv2.resize(cv2.cvtColor(img, cv2.COLOR_BGR2GRAY), (32, 18), interpolation=cv2.INTER_AREA)
    g = g.astype(np.float32).ravel()
    g -= g.mean()
    g /= np.linalg.norm(g) + 1e-6
    hsv = cv2.cvtColor(img, cv2.COLOR_BGR2HSV)
    hists = []
    for r in range(3):
        for c in range(3):
            cell = hsv[r * TH // 3:(r + 1) * TH // 3, c * TW // 3:(c + 1) * TW // 3]
            h = cv2.calcHist([cell], [0, 1], None, [8, 4], [0, 180, 0, 256]).ravel()
            hists.append(h / (h.sum() + 1e-6))
    return g, np.stack(hists)


def similarity(fa, fb):
    """0..1: half layout (correlation of the grey image), half colour (3x3 histograms)."""
    structure = max(0.0, float(fa[0] @ fb[0]))
    colour = float(np.sqrt(fa[1] * fb[1]).sum(axis=1).mean())
    return 0.5 * structure + 0.5 * colour


def signature(stack, a, b):
    step = max(1, (b - a + 1) // 40)
    return np.median(stack[a:b + 1:step], axis=0).astype(np.uint8)


def wall_points(shot, paths, ov, orb):
    """Keypoints from three frames across a shot, at 320x180. A person moves between
    them; walls, columns and candles do not, so the background dominates the match."""
    kps, des = [], []
    a, b = shot["a"], shot["b"]
    for k in (1, 2, 3):
        img = cv2.imread(str(paths[a + (b - a) * k // 4]))
        if shot["layer"] == "window":
            x, y, w, h = ov.box
            img = img[y + 3:y + h - 3, x + 3:x + w - 3]
        grey = cv2.cvtColor(cv2.resize(img, (320, 180), interpolation=cv2.INTER_AREA), cv2.COLOR_BGR2GRAY)
        kp, d = orb.detectAndCompute(grey, None)
        if d is not None:
            kps += kp
            des.append(d)
    return kps, (np.vstack(des) if des else None)


def walls_match(pa, pb, bf):
    """How many background points sit in the same place in both: same camera, same aim."""
    (k1, d1), (k2, d2) = pa, pb
    if d1 is None or d2 is None:
        return 0
    good = [p[0] for p in bf.knnMatch(d1, d2, k=2) if len(p) == 2 and p[0].distance < 0.8 * p[1].distance]
    if len(good) < 8:
        return 0
    p1 = np.float32([k1[m.queryIdx].pt for m in good])
    p2 = np.float32([k2[m.trainIdx].pt for m in good])
    return int((np.hypot(*(p1 - p2).T) < 8).sum())


def group_angles(shots, paths, ov):
    """Two passes. First, leader clustering on overall look, longest shots first, so a
    clean long shot defines each angle; this never joins two different cameras but
    splits one camera by who is standing in it. Then groups whose backgrounds line up
    point for point are joined."""
    leaders = []
    for s in sorted(shots, key=lambda s: s["a"] - s["b"]):
        best, which = 0.0, None
        for k, lf in enumerate(leaders):
            sim = similarity(s["feat"], lf)
            if sim > best:
                best, which = sim, k
        if which is not None and best >= SAME_ANGLE:
            s["group"] = which
        else:
            s["group"] = len(leaders)
            leaders.append(s["feat"])
        s["group_sim"] = best

    lead = {}
    for s in sorted(shots, key=lambda s: s["a"] - s["b"]):
        lead.setdefault(s["group"], s)
    orb = cv2.ORB_create(800, scaleFactor=1.2, nlevels=4, edgeThreshold=15, patchSize=15, fastThreshold=7)
    bf = cv2.BFMatcher(cv2.NORM_HAMMING)
    pts = {g: wall_points(s, paths, ov, orb) for g, s in lead.items()}
    parent = {g: g for g in lead}
    def root(g):
        while parent[g] != g:
            g = parent[g]
        return g
    gs = sorted(lead)
    for i, g1 in enumerate(gs):
        for g2 in gs[i + 1:]:
            if root(g1) != root(g2) and walls_match(pts[g1], pts[g2], bf) >= SAME_WALLS:
                parent[root(g2)] = root(g1)
    for s in shots:
        s["group"] = root(s["group"])
    first = {}
    for s in sorted(shots, key=lambda s: s["a"]):
        first.setdefault(s["group"], len(first) + 1)
    for s in shots:
        s["group"] = first[s["group"]]
    return len(first)


# ---------------------------------------------------------------- slide text
class Reader:
    CREDITS = re.compile(r"text:|music:|composer|©|\(c\)|onelicense|licen[cs]|permission"
                         r"|rights reserved|publications|publishing|administered", re.I)
    LABELS = re.compile(r"\b(refrain|verse\s*\d*|chorus|solo|cantor|all|priest)\b:?|\(.*?\)", re.I)

    def __init__(self, video):
        from rapidocr_onnxruntime import RapidOCR
        self.ocr = RapidOCR()
        self.cap = cv2.VideoCapture(str(video))

    def lines(self, sec, x0, blank=None):
        self.cap.set(cv2.CAP_PROP_POS_MSEC, sec * 1000 + 200)
        ok, frame = self.cap.read()
        if not ok:
            return []
        fh, fw = frame.shape[:2]
        if blank:
            x, y, w, h = blank
            frame[int(y * fh / H):int((y + h) * fh / H), int(x * fw / W):int((x + w) * fw / W)] = 0
        res, _ = self.ocr(frame[:, int(x0 * fw):])
        boxes = [(np.array(b), t) for b, t, score in (res or []) if float(score) >= 0.5]
        boxes.sort(key=lambda bt: bt[0][:, 1].mean())
        rows = []
        for box, text in boxes:
            yc, hgt = box[:, 1].mean(), np.ptp(box[:, 1])
            if rows and abs(rows[-1]["y"] - yc) < 0.5 * max(hgt, rows[-1]["h"]):
                rows[-1]["parts"].append((box[:, 0].min(), text))
            else:
                rows.append({"y": yc, "h": hgt, "parts": [(box[:, 0].min(), text)]})
        return [" ".join(t for _, t in sorted(r["parts"])) for r in rows]

    @classmethod
    def title(cls, lines):
        for line in lines:
            if cls.CREDITS.search(line):
                continue
            t = re.sub(r"\s+", " ", cls.LABELS.sub(" ", line)).strip(" -,.:;")
            if sum(ch.isalpha() for ch in t) >= 3:
                return t
        return ""

    @classmethod
    def is_title_card(cls, lines):
        return sum(bool(cls.CREDITS.search(l)) for l in lines) >= 1


def summarise(s):
    """Title and text of a lyrics or graphic segment, from its pages."""
    first = next((p for p in s["pages"] if p["lines"]), None)
    s["first_text"] = " ".join(first["lines"]) if first else ""
    s["titles"] = [p["title"] for p in s["pages"]]
    if first and Reader.is_title_card(first["lines"]):
        s["title"] = first["title"]
    else:
        counts = Counter(liturgy.key(t) for t in s["titles"] if t)
        top = counts.most_common(1)[0][0] if counts else ""
        s["title"] = next((t for t in s["titles"] if liturgy.key(t) == top), "")
    return s


def split_by_part(s):
    """One lyrics stretch can hold two parts of the Mass ("Lamb of God", then
    "Behold the Lamb of God"): split it where a page starts a different fixed part."""
    if s["kind"] == "camera":
        return [s]
    if not s.get("pages"):
        s["pages"] = []
        return [summarise(s)]
    pieces, current = [[s["pages"][0]]], None
    for p in s["pages"]:
        fp = liturgy.fixed_part([p["title"]], " ".join(p["lines"]))
        if fp and current and fp != current:
            pieces.append([p])
        elif p is not s["pages"][0]:
            pieces[-1].append(p)
        current = fp or current
    out = [summarise(dict(s, a=g[0]["a"], b=g[-1]["b"], pages=g)) for g in pieces]
    for piece in out[1:]:
        piece["continues"] = True          # a new part on the same screen, not a cut
    return out


# ---------------------------------------------------------------- commands
def cmd_frames(args):
    d, paths, _, _ = prepare(args.source, args.work)
    cfg = json.loads(Path(args.config).read_text(encoding="utf-8")) if args.config else {}
    ov = Overlay(cfg)
    tiles = []
    for t in range(0, len(paths), args.every):
        img = cv2.imread(str(paths[t]))
        if ov.box:
            x, y, w, h = ov.box
            cv2.rectangle(img, (x, y), (x + w, y + h), (0, 255, 0), 2)
        if ov.sidebar:
            sx = int(W * ov.sidebar)
            cv2.line(img, (sx, 0), (sx, H), (0, 0, 255), 2)
        img = cv2.resize(img, (320, 180))
        cv2.rectangle(img, (0, 0), (92, 20), (0, 0, 0), -1)
        cv2.putText(img, stamp(t), (4, 15), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (255, 255, 255), 1)
        tiles.append(img)
    for page, start in enumerate(range(0, len(tiles), 30)):
        chunk = tiles[start:start + 30]
        chunk += [np.zeros_like(chunk[0])] * (-len(chunk) % 5)
        sheet = np.vstack([np.hstack(chunk[i:i + 5]) for i in range(0, len(chunk), 5)])
        out = d / f"sheet_{page:03d}.jpg"
        cv2.imwrite(str(out), sheet)
        print(out)


def mass_config(cfg, source):
    for key, entry in (cfg.get("masses") or {}).items():
        if key == source or key in source:
            return entry
    return {}


def cmd_scan(args):
    cfg = json.loads(Path(args.config).read_text(encoding="utf-8")) if args.config else {}
    ov = Overlay(cfg)
    if not ov.box:
        log("warning: no overlay window in the config, so the lyrics layout and its camera window are not tracked")
    d, paths, video, title = prepare(args.source, args.work)
    n = len(paths)
    out_dir = Path(args.output) if args.output else d / "scan"
    out_dir.mkdir(parents=True, exist_ok=True)
    log(f"{title}: {stamp(n)} of video")

    f = extract(paths, ov)
    lyrics = lyrics_layout(f, ov)
    prog_cells = cell_means(f["thumb"])
    keep_all = np.ones(GRID, bool)
    keep_out = ov.window_cells()
    grey = f["grey"].astype(np.int16)
    out_px = ov.window_pixels(128, 72)

    # ---- program: cuts between layouts, and between camera shots outside the lyrics layout
    brk = np.zeros(n, bool)
    brk[0] = True
    move = np.zeros(n)
    for i in range(1, n):
        both_win = f["has_window"][i] and f["has_window"][i - 1]
        keep = keep_out if both_win else keep_all
        move[i] = (np.abs(grey[i] - grey[i - 1])[out_px if both_win else slice(None)] > 3).mean()
        if lyrics[i] != lyrics[i - 1]:
            brk[i] = True
        elif not lyrics[i]:
            brk[i] = changed(prog_cells[i - 1], prog_cells[i], keep) >= CUT
    program = []
    for a, b in absorb(runs(range(n), brk)):
        if lyrics[a:b + 1].mean() > 0.5:
            kind = "slides"
        else:
            still = b > a and (np.median(move[a + 1:b + 1]) < STILL
                               or (b - a < 4 and move[a + 1:b + 1].min() < STILL))   # a graphic fading in
            kind = "graphic" if still else "camera"
        program.append({"layer": "program", "a": a, "b": b, "kind": kind})

    # ---- the camera window, wherever the program is not a full camera shot
    kind_at = np.empty(n, object)
    for s in program:
        kind_at[s["a"]:s["b"] + 1] = s["kind"]
    win_idx = [i for i in range(n) if f["has_window"][i] and kind_at[i] != "camera"]
    win_cells = cell_means(f["window"]) if win_idx else None
    wbrk = np.zeros(n, bool)
    for i in win_idx:
        if i > 0:
            wbrk[i] = changed(win_cells[i - 1], win_cells[i], keep_all) >= CUT
    window = []
    for a, b in absorb(runs(win_idx, wbrk)):
        grey = cv2.cvtColor(signature(f["window"], a, b), cv2.COLOR_BGR2GRAY)
        window.append({"layer": "window", "a": a, "b": b,
                       "kind": "empty" if grey.std() < EMPTY_WINDOW else "camera"})

    # ---- camera angles, shared by program and window
    shots = [s for s in program + window if s["kind"] == "camera"]
    for s in shots:
        stack = f["thumb"] if s["layer"] == "program" else f["window"]
        s["sig"] = signature(stack, s["a"], s["b"])
        s["feat"] = features(s["sig"])
    angles = group_angles(shots, paths, ov)
    names = {}
    for name, times in (mass_config(cfg, args.source).get("names") or {}).items():
        for t in times:
            sec = seconds(t)
            hit = next((s for s in program if s["a"] <= sec <= s["b"] and s["kind"] == "camera"), None) \
                or next((s for s in window if s["a"] <= sec <= s["b"] and s["kind"] == "camera"), None)
            if hit is None:
                log(f"warning: name '{name}' @ {t}: no camera shot there")
            elif names.get(hit["group"], name) != name:
                log(f"warning: angle {hit['group']} named both '{names[hit['group']]}' and '{name}'")
                names[hit["group"]] += " / " + name
            else:
                names[hit["group"]] = name
    for s in shots:
        s["camera"] = names.get(s["group"], f"cam {s['group']}")

    same_shot = lambda x, y: x["kind"] == y["kind"] and (
        x["kind"] != "camera" or x["group"] == y["group"])
    before = len(program)
    program = merge(program, same_shot)
    window = merge(window, lambda x, y: x["kind"] == y["kind"] and x.get("group") == y.get("group"))
    if len(program) != before:
        log(f"  rejoined {before - len(program)} breaks inside one shot (someone crossing the frame)")

    # ---- slide pages, and what they say
    reader = None
    if not args.no_text:
        try:
            reader = Reader(video)
        except ImportError:
            log("warning: rapidocr-onnxruntime not installed, so slides are not read and "
                "fixed parts of the Mass cannot be recognised (pip install rapidocr-onnxruntime)")
    sx = int(128 * ov.sidebar)
    page_px = ov.window_pixels(128, 72)
    pages = []
    for s in program:
        if s["kind"] == "camera":
            continue
        if s["kind"] == "slides":
            g = f["grey"][s["a"]:s["b"] + 1, :, sx:].astype(np.float32)
            diff = [np.abs(g[k] - g[k - 1]).mean() for k in range(1, len(g))]
        else:
            g = f["grey"][s["a"]:s["b"] + 1].astype(np.float32)
            diff = [np.abs(g[k] - g[k - 1])[page_px].mean() for k in range(1, len(g))]
        pbrk = np.zeros(n, bool)
        pbrk[s["a"] + 1:s["b"] + 1] = np.array(diff) > PAGE_CHANGE
        s["pages"] = []
        for a, b in absorb(runs(range(s["a"], s["b"] + 1), pbrk)):
            page = {"layer": "page", "a": a, "b": b, "kind": s["kind"], "lines": []}
            if reader:
                at = a + 1 if b > a else a
                page["lines"] = reader.lines(at, ov.sidebar if s["kind"] == "slides" else 0,
                                             None if s["kind"] == "slides" else ov.box)
            page["title"] = Reader.title(page["lines"])
            s["pages"].append(page)
            pages.append(page)
    if reader:
        log(f"  read {len(pages)} slides")
    program = [piece for s in program for piece in split_by_part(s)]

    for s in program:
        s.setdefault("title", "")
        s.setdefault("titles", [])
        s.setdefault("first_text", "")
    for s, part in zip(program, liturgy.label(program)):
        s["part"] = part
    for w in window:
        host = next(s for s in program if s["a"] <= w["a"] <= s["b"])
        w["part"] = host["part"]

    write_outputs(out_dir, title, n, program, window, pages, shots, names, angles, paths, ov)


def window_story(s, window):
    cams = []
    for w in window:
        if w["b"] >= s["a"] and w["a"] <= s["b"] and w["kind"] == "camera":
            if not cams or cams[-1] != w["camera"]:
                cams.append(w["camera"])
    return " → ".join(cams)


def write_outputs(out_dir, title, n, program, window, pages, shots, names, angles, paths, ov):
    # rundown
    rows, last_part = [], None
    for s in program:
        if s["kind"] == "camera":
            what = f"**{s['camera']}**"
        else:
            label = "lyrics" if s["kind"] == "slides" else "graphic"
            what = f"{label} “{s['title']}”" if s["title"] else label
            story = window_story(s, window)
            if story:
                what += f" · window: {story}"
        part = s["part"] if s["part"] != last_part else ""
        last_part = s["part"]
        rows.append(f"| {stamp(s['a'])} | {length(s['b'] - s['a'] + 1)} | {part} | {what} |")
    use = Counter()
    for s in shots:
        use[s["group"]] += s["b"] - s["a"] + 1
    by_name = {}
    for g in range(1, angles + 1):
        name = names.get(g, f"cam {g}")
        count, secs, groups = by_name.get(name, (0, 0, []))
        by_name[name] = (count + sum(1 for s in shots if s["group"] == g), secs + use[g], groups + [str(g)])
    cams = [f"| {name} | {count} | {length(secs)} | {', '.join(groups)} |"
            for name, (count, secs, groups) in sorted(by_name.items(), key=lambda kv: -kv[1][1])]
    text = "\n".join([f"# {title}", "",
                      f"{len(program)} program segments, {sum(1 for s in program if s['kind'] == 'camera')} camera shots, "
                      f"{len(by_name)} camera angles ({sum(1 for g in range(1, angles + 1) if g not in names)} unnamed). "
                      "Parts are inferred; see README.", "",
                      "| Start | Length | Part | On screen |", "|---|---|---|---|", *rows, "",
                      "## Camera angles", "", "| Angle | Shots | Time on screen or in window | Groups in cameras.jpg |", "|---|---|---|---|",
                      *cams, ""])
    (out_dir / "rundown.md").write_text(text, encoding="utf-8")

    with open(out_dir / "shots.csv", "w", newline="", encoding="utf-8") as fh:
        out = csv.writer(fh)
        out.writerow(["layer", "start", "end", "start_time", "seconds", "kind", "camera", "part", "title", "text"])
        for s in sorted(program + window + pages, key=lambda s: (s["a"], s["layer"])):
            out.writerow([s["layer"], s["a"], s["b"], stamp(s["a"]), s["b"] - s["a"] + 1, s["kind"],
                          s.get("camera", ""), s.get("part", ""), s.get("title", ""), " / ".join(s.get("lines", []))])

    at = {k: [""] * n for k in ("kind", "camera", "part", "window", "cut", "window_cut")}
    for s in program:
        for i in range(s["a"], s["b"] + 1):
            at["kind"][i], at["camera"][i], at["part"][i] = s["kind"], s.get("camera", ""), s["part"]
        if not s.get("continues"):
            at["cut"][s["a"]] = "1"
    for w in window:
        for i in range(w["a"], w["b"] + 1):
            at["window"][i] = w.get("camera", w["kind"])
        at["window_cut"][w["a"]] = "1"
    with open(out_dir / "timeline.csv", "w", newline="", encoding="utf-8") as fh:
        out = csv.writer(fh)
        out.writerow(["second", "time", "cut", "program", "camera", "window", "window_cut", "part"])
        for i in range(n):
            out.writerow([i, stamp(i), at["cut"][i] or "0", at["kind"][i], at["camera"][i],
                          at["window"][i], at["window_cut"][i] or "0", at["part"][i]])

    # one row per camera angle, up to six example shots, so each can be named once
    tw, th = 192, 108
    sheet_rows = []
    for g in range(1, angles + 1):
        members = sorted((s for s in shots if s["group"] == g), key=lambda s: s["a"] - s["b"])[:6]
        tiles = []
        for s in sorted(members, key=lambda s: s["a"]):
            img = cv2.imread(str(paths[(s["a"] + s["b"]) // 2]))
            if s["layer"] == "window":
                x, y, w, h = ov.box
                img = img[y + 3:y + h - 3, x + 3:x + w - 3]
            img = cv2.resize(img, (tw, th), interpolation=cv2.INTER_AREA)
            cv2.rectangle(img, (0, 0), (tw, 16), (0, 0, 0), -1)
            tag = stamp(s["a"]) + (" win" if s["layer"] == "window" else "")
            cv2.putText(img, tag, (3, 12), cv2.FONT_HERSHEY_SIMPLEX, 0.4, (255, 255, 255), 1)
            tiles.append(img)
        tiles += [np.zeros((th, tw, 3), np.uint8)] * (6 - len(tiles))
        head = np.zeros((th, 150, 3), np.uint8)
        for k, line in enumerate([names.get(g, f"cam {g}"),
                                  f"{sum(1 for s in shots if s['group'] == g)} shots",
                                  length(use[g])]):
            cv2.putText(head, line, (6, 26 + 26 * k), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (255, 255, 255), 1)
        sheet_rows.append(np.hstack([head] + tiles))
    if sheet_rows:
        cv2.imwrite(str(out_dir / "cameras.jpg"), np.vstack(sheet_rows))

    print(text)
    print(f"\nWrote {out_dir}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--work", default="work", help="cache folder for downloads and frames")
    sub = ap.add_subparsers(dest="cmd", required=True)
    f = sub.add_parser("frames")
    f.add_argument("source")
    f.add_argument("-c", "--config")
    f.add_argument("--every", type=int, default=10, help="seconds between thumbnails")
    f.set_defaults(func=cmd_frames)
    s = sub.add_parser("scan")
    s.add_argument("source")
    s.add_argument("-c", "--config")
    s.add_argument("-o", "--output", help="output folder (default: inside the cache)")
    s.add_argument("--no-text", action="store_true", help="skip reading the slides")
    s.set_defaults(func=cmd_scan)
    args = ap.parse_args()
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")   # Windows consoles default to cp1252
    args.func(args)


if __name__ == "__main__":
    main()
