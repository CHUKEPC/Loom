#!/usr/bin/env python3
import json
import os
import sys

OUT = os.path.dirname(os.path.abspath(__file__))

WIDTH = 480
VIEWPORT = 640
LINE = 18
CODE_LINE = 16
HEADING_LINE = 24
BUBBLE = 20
PARAGRAPH = 8
CODE_PAD = 16
THINKING = 38
CARD_BASE = 46
CARD_STEP = 24
CARD_COMPACT = 34
PUBLISH_MS = 50
THINKING_WORD_MS = 3200
CARD_HIDE_MS = 3000
LIVE_MARKDOWN_WAIT_MS = 300
GAP = 10


class Rand:
    def __init__(self, seed):
        self.state = seed & 0xFFFFFFFFFFFFFFFF

    def next(self, bound):
        self.state = (self.state * 6364136223846793005 + 1442695040888963407) & 0xFFFFFFFFFFFFFFFF
        return (self.state >> 33) % bound


def chars_per_line(width):
    return max(16, int((min(width, 560) - 100) / 7.3))


def wrap(text, per):
    if not text:
        return 1
    lines = 0
    for paragraph in text.split("\n"):
        lines += max(1, -(-len(paragraph) // per))
    return lines


def text_height(text, parsed=True, width=WIDTH):
    per = chars_per_line(width)
    if not parsed:
        return BUBBLE + wrap(text, per) * LINE
    height = BUBBLE
    in_code = False
    blocks = text.split("\n")
    for index, line in enumerate(blocks):
        if line.startswith("```"):
            in_code = not in_code
            height += CODE_PAD // 2
            continue
        if in_code:
            height += CODE_LINE
        elif line.startswith("## "):
            height += HEADING_LINE + (PARAGRAPH if index + 1 < len(blocks) else 0)
        elif line.strip() == "":
            height += PARAGRAPH
        else:
            stripped = line.replace("**", "").replace("`", "")
            if stripped[:2] in ("- ",) or (stripped[:1].isdigit() and stripped[1:3] == ". "):
                height += wrap(stripped, per - 4) * LINE
            else:
                height += wrap(stripped, per) * LINE
    return height


def card_height(steps, done=False):
    if done:
        return CARD_COMPACT + CARD_STEP
    return CARD_BASE + CARD_STEP * min(steps, 4)


def bursty(text, rand, start_ms):
    out = []
    index = 0
    t = start_ms
    while index < len(text):
        roll = rand.next(100)
        size = 1 + rand.next(3) if roll < 15 else 4 + rand.next(20) if roll < 85 else 25 + rand.next(36)
        out.append((t, text[index:index + size]))
        index += size
        pause = rand.next(100)
        if pause < 25:
            continue
        elif pause < 90:
            t += 5 + rand.next(70)
        else:
            t += 120 + rand.next(130)
    return out


SHORT = "It is sunny and 31°C in Dubai right now, with a light breeze from the north-west. The evening should stay clear, so it is a good time for a walk along the creek."
LONG = " ".join("Point %d: the agent keeps writing so that the reply grows past the viewport and the content has to glide up while new lines keep arriving." % i for i in range(1, 15))
MIXED = "## Summary\n\nThe agent answers in bursts, the way a real model does when the network batches tokens.\n\n" + "\n".join("%d. A point with **bold** words, `code` and a link that keeps the layout busy." % i for i in range(1, 7)) + "\n\n```\nlet value = 42\nprint(value)\n```\n\nThat is all."
PLAN = "## Trip plan\n\n" + "\n".join("- Day %d: visit the old town, have lunch near the harbour and walk back along the water before sunset." % i for i in range(1, 9)) + "\n\nEnjoy the trip!"


class Trace:
    def __init__(self, name, description, glitches, history=12, seed=1, reading=False, viewport=VIEWPORT, width=WIDTH):
        self.name = name
        self.description = description
        self.glitches = glitches
        self.rand = Rand(seed)
        self.viewport = viewport
        self.width = width
        self.reading = reading
        self.events = []
        self.expect = []
        self.rows = []
        self.heights = {}
        self.texts = {}
        self.counter = 0
        self.anchor = None
        self.slack = 0
        self.exhausted = {}
        for index in range(history):
            key = "h%d" % index
            outgoing = index % 2 == 0
            text = SHORT[: 40 + (index * 37) % 120] if outgoing else LONG[: 80 + (index * 53) % 300]
            self.rows.append(key)
            self.texts[key] = (text, outgoing)
            self.heights[key] = text_height(text, width=width)
        if reading:
            self.rows.append("spacer")
            self.heights["spacer"] = 0
        self.initial = [{"key": key, "height": self.heights[key]} for key in self.rows]

    def key(self, prefix):
        self.counter += 1
        return "%s%d" % (prefix, self.counter)

    def emit(self, t, op, **fields):
        event = {"t_ms": int(round(t)), "op": op}
        event.update(fields)
        self.events.append(event)

    def bottom_index(self):
        return len(self.rows) - 1 if self.reading else len(self.rows)

    def insert(self, t, key, height, anim=True, after=None, at=None, note=None):
        if at == "top":
            self.rows.insert(0, key)
            fields = {"at": "top"}
        elif after is not None:
            self.rows.insert(self.rows.index(after) + 1, key)
            fields = {"after": after}
        else:
            self.rows.insert(self.bottom_index(), key)
            fields = {"at": "bottom"}
            if self.reading:
                fields = {"before": "spacer"}
        self.heights[key] = height
        event = {"key": key, "height": height, "anim": anim}
        event.update(fields)
        if note:
            event["note"] = note
        self.emit(t, "insert", **event)
        self.space(t)

    def resize(self, t, key, height, anim=True, note=None, path=None):
        if key not in self.heights:
            return
        if self.heights[key] == height:
            if note and note.startswith("parsed chunk"):
                self.reload(t, key, note="chunk without a height change")
            return
        self.heights[key] = height
        for event in self.events:
            if event["t_ms"] == int(round(t)) and event.get("key") == key and event["op"] in ("resize", "reload", "insert"):
                event["height"] = height
                if event["op"] == "reload":
                    event["op"] = "resize"
                    event["anim"] = anim
                if note:
                    event["note"] = event.get("note", "") + "; " + note if event.get("note") else note
                self.space(t)
                return
        event = {"key": key, "height": height, "anim": anim}
        if path:
            event["path"] = path
        if note:
            event["note"] = note
        self.emit(t, "resize", **event)
        self.space(t)

    def reload(self, t, key, note=None):
        if any(e["t_ms"] == int(round(t)) and e.get("key") == key for e in self.events):
            return
        event = {"key": key, "height": self.heights[key], "anim": False}
        if note:
            event["note"] = note
        self.emit(t, "reload", **event)

    def remove(self, t, key, anim=True, style=None, note=None):
        if key not in self.heights:
            return
        self.rows.remove(key)
        del self.heights[key]
        event = {"key": key, "anim": anim}
        if style:
            event["style"] = style
        if note:
            event["note"] = note
        self.emit(t, "remove", **event)
        if self.anchor == key:
            self.anchor = None
        self.space(t)

    def scroll(self, t, dy, duration_ms, kind="wheel", note=None):
        event = {"dy": dy, "duration_ms": duration_ms, "kind": kind}
        if note:
            event["note"] = note
        self.emit(t, "scroll", **event)

    def scroll_to_bottom(self, t, duration_ms=300, note=None):
        event = {"anim": True, "duration_ms": duration_ms}
        if note:
            event["note"] = note
        self.emit(t, "scroll_to_bottom", **event)

    def set_viewport(self, t, height=None, width=None, note=None):
        event = {}
        if height is not None:
            self.viewport = height
            event["viewport_height"] = height
        if width is not None and width != self.width:
            self.width = width
            event["width"] = width
            relaid = {}
            for key in self.rows:
                if key in self.texts:
                    text, _ = self.texts[key]
                    height = text_height(text, width=width)
                    if height != self.heights[key]:
                        self.heights[key] = height
                        relaid[key] = height
            event["heights"] = relaid
        if note:
            event["note"] = note
        self.emit(t, "viewport", **event)
        self.space(t)

    def space(self, t):
        if not self.reading or self.anchor is None or self.anchor not in self.rows:
            return
        anchor_index = self.rows.index(self.anchor)
        below = sum(self.heights[k] for k in self.rows[anchor_index:-1])
        required = max(0, self.viewport - GAP - below - self.slack)
        if required == 0:
            self.exhausted[self.anchor] = int(round(t))
            self.anchor = None
        if self.heights["spacer"] != required:
            self.heights["spacer"] = required
            for event in self.events:
                if event["t_ms"] == int(round(t)) and event.get("key") == "spacer":
                    event["height"] = required
                    return
            self.emit(t, "resize", key="spacer", height=required, anim=True, note="reading space")

    def expect_mode(self, mode, start, end, key=None):
        entry = {"mode": mode, "from_ms": int(start), "to_ms": int(end)}
        if key:
            entry["key"] = key
        self.expect.append(entry)

    def send(self, t, text, viewport_after=None):
        key = self.key("q")
        self.texts[key] = (text, True)
        if viewport_after is not None:
            self.set_viewport(t, height=viewport_after, note="input field collapses in the send frame")
        self.insert(t, key, text_height(text, width=self.width), note="outgoing message (send flight lands here)")
        if self.reading:
            self.anchor = key
            self.slack = 0
            self.space(t)
        return key

    def stream(self, key, chunks, legacy_markdown=False, slow_parse_at=None):
        source = ""
        pending_until = -1
        last_publish = None
        shown_parsed = None
        publishes = []
        for t, chunk in chunks:
            source += chunk
            if last_publish is None or t > last_publish:
                last_publish = t + PUBLISH_MS
                publishes.append([last_publish, source])
            else:
                publishes[-1][1] = source
        parse_free = 0
        for index, (t, text) in enumerate(publishes):
            self.texts[key] = (text, False)
            if legacy_markdown:
                self.resize(t, key, text_height(text, parsed=False, width=self.width), note="chunk, raw markdown")
                latency = 3 + self.rand.next(12)
                self.resize(t + latency, key, text_height(text, width=self.width), anim=False, path="out_of_band", note="parse result as an UpdateVisible publish")
                continue
            start = max(t, parse_free)
            latency = 3 + self.rand.next(12)
            if slow_parse_at is not None and index == slow_parse_at:
                latency = LIVE_MARKDOWN_WAIT_MS + 120
                self.resize(t + LIVE_MARKDOWN_WAIT_MS + 10, key, text_height(text, parsed=False, width=self.width), note="parser slower than 0.3 s: raw text shown")
            parse_free = start + latency
            self.resize(start + latency, key, text_height(text, width=self.width), note="parsed chunk")
        return publishes[-1][0] if publishes else 0


def turn(trace, t, question, answer, tools=(), tools_mid=(), seed=1, thinking_ms=600, legacy_markdown=False, finish_page=0, silent=False, slow_parse_at=None, viewport_after=None, expect=True):
    rand = Rand(seed)
    asked = trace.send(t, question, viewport_after=viewport_after)
    placeholder = trace.key("r")
    trace.insert(t + 1, placeholder, THINKING, note="thinking placeholder (empty streaming record)")
    now = t + 1
    card = None
    steps = 0
    words = now + THINKING_WORD_MS
    stream_start = now + thinking_ms
    while words < stream_start:
        trace.reload(words, placeholder, note="thinking word changes")
        words += THINKING_WORD_MS
    tool_time = now + 300
    for name in tools:
        steps += 1
        if card is None:
            card = placeholder
            trace.resize(tool_time, card, card_height(steps), note="placeholder turns into the activity card (%s)" % name)
        else:
            trace.resize(tool_time, card, card_height(steps), note="tool %s" % name)
        tool_time += 250 + rand.next(300)
        stream_start = max(stream_start, tool_time + 100)
    if silent:
        end = stream_start
        if card is None:
            trace.remove(end, placeholder, note="silent turn: empty placeholder removed")
        else:
            trace.resize(end, card, card_height(steps, done=True), note="activity done")
            trace.remove(end + CARD_HIDE_MS, card, style="dissolve", note="settled card hidden")
        return asked, None, end + CARD_HIDE_MS
    reply = placeholder
    if card is not None:
        moved = trace.key("w")
        trace.resize(stream_start + PUBLISH_MS, card, THINKING, note="the card's record becomes the reply text")
        trace.insert(stream_start + PUBLISH_MS, moved, card_height(steps), after=card, note="the card moves under the reply (new key)")
        card = moved
    chunks = bursty(answer, rand, stream_start)
    if tools_mid:
        cut = len(chunks) // 2
        pause_from = chunks[cut][0]
        shift = 0
        for name in tools_mid:
            steps += 1
            if card is None:
                card = trace.key("w")
                trace.insert(pause_from + 20 + shift, card, card_height(steps), after=reply, note="activity card appended under the reply (%s)" % name)
            else:
                trace.resize(pause_from + 20 + shift, card, card_height(steps), note="tool %s" % name)
            shift += 300
        chunks = chunks[:cut] + [(ct + shift, c) for ct, c in chunks[cut:]]
    end = trace.stream(reply, chunks, legacy_markdown=legacy_markdown, slow_parse_at=slow_parse_at)
    final = text_height(answer, width=trace.width)
    trace.resize(end + 40, reply, final, note="final parse")
    if finish_page:
        trace.resize(end + 120, reply, final + finish_page, note="reply switches to the rich page view")
    if card is not None:
        trace.resize(end + 40, card, card_height(steps, done=True), note="activity done")
        trace.remove(end + 40 + CARD_HIDE_MS, card, style="dissolve", note="finished card hidden 3 s later")
        end = end + 40 + CARD_HIDE_MS
    if expect:
        trace.expect_mode("reading_anchor" if trace.reading else "pinned_bottom", t, end + 600, key=asked if trace.reading else None)
    return asked, reply, end + 200


def build():
    traces = []

    tr = Trace("ai-chat-stream-plain", "One turn at the bottom: send, thinking placeholder, a bursty plain-text reply (seeded chunk sizes 1-60 characters, 50 ms publish coalescing) that overflows the viewport, final parse.", ["G2", "G7"], seed=7)
    turn(tr, 300, "Tell me everything", LONG, seed=7)
    traces.append(tr)

    tr = Trace("ai-chat-stream-markdown-activity", "Tool calls turn the placeholder into the activity card; the first delta moves the card under the reply under a new key; every chunk's markdown parse arrives 3-14 ms after its publish and is the only thing that changes the reply height; a second tool mid-stream grows the card below the growing reply; the card collapses when done and dissolves 3 s later.", ["G1", "G3", "G4", "G6"], seed=42)
    turn(tr, 300, "Check the logs and summarize", MIXED, tools=("terminal", "web_search"), tools_mid=("web_search",), seed=42, finish_page=0)
    traces.append(tr)

    tr = Trace("ai-chat-stream-markdown-legacy-double", "The pre-fee78b5 path, still taken by history parses: each chunk first lays out raw markdown (animated), then its parse lands a few ms later as a non-animated out-of-band update that can shrink the row. The list must not snap the running glide of rows below.", ["G1", "G2"], seed=42)
    turn(tr, 300, "Check the logs and summarize", MIXED, tools=("terminal",), seed=42, legacy_markdown=True)
    traces.append(tr)

    tr = Trace("ai-chat-slow-parser", "The document service answers one chunk's parse after more than 0.3 s: the raw text shows (taller or shorter), then the parse lands; one row changes height twice in opposite directions while growing.", ["G2"], seed=5)
    turn(tr, 300, "Plan a trip for eight days", PLAN, seed=5, slow_parse_at=6)
    traces.append(tr)

    tr = Trace("ai-chat-thinking-silent-error", "Thinking placeholder that reloads every 3.2 s with a new word, a tools-only turn whose placeholder becomes a card and whose empty reply is removed, the card dissolving, an offline status card, then a retry that removes the status card and runs a normal turn.", ["G4", "G5"], seed=3)
    asked, _, t = turn(tr, 300, "Just run the tools", "", tools=("terminal", "terminal"), seed=3, thinking_ms=7000, silent=True)
    tr.expect_mode("pinned_bottom", 300, t)
    q = tr.send(t + 400, "Are you there?")
    ph = tr.key("r")
    tr.insert(t + 401, ph, THINKING)
    tr.remove(t + 1600, ph, note="request failed: placeholder removed")
    status = tr.key("s")
    tr.insert(t + 1600, status, 72, note="offline status card")
    tr.remove(t + 4000, status, anim=True, note="retry removes the status card")
    _, _, end = turn(tr, t + 4000, "Retry", SHORT, seed=4)
    tr.expect_mode("pinned_bottom", t + 400, end)
    traces.append(tr)

    tr = Trace("ai-chat-widgets", "Widgets: a live web widget inserted at its stored height and resized when the web view reports (200-400 ms later), then resized under a streaming reply (2, 5, 3, 8, 1, 6 rows of 26 pt); a confirmation card that shrinks when approved; a plan card above the question resizing after it settled; mixed animated and non-animated resizes of one widget within 100 ms.", ["G8", "G9", "G6"], seed=11)
    w = tr.key("w")
    tr.insert(200, w, 100, note="live widget at its stored height")
    tr.resize(480, w, 26 * 3 + 16, note="web view reports its content height")
    asked, reply, end = turn(tr, 900, "Show progress while you answer", LONG, seed=11)
    live = tr.key("w")
    tr.insert(1500, live, 26 + 16, after=reply, note="live widget under the reply")
    t = 1950
    for rows in (2, 5, 3, 8, 1, 6):
        tr.resize(t, live, 26 * rows + 16, note="live widget %d rows" % rows)
        t += 450
    tr.resize(t, w, 26 * 6 + 16, note="widget above the question grows after it settled")
    tr.resize(t + 60, w, 26 * 7 + 16, anim=False, note="non-animated resize of the same widget")
    tr.resize(t + 90, w, 26 * 4 + 16, anim=True, note="animated shrink 30 ms later")
    confirm = tr.key("c")
    tr.insert(end + 200, confirm, 132, note="confirmation card")
    tr.resize(end + 2200, confirm, 44, note="approved: the card collapses to one line")
    tr.expect_mode("pinned_bottom", 200, end + 3000)
    traces.append(tr)

    tr = Trace("ai-chat-send-mid-stream", "The user sends while a long reply streams (0.95 s in), then two sends 180 ms apart, then a five-line message whose send collapses the input (viewport grows by 72 pt) in the same frame.", ["G10", "G11"], seed=13)
    tr.expect_mode("pinned_bottom", 0, 9000)
    turn(tr, 300, "Write a long answer", LONG, seed=13, expect=False)
    turn(tr, 1250, "Meanwhile, one more thing", SHORT[:80], seed=14, expect=False)
    turn(tr, 5200, "First question", SHORT, seed=15, expect=False)
    turn(tr, 5380, "And a second one", SHORT[:90], seed=16, expect=False)
    tr.set_viewport(7600, height=VIEWPORT - 72, note="input grows to five lines")
    turn(tr, 8000, "Line one\nLine two\nLine three\nLine four\nLine five", SHORT[:100], seed=17, viewport_after=VIEWPORT, expect=False)
    traces.append(tr)

    tr = Trace("ai-chat-scroll-up-mid-stream", "The user scrolls up 320 pt with the wheel while the reply streams; the reply, the card under it and a widget keep changing while the user reads (visible rows must not move); then the user taps scroll-to-bottom while growth continues, and the animation must retarget to the moving bottom.", ["G12", "G13", "G1"], history=20, seed=21)
    tr.expect_mode("pinned_bottom", 0, 1400)
    asked, reply, end = turn(tr, 300, "Read while it streams", LONG, tools_mid=("web_search",), seed=21, expect=False)
    tr.scroll(1400, 320, 250, note="user scrolls up")
    tr.expect_mode("stable", 1700, 3600)
    tr.scroll_to_bottom(3600, 300, note="scroll-to-bottom button while the reply grows")
    tr.expect_mode("pinned_bottom", 3900, end + 600)
    traces.append(tr)

    tr = Trace("ai-chat-scroll-overlap", "Scroll animations overlapping updates: a scroll-to-bottom from 2000 pt up whose 400 ms animation sees an insert and growth; a trackpad fling started 80 ms after a send; an elastic overscroll past the bottom during which a row is inserted.", ["G12", "G14"], history=40, seed=31)
    tr.scroll(200, 2000, 300, kind="wheel", note="user reads far above")
    tr.expect_mode("stable", 600, 1000)
    tr.scroll_to_bottom(1000, 400, note="scroll-to-bottom from far away")
    asked, reply, end = turn(tr, 1150, "Answer during the scroll", LONG[:600], seed=31, expect=False)
    tr.expect_mode("pinned_bottom", 1500, end)
    q, r, end2 = turn(tr, end + 300, "Flick right after sending", LONG[:500], seed=32, expect=False)
    tr.scroll(end + 380, -140, 150, kind="fling", note="fling toward the bottom 80 ms after the send")
    tr.scroll(end2 + 200, -90, 200, kind="overscroll", note="rubber band past the bottom")
    late = tr.key("s")
    tr.insert(end2 + 260, late, 38, note="row inserted during the elastic bounce")
    tr.expect_mode("pinned_bottom", end2 + 700, end2 + 1500)
    traces.append(tr)

    tr = Trace("ai-chat-stop-finish-rich", "Stop generation trims the partial reply (shrink) and appends a stopped card; the next reply finishes by switching to the rich page view (+96 pt in one step), and the previous row loses its tail spacing when the next message groups with it.", ["G15", "G16"], seed=41)
    asked, reply, end = turn(tr, 300, "Start and then stop", LONG, seed=41, expect=False)
    stop_at = 1600
    tr.events = [e for e in tr.events if e["t_ms"] < stop_at or e.get("key") not in (reply, "spacer")]
    tr.resize(stop_at, reply, 90, note="stop: the partial reply is trimmed")
    stopped = tr.key("w")
    tr.insert(stop_at + 1, stopped, card_height(0, done=True), note="stopped card")
    tr.expect_mode("pinned_bottom", 300, stop_at + 800)
    asked, reply, end = turn(tr, stop_at + 1200, "Plan a trip for eight days", PLAN, seed=42, finish_page=96, expect=False)
    tr.expect_mode("pinned_bottom", stop_at + 1200, end + 600)
    follow = tr.key("r")
    tr.insert(end + 800, follow, text_height(SHORT[:60]), note="a follow-up from the agent")
    tr.resize(end + 800, reply, tr.heights[reply] - 6, note="grouping removes the tail spacing of the row above")
    tr.expect_mode("pinned_bottom", end + 800, end + 1600)
    traces.append(tr)

    tr = Trace("ai-chat-load-earlier", "The user reads in the middle of a long history while a reply streams at the bottom; older messages load at the top (24 rows), and compaction removes 8 rows above the reader and grows the 'Show earlier' pill row by 36 pt in the same update.", ["G1", "G17"], history=30, seed=51)
    tr.scroll(100, 900, 300, note="user reads older messages")
    turn(tr, 300, "Keep writing", LONG, seed=51, expect=False)
    for index in range(24):
        key = "old%d" % index
        tr.rows.insert(0, key)
        tr.heights[key] = text_height(LONG[: 60 + index * 17 % 200])
    tr.emit(1500, "insert_many", at="top", rows=[{"key": "old%d" % i, "height": tr.heights["old%d" % i]} for i in reversed(range(24))], anim=False, note="load more")
    pill = "pill"
    tr.insert(2600, pill, 1, at="top", anim=False, note="compaction pill, collapsed")
    for index in range(8):
        tr.remove(3000, "h%d" % index, style="dissolve", note="compaction hides earlier messages")
    tr.resize(3000, pill, 37, note="the pill grows upward into the removed rows' place")
    tr.expect_mode("stable", 500, 6000)
    traces.append(tr)

    tr = Trace("ai-chat-activity-merge", "Activity runs merge: a background-task card appended under a turn's card is merged into the first card in the next publish (remove + resize in one update); the pinned running-task bar appears (top inset +44) and goes.", ["G4", "G10"], seed=61)
    asked, reply, end = turn(tr, 300, "Run it in the background", "", tools=("terminal",), seed=61, silent=True)
    second = tr.key("w")
    tr.insert(1500, second, card_height(1), note="background task card")
    tr.remove(1550, second, anim=False, note="merged into the first card")
    tr.resize(1550, "r2", card_height(2), note="merged card sums the steps")
    tr.set_viewport(1700, height=VIEWPORT - 44, note="pinned running-task bar appears")
    tr.set_viewport(3300, height=VIEWPORT, note="pinned bar goes")
    tr.expect_mode("pinned_bottom", 300, 4000)
    traces.append(tr)

    tr = Trace("ai-chat-panel-resize", "The floating assistant panel (same ChatController and list) is resized live by its edge while a reply streams: width and height change every 16 ms for 600 ms and every row rewraps.", ["G18"], seed=71, viewport=520, width=360)
    asked, reply, end = turn(tr, 300, "Resize me while you answer", LONG[:900], seed=71, expect=False)
    for frame in range(38):
        t = 900 + frame * 16
        tr.set_viewport(t, height=520 + frame * 4, width=360 + frame * 5, note="live panel resize" if frame == 0 else None)
    tr.expect_mode("pinned_bottom", 300, end)
    traces.append(tr)

    tr = Trace("ai-chat-reading-space", "The AI chat's reading space (ChatReadingSpace): the sent message rises to the top and stays still while the reply grows below it into a spacer row that shrinks by the same amount; once the reply fills the space the list follows the bottom. The spacer is an ordinary trailing row whose height the host sets, so the trace carries it.", ["G5", "G6"], reading=True, seed=81)
    turn(tr, 300, "Tell me everything", LONG, tools=("web_search",), seed=81)
    turn(tr, 9000, "And one more", SHORT, seed=82)
    traces.append(tr)

    tr = Trace("ai-chat-reading-space-send-mid-stream", "Reading space with a second send while the first reply streams: the anchor passes to the new message and the spacer jumps back up in the same update as the insert.", ["G5", "G11"], reading=True, seed=83)
    turn(tr, 300, "Write a long answer", LONG, seed=83)
    turn(tr, 1250, "Meanwhile, one more thing", SHORT[:80], seed=84)
    traces.append(tr)

    rand = Rand(2026)
    tr = Trace("ai-chat-session", "A 40 s session mixing the patterns above (seed 2026): plain and markdown turns with tools, widgets, sends mid-stream, reading up and coming back.", ["G1", "G2", "G3", "G4", "G6", "G12"], history=16, seed=2026)
    t = 300
    answers = [SHORT, LONG[:700], MIXED, PLAN, LONG]
    for index in range(7):
        answer = answers[rand.next(len(answers))]
        tools = ("terminal",) * rand.next(3)
        mid = ("web_search",) if rand.next(3) == 0 else ()
        asked, reply, end = turn(tr, t, "Question %d" % (index + 1), answer, tools=tools, tools_mid=mid, seed=100 + index, expect=False)
        if rand.next(3) == 0:
            tr.scroll(t + 900, 200 + rand.next(300), 250, note="user scrolls up")
            tr.expect_mode("stable", t + 1200, t + 2200)
            tr.scroll_to_bottom(t + 2200, 300)
            tr.expect_mode("pinned_bottom", t + 2500, end)
        else:
            tr.expect_mode("pinned_bottom", t, end)
        t = end + 400 + rand.next(1500) if rand.next(2) else t + 900 + rand.next(800)
    traces.append(tr)

    return traces


def respace(trace):
    if not trace.reading:
        return
    events = [e for e in trace.events if e.get("key") != "spacer"]
    rows = [r["key"] for r in trace.initial]
    heights = {r["key"]: r["height"] for r in trace.initial}
    viewport = trace.list_viewport if hasattr(trace, "list_viewport") else VIEWPORT
    anchor = None
    spacer = heights.get("spacer", 0)
    exhausted = {}
    out = []
    index = 0
    while index < len(events):
        t = events[index]["t_ms"]
        group = []
        while index < len(events) and events[index]["t_ms"] == t:
            group.append(events[index])
            index += 1
        for event in group:
            op, key = event["op"], event.get("key")
            if op == "insert":
                if "after" in event:
                    rows.insert(rows.index(event["after"]) + 1, key)
                elif "before" in event:
                    rows.insert(rows.index(event["before"]), key)
                elif event.get("at") == "top":
                    rows.insert(0, key)
                else:
                    rows.insert(len(rows) - 1, key)
                heights[key] = event["height"]
                if key.startswith("q"):
                    anchor = key
            elif op == "insert_many":
                for offset, row in enumerate(event["rows"]):
                    rows.insert(offset, row["key"])
                    heights[row["key"]] = row["height"]
            elif op in ("resize", "reload"):
                heights[key] = event["height"]
            elif op == "remove":
                rows.remove(key)
                if anchor == key:
                    anchor = None
            elif op == "viewport":
                viewport = event.get("viewport_height", viewport)
                for k, h in event.get("heights", {}).items():
                    heights[k] = h
        out.extend(group)
        if anchor is None or anchor not in rows:
            continue
        below = sum(heights[k] for k in rows[rows.index(anchor):-1])
        required = max(0, viewport - GAP - below)
        if required == 0:
            exhausted[anchor] = t
            anchor = None
        if required != spacer:
            spacer = required
            heights["spacer"] = required
            out.append({"t_ms": t, "op": "resize", "key": "spacer", "height": required, "anim": True, "note": "reading space"})
    trace.events = out
    trace.exhausted = exhausted


def clip_reading(trace):
    reading = sorted([e for e in trace.expect if e["mode"] == "reading_anchor"], key=lambda e: e["from_ms"])
    result = [e for e in trace.expect if e["mode"] != "reading_anchor"]
    for index, entry in enumerate(reading):
        end = entry["to_ms"]
        if index + 1 < len(reading):
            end = min(end, reading[index + 1]["from_ms"])
        filled = trace.exhausted.get(entry["key"])
        if filled is not None and filled < end:
            result.append(dict(entry, to_ms=filled))
            result.append({"mode": "pinned_bottom", "from_ms": filled, "to_ms": end})
        else:
            result.append(dict(entry, to_ms=end))
    trace.expect = sorted(result, key=lambda e: (e["from_ms"], e["mode"]))


def validate(trace):
    rows = [r["key"] for r in trace.initial]
    seen = set()
    for event in trace.events:
        if "key" in event:
            pair = (event["t_ms"], event["key"])
            assert pair not in seen, (trace.name, event)
            seen.add(pair)
    for event in sorted(trace.events, key=lambda e: e["t_ms"]):
        op = event["op"]
        key = event.get("key")
        if op == "insert":
            assert key not in rows, (trace.name, event)
            rows.append(key)
        elif op == "insert_many":
            for row in event["rows"]:
                assert row["key"] not in rows, (trace.name, event)
                rows.append(row["key"])
        elif op in ("resize", "reload", "remove"):
            assert key in rows, (trace.name, event)
            if op == "remove":
                rows.remove(key)


def main():
    for trace in build():
        trace.events.sort(key=lambda e: e["t_ms"])
        respace(trace)
        clip_reading(trace)
        validate(trace)
        document = {
            "format": "loom-list-trace/1",
            "name": trace.name,
            "source": "packages/AIAssistantUI AIAssistantChatContents (generated by ai-chat-traces.py)",
            "description": trace.description,
            "glitches": trace.glitches,
            "list": {"anchor": "bottom", "width": WIDTH if trace.name != "ai-chat-panel-resize" else 360, "viewport_height": VIEWPORT if trace.name != "ai-chat-panel-resize" else 520, "initial_scroll": "bottom"},
            "initial": trace.initial,
            "events": trace.events,
            "expect": trace.expect,
        }
        path = os.path.join(OUT, trace.name + ".json")
        with open(path, "w") as handle:
            handle.write(json.dumps(document, indent=1, ensure_ascii=False) + "\n")
        print("%s: %d events" % (trace.name, len(trace.events)))


if __name__ == "__main__":
    main()
