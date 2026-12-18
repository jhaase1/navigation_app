"""Which part of the Mass each stretch of a livestream belongs to.

Fixed parts (Gloria, Holy Holy, Lamb of God, the reading cards...) are recognised
by the words on their slides. Songs that change week to week are placed by where
they fall between the fixed parts: a song before the first reading is the entrance
hymn, one after the Creed is the offertory, and so on. Camera stretches take the
part that the last slide started.

Edit the tables below when a parish's slides use different wording.
"""
import re

# (part, pattern, where to look). First match wins, so the order matters:
# "Behold the Lamb of God" must hit the invitation before "Lamb of God" does.
# "title" looks only at slide titles; "text" also looks at the first slide's words.
FIXED = [
    ("Invitation to Communion", r"behold the lamb|lord,? i am not worthy", "text"),
    ("Spiritual Communion", r"spiritual communion", "text"),
    ("Prayer over the Offerings", r"pray,? brothers and sisters", "text"),
    ("Preface Dialogue", r"lift up your hearts", "text"),
    ("Penitential Act", r"lord,? have mercy|\bkyrie\b|\bi confess\b", "title"),
    ("Gloria", r"glory to god|\bgloria\b", "title"),
    ("Creed", r"\bcreed\b|i believe in (one )?god", "text"),
    ("Holy, Holy", r"holy,? holy,? holy|\bsanctus\b", "title"),
    ("Mystery of Faith", r"memorial acclamation|mystery of faith|we proclaim your death"
                         r"|when we eat this bread|save us,? savior", "text"),
    ("Great Amen", r"^\W*amen\W*$", "title"),
    ("Lord's Prayer", r"\bour father\b|lord'?s prayer", "title"),
    ("Lamb of God", r"lamb of god|agnus dei", "title"),
    ("Gospel Acclamation", r"alleluia|praise to you,? lord jesus christ|glory and praise to you", "title"),
    ("Responsorial Psalm", r"\bpsalm\b", "title"),
]

# A reading card names a book, chapter and verse: "Ezekiel 34:11-12, 15-17"
# (the reader often drops the space: "Ezekiel34:11"), and is usually headed
# "Reading 1", "Reading 2" or "Gospel Reading".
READING_REF = re.compile(r"(?:\b([1-3])\s*)?\b([A-Z][a-z]+)\.?\s*\d{1,3}\s*:\s*\d{1,3}")
GOSPELS = {"Matthew", "Mark", "Luke", "John"}
READING_LABELS = [
    ("Gospel", r"\bgospel\b"),
    ("First Reading", r"\breading\s*(1|one)\b|\bfirst reading\b"),
    ("Second Reading", r"\breading\s*(2|two)\b|\bsecond reading\b"),
]

COMMUNION = {"Lamb of God", "Invitation to Communion", "Spiritual Communion",
             "Communion Hymn", "Communion Meditation"}

# What a camera stretch is, given the last part a slide started.
AFTER = {
    None: "Welcome & Procession",
    "Entrance Hymn": "Greeting & Penitential Act",
    "Penitential Act": "Greeting & Penitential Act",
    "Gloria": "Collect",
    "First Reading": "First Reading",
    "Responsorial Psalm": "Responsorial Psalm",
    "Second Reading": "Second Reading",
    "Gospel Acclamation": "Gospel Acclamation",
    "Gospel": "Gospel & Homily",
    "Creed": "Universal Prayer",
    "Offertory Hymn": "Preparation of the Gifts",
    "Prayer over the Offerings": "Prayer over the Offerings",
    "Preface Dialogue": "Preface",
    "Holy, Holy": "Eucharistic Prayer",
    "Mystery of Faith": "Eucharistic Prayer",
    "Great Amen": "Lord's Prayer & Sign of Peace",
    "Lord's Prayer": "Lord's Prayer & Sign of Peace",
    "Lamb of God": "Fraction & Invitation",
    "Invitation to Communion": "Communion",
    "Spiritual Communion": "Communion",
    "Communion Hymn": "Communion",
    "Communion Meditation": "Communion",
    "Recessional Hymn": "Recession",
}


