# Order of Mass scanner

Watches a recorded Mass livestream and writes down what the director did: every
cut, which camera angle was up (full screen or in the small window beside the
lyrics), what each slide said, and which part of the Mass it all belongs to.

This is step 1 of 4. The goal is a standard order of Mass learned from many Sundays
and exported as an app **Service**:

1. **One Mass, nailed** ← this tool
2. Scan many Masses, recognising the cameras named in step 1
3. Line them up on the fixed parts, keep what most weeks do, drop one-offs
4. Export as a Service (camera names → camera IP + preset, entered once)

## Setup

```bash
python -m venv venv
venv/Scripts/pip install -r tools/order_of_mass/requirements.txt   # Windows; venv/bin/pip elsewhere
```

ffmpeg comes from `imageio-ffmpeg` unless one is already on PATH.
`rapidocr-onnxruntime` reads the slides; without it the scan still runs, but the
fixed parts of the Mass cannot be recognised.

## Run

```bash
python tools/order_of_mass/scan_mass.py frames URL -c tools/order_of_mass/parishes/st-mary-of-the-hills.json
python tools/order_of_mass/scan_mass.py scan   URL -c tools/order_of_mass/parishes/st-mary-of-the-hills.json -o out/
```

`frames` makes contact sheets every 10 s with the configured window box (green) and
sidebar edge (red) drawn on, to check the overlay geometry for a new parish.
`scan` takes about a minute for a 77-minute Mass once the video is downloaded and
sampled (both cached under `--work`, default `./work`).

Outputs:

| File | What |
|---|---|
| `rundown.md` | One row per stretch: start, length, part of the Mass, what was on screen |
| `cameras.jpg` | One row per camera group with example shots, for naming |
| `shots.csv` | Every program shot, window shot and slide page, with the slide text |
| `timeline.csv` | One row per second: cut, layout, camera, window camera, part |

## Naming cameras

The scanner groups shots into camera angles on its own, then you name the groups
once. Run `scan`, open `cameras.jpg`, and add one timestamp per group to the
parish file under that Mass. Several groups may share a name; that is how one angle
the scanner split (say, the rear camera seen full screen and in the small window)
becomes one.

```json
"masses": {
  "https://www.youtube.com/watch?v=tqiSx4uOIr4": {
    "names": { "altar": ["9:04"], "rear center aisle": ["6:18", "6:45", "55:21"] }
  }
}
```

A timestamp inside the lyrics layout names the shot in the small window. Unnamed
groups show as `cam 7`, never as a guess.

## How it decides

All thresholds were measured on the 2026-11-22 9 AM Mass, not guessed.

- **Cut:** the frame is cut into 144 cells; a cut is when 55% of them change colour
  between one second and the next. Real cuts changed 77–100%. A fade leaves a
  one-second blend that is folded into the new shot, so the cut is dated to the
  first second that left the old one.
- **Lyrics layout:** the flower sidebar is learned from every frame showing the
  camera window. Lyrics frames match it 98–100%; camera shots at most 24%.
- **Graphic vs camera:** graphics are pixel-identical from one second to the next
  (0.0% of pixels change). Even a camera on an empty sanctuary changes 0.3% from
  sensor noise; live shots 7–21%.
- **Camera angle:** shots are grouped by overall look, which never joined two
  different cameras but split one camera by who stood in it. Groups are then
  joined when 15+ background points (walls, columns, candles) sit in the same
  place in both: the same camera with different readers matched 22–200 points,
  different cameras 8 or fewer.
- **Part of the Mass:** `liturgy.py`. Fixed parts are recognised by slide words
  ("Glory to God", "Lamb of God", "Reading 1"...). Songs that change weekly are
  placed by position: a song before the first reading is the entrance hymn, after
  the first reading the psalm, after the Creed the offertory, after the Lamb of God
  communion; the last one is the recessional. Camera stretches take the part the
  last slide started. A lyrics screen that holds two parts ("Lamb of God" then
  "Behold the Lamb of God") is split at the page where the second begins.

## Checked against the example Mass

- All 55 cuts found by the earlier reference-image version, plus two real ones it
  missed: the rear camera re-aiming at 5:06 and the choir close-up dissolving to
  the choir wide shot at 1:10:43 (both confirmed frame by frame).
- Every part from Pre-Mass to Postlude in the right order.

## Known limits

- **One frame a second.** Times are to the second; a shot under 2 seconds folds
  into the next one.
- **Live camera moves are not reported.** This director never moves a camera on
  air (measured: background points stay put through every shot), so this was not
  built. A pan or zoom shows up as one long shot.
- **Crowd shots in the small window** are too blurry to match the same camera full
  screen, so they stay separate groups until named.
- **A song that finishes on camera** is labelled with whatever comes next (at
  1:10:19 the choir finishing the meditation song reads as Concluding Rites).
  Comparing many Masses in step 3 is where that gets fixed.
- **Wording is this parish's.** Another parish's slides may need patterns added
  to `liturgy.py`, and its overlay box measured with `frames`.