def fixed_part(titles, first_text):
    titles = [t.lower() for t in titles if t]
    first_text = (first_text or "").lower()
    for part, pattern, where in FIXED:
        rx = re.compile(pattern, re.I | re.M)
        if any(rx.search(t) for t in titles):
            return part
        if where == "text" and rx.search(first_text):
            return part
    return None


def key(title):
    """Titles compare on letters only: the reader is loose with spaces."""
    return re.sub(r"[^a-z]", "", (title or "").lower())


def reading(text, readings_so_far):
    """Which reading a card is, or None if it is not a reading card."""
    text = text or ""
    ref = READING_REF.search(text)
    for part, pattern in READING_LABELS:
        if re.search(pattern, text, re.I) and (ref or part != "Gospel"):
            return part
    if not ref:
        return None
    if ref.group(2) in GOSPELS and not ref.group(1):
        return "Gospel"
    return "First Reading" if readings_so_far == 0 else "Second Reading"


def song_slot(phase, songs_in_communion):
    if phase is None:
        return "Entrance Hymn"
    if phase == "First Reading":
        return "Responsorial Psalm"
    if phase in ("Gospel", "Creed"):
        return "Offertory Hymn"
    if phase in COMMUNION:
        return "Communion Hymn" if songs_in_communion == 0 else "Communion Meditation"
    return "Song"


def label(segments):
    """segments: program segments in time order, each a dict with
    kind ('camera' | 'slides' | 'graphic'), title, titles (every page's), first_text.
    Returns one part name per segment."""
    n = len(segments)
    first_camera = next((i for i, s in enumerate(segments) if s["kind"] == "camera"), n)
    last_camera = max((i for i, s in enumerate(segments) if s["kind"] == "camera"), default=-1)

    parts = [None] * n
    phase, readings, in_communion, last_song = None, 0, 0, None
    for i, s in enumerate(segments):
        if i < first_camera:
            parts[i] = "Pre-Mass"
            continue
        if i > last_camera and s["kind"] == "graphic":
            parts[i] = "Postlude"
            continue
        if s["kind"] == "camera":
            continue                                   # second pass
        part = reading(s["first_text"], readings) if s["kind"] == "graphic" else None
        if part:
            readings += 1
        else:
            part = fixed_part(s["titles"], s["first_text"])
        if part is None and s["kind"] == "slides":
            if last_song and s["title"] and key(s["title"]) == key(last_song[1]):
                part = last_song[0]                    # same song, picked up after a cut
            else:
                part = song_slot(phase, in_communion)
                if part in ("Communion Hymn", "Communion Meditation"):
                    in_communion += 1
            last_song = (part, s["title"])
        parts[i] = part or ("Slides" if s["kind"] == "slides" else "Graphic")
        if part:
            phase = part

    # The last song after Communion began is the recessional; the camera stretch
    # before it is the prayer after Communion, announcements and blessing.
    songs = [i for i, p in enumerate(parts) if p in ("Communion Hymn", "Communion Meditation", "Song")]
    recessional = None
    if songs and in_communion >= 2 and parts[songs[-1]] in ("Communion Meditation", "Song"):
        recessional = songs[-1]
        title = key(segments[recessional]["title"])
        for i in range(recessional, n):
            if segments[i]["kind"] == "slides" and key(segments[i]["title"]) == title:
                parts[i] = "Recessional Hymn"

    phase = None
    concluding_from = None
    if recessional is not None:
        prev_song = max((i for i in songs if i < recessional), default=None)
        concluding_from = prev_song
    for i, s in enumerate(segments):
        if parts[i] is not None:
            if parts[i] not in ("Pre-Mass", "Postlude", "Slides", "Graphic"):
                phase = parts[i]
            continue
        if concluding_from is not None and concluding_from < i < recessional:
            parts[i] = "Concluding Rites"
        else:
            parts[i] = AFTER.get(phase, phase)
    return parts
