# Recipes

Three complex screens, each built only from the primitives in the reference topics: a chat thread, a media grid with selection and a viewer, and a profile with a collapsing header and an edit sheet. Each starts with the primitives it combines, why, and where they are documented. Read them to see how the pieces fit; copy one when your screen is close to it.

[Chat thread](#chat-thread) · [Media grid with selection and a viewer](#media-grid-with-selection-and-a-viewer) · [Profile with a collapsing header](#profile-with-a-collapsing-header) · [Running the recipes](#running-the-recipes)

Each recipe is a screen, a test file and a mock file in `Sources/LoomCompiler/Docs/recipes/`. They pass `loomc check` with no warnings and `loomc test` at `app`, `user` and `untrusted` trust, and they need no host.

## Chat thread

`chat.recipe.loom`. The messages (`id`, `sender`, `out`, `text`, `day`, `quote`, `reactions`) come from the mock file; the host sends new ones through `on received(message)` and handles `send` and `copy`.

| Primitive | Used for | Reference |
|---|---|---|
| `ScrollView(anchor: .bottom)` with a lazy `List` | opens at the newest message and stays pinned while the user is at the bottom | `lists`, ScrollView |
| `messages[i - 1]`, `messages[i + 1]` in the row | day separators and the last message of a sender's group, with no extra data | `lists`, Sections and sticky headers |
| `.geometry($thread)` and `thread.fromBottom` | the jump button and the unread count | `lists`, ScrollView |
| `scroll.to("thread", "bottom")` | the jump, and scrolling after a send | `lists`, ScrollView |
| `withAnimation` and `.transition("grow@0.9|shrink@0.9")` on the row | appended and deleted messages animate | `animation`, Lists and structure |
| `.onMenu` with `rootX`, `rootY`, the root's `.geometry($screen)` | a menu at the pointer, kept inside the window | `overlays`, Menu at the pointer |
| `TextField(…).lineLimit(5)` with `.onTap` | a composer that grows and sends on Return | `controls`, TextField |
| `on key(name)` | Escape closes the menu or the reply bar, End jumps down | `input`, Keys |
| `.aboveNatives()` on the menu | the menu covers the composer | `overlays`, Rules |

```loom
import scroll

state messages = []
state draft = ""
state replyTo = 0
state menu = ["id": 0, "x": 0, "y": 0]
state thread = ["fromBottom": 0]
state screen = ["width": 400, "height": 640]
state unread = 0
state nextId = 1000

func message(id) = first(filter(messages, m => m.id == id))

func sendDraft() {
    let text = trim(draft)
    let quote = replyTo == 0 ? "" : message(replyTo).text
    withAnimation(0.25) {
        messages.append(["id": nextId, "sender": "You", "out": true, "text": text, "day": "Today", "quote": quote, "reactions": []])
        nextId += 1
        draft = ""
        replyTo = 0
    }
    scroll.to("thread", "bottom")
    emit("send", text, quote)
}

func jumpToBottom() {
    unread = 0
    scroll.to("thread", "bottom")
}

func closeMenu() { withAnimation(0.2) { menu.id = 0 } }

on received(message) {
    withAnimation(0.25) { messages.append(message) }
    if thread.fromBottom > 40 { unread += 1 }
}

on key(name) {
    if name == "escape" && menu.id != 0 { closeMenu() }
    else if name == "escape" && replyTo != 0 { withAnimation(0.2) { replyTo = 0 } }
    else if name == "end" { jumpToBottom() }
}

ZStack {
    VStack(spacing: 0) {
        ZStack(alignment: .bottomTrailing) {
                ScrollView(anchor: .bottom) {
                    List(spacing: 0) {
                        for m, i in messages key m.id {
                            let newDay = i == 0 || m.day != messages[i - 1].day
                            let last = i == count(messages) - 1 || messages[i + 1].sender != m.sender || messages[i + 1].day != m.day
                            VStack(spacing: 4) {
                                if newDay {
                                    Text(m.day).font(.caption).bold().color(.secondary).padding(h: 10, v: 4).background(.surface).cornerRadius(10).padding(v: 6)
                                }
                                HStack(spacing: 6, alignment: .bottom) {
                                    if m.out { Spacer() }
                                    if !m.out && last {
                                        ZStack { Circle().fill(.accent, opacity: 0.2); Text(substring(m.sender, 0, 1)).bold().color(.accent) }.frame(width: 28, height: 28)
                                    } else if !m.out {
                                        Spacer().frame(width: 28, height: 1)
                                    }
                                    VStack(spacing: 4, alignment: .leading) {
                                        if m.quote != "" {
                                            Text(m.quote).font(.caption).lineLimit(1).color(m.out ? .accentText : .accent)
                                                .padding(leading: 8).border(m.out ? .accentText : .accent, leading: 2).id("quote-\(m.id)")
                                        }
                                        Text(m.text).color(m.out ? .accentText : .text)
                                    }.padding(h: 12, v: 8).frame(maxWidth: 280).background(m.out ? .accent : .card).cornerRadius(16)
                                        .onMenu { withAnimation(0.2) { menu = ["id": m.id, "x": rootX, "y": rootY] } }.id("bubble-\(m.id)")
                                    if !m.out { Spacer() }
                                }.fillWidth()
                                if count(m.reactions) > 0 {
                                    HStack(spacing: 4) {
                                        if m.out { Spacer() }
                                        for r in slice(m.reactions, 0, 4) key r { Text(r).padding(h: 8, v: 2).background(.card).cornerRadius(10) }
                                        if !m.out { Spacer() }
                                    }.padding(leading: m.out ? 0 : 34).fillWidth()
                                }
                            }.padding(h: 10, top: 2, bottom: last ? 8 : 0).fillWidth().transition("grow@0.9|shrink@0.9").id("m-\(m.id)")
                        }
                    }
                }.geometry($thread).onChange { if thread.fromBottom <= 40 { unread = 0 } }.grow().id("thread")
            if thread.fromBottom > 40 {
                Button {
                    ZStack(alignment: .topTrailing) {
                        ZStack { Circle().fill(.card); Image("chevron.down").frame(width: 14, height: 14) }.frame(width: 36, height: 36).margin(top: 8, trailing: 4)
                        if unread > 0 { Text("\(unread)").font(.caption).bold().color(.accentText).padding(h: 6, v: 1).background(.accent).cornerRadius(9).id("unread") }
                    }
                }.onTap { jumpToBottom() }.accessibilityLabel("Jump to bottom").margin(12).transition(.fade).id("jump")
            }
        }.grow()
        if replyTo != 0 {
            HStack(spacing: 8) {
                VStack(spacing: 2, alignment: .leading) {
                    Text("Reply to \(message(replyTo).sender)").font(.caption).bold().color(.accent)
                    Text(message(replyTo).text).font(.caption).lineLimit(1).color(.secondary)
                }.padding(leading: 8).border(.accent, leading: 2).grow()
                Button { Image("xmark") }.onTap { withAnimation(0.2) { replyTo = 0 } }.accessibilityLabel("Cancel reply").id("reply-close")
            }.padding(h: 12, v: 8).background(.card).transition(.fade).id("reply-bar")
        }
        HStack(spacing: 8, alignment: .bottom) {
            TextField("Message", text: $draft).onTap { if trim(draft) != "" { sendDraft() } }
                .lineLimit(5).padding(h: 4).background(.surface).cornerRadius(18).grow()
                .accessibilityLabel("Message").id("composer")
            Button { Image("arrow.up").color(.accentText) }.onTap { sendDraft() }.disabled(trim(draft) == "")
                .frame(width: 36, height: 36).background(.accent).cornerRadius(18).accessibilityLabel("Send").id("send")
        }.padding(10).background(.card)
    }.background(.groupedBackground)
    if menu.id != 0 {
        ZStack(alignment: .topLeading) {
            Rect().fill(.overlay).fillWidth().fillHeight().onTap { closeMenu() }
            VStack(spacing: 0, alignment: .leading) {
                Button("Reply") { withAnimation(0.2) { replyTo = menu.id; menu.id = 0 } }.fillWidth().background(.clear).color(.text).id("menu-reply")
                Button("Copy") { emit("copy", message(menu.id).text); closeMenu() }.fillWidth().background(.clear).color(.text).id("menu-copy")
                Button("Delete") { withAnimation(0.25) { messages = filter(messages, x => x.id != menu.id); menu.id = 0 } }.fillWidth().background(.clear).color(.red).id("menu-delete")
            }.padding(6).frame(width: 220).background(.card).cornerRadius(12)
                .offset(x: clamp(menu.x, 8, screen.width - 228), y: clamp(menu.y, 8, screen.height - 140)).id("menu")
        }.fillWidth().fillHeight().transition(.fade).aboveNatives()
    }
}.geometry($screen)
```

`chat.recipe.test.loom`, two of its tests:

<!-- fragment -->
```loom
test "Send needs text; sending appends and stays pinned to the bottom" {
    set(draft: "   ")
    expect(element("send").disabled)
    type("composer", "Hello")
    tap("send")
    expectEvent("send", args: ["Hello", ""])
    expect(state("draft") == "" && element("m-1000").visible)
    expect(element("m-1000").frame.y + element("m-1000").frame.height == element("thread").frame.y + element("thread").frame.height)
}
test "scrolled up: new messages count, the jump button returns to the bottom" {
    scroll(-1500, id: "thread")
    expect(state("thread").fromBottom > 1000 && element("jump").visible)
    handle("received", args: [["id": 121, "sender": "Sam", "out": false, "text": "Hi", "day": "Today", "quote": "", "reactions": []]])
    expect(element("unread").text == "1" && !element("m-121").visible)
    tap("jump")
    expect(element("m-121").visible && !element("jump").exists && state("unread") == 0)
}
```

## Media grid with selection and a viewer

`media.recipe.loom`. The items (`id`, `video`, `duration`, `hue`) and the files come from the mock file; the host handles `forward` and `delete`.

| Primitive | Used for | Reference |
|---|---|---|
| `.geometry($size)` and `columns(size.width)` | 3, 4 or 5 columns by width, in one grid with one set of ids | `layout`, geometry |
| `LazyGrid` of `frame(width: "100%").aspect(1)` tiles | a lazy grid of square tiles | `lists`, LazyGrid; `layout`, aspect |
| `selected` as a list of ids, `contains` and `filter` | selection mode, Select all, the action bar | `state`, Editing an item of a list |
| `matchedGeometry("media-\(id)")` on the tile and the viewer | the photo grows out of its tile and back | `animation`, Shared elements |
| A full-size `if viewing != 0` branch | the viewer is an overlay over the grid | `overlays`, Rules |
| `on key(name)` | Left and Right step, Escape closes | `input`, Keys |
| `Segments(binding:)` and `select` in tests | Media and Files tabs | `controls`, Segments |

```loom
state items = []
state files = []
state tab = 0
state selecting = false
state selected = []
state viewing = 0
state size = ["width": 0, "height": 0]

func toggle(id) { selected = contains(selected, id) ? filter(selected, x => x != id) : selected + [id] }
func open(id) { withAnimation(0.3) { viewing = id } }
func step(by) { viewing = clamp(viewing + by, 1, count(items)) }
func columns(width) = width >= 800 ? 5 : (width >= 500 ? 4 : 3)

on key(name) {
    if viewing != 0 && name == "left" { step(-1) }
    if viewing != 0 && name == "right" { step(1) }
    if viewing != 0 && name == "escape" { withAnimation(0.3) { viewing = 0 } }
}

component Tile(it) {
    ZStack(alignment: .topTrailing) {
        if viewing != it.id {
            Rect().fill(hsl(it.hue, 45, 62)).frame(width: "100%").aspect(1).matchedGeometry("media-\(it.id)")
        } else {
            Rect().fill(.surface).frame(width: "100%").aspect(1)
        }
        if it.video {
            VStack { Spacer(); Text(it.duration).font(.caption).bold().color(.white).padding(h: 5, v: 1).background(.black, opacity: 0.5).cornerRadius(6).margin(4) }.fillWidth().fillHeight().alignment(.leading)
        }
        if selecting {
            ZStack {
                Circle().fill(contains(selected, it.id) ? .accent : color(.black, opacity: 0.25)).border(.white, 1.5)
                if contains(selected, it.id) { Image("checkmark").color(.white).frame(width: 10, height: 10) }
            }.frame(width: 22, height: 22).margin(6)
        }
    }.onTap { if selecting { toggle(it.id) } else { open(it.id) } }.accessibilityLabel(it.video ? "Video \(it.id)" : "Photo \(it.id)").id("tile-\(it.id)")
}

ZStack {
    VStack(spacing: 0) {
        HStack(spacing: 12) {
            Text(selecting ? "\(count(selected)) selected" : "Shared media").font(.headline).id("title")
            Spacer()
            if selecting {
                Button(count(selected) == count(items) ? "Deselect all" : "Select all") {
                    selected = count(selected) == count(items) ? [] : map(items, it => it.id)
                }.background(.clear).color(.accent).id("select-all")
            }
            Button(selecting ? "Done" : "Select") { withAnimation(0.25) { selecting = !selecting; selected = [] } }.background(.clear).color(.accent).id("select")
        }.padding(h: 16, v: 10)
        Segments(titles: ["Media", "Files"], binding: $tab).padding(bottom: 8).id("tabs")
        if tab == 0 {
            ScrollView {
                LazyGrid(columns: columns(size.width), spacing: 2, rowSpacing: 2) {
                    for it in items key it.id { Tile(it: it) }
                }.fillWidth().id("grid")
            }.geometry($size).grow().id("media")
        } else {
            ScrollView {
                List(spacing: 0) {
                    for f in files key f.id {
                        HStack(spacing: 12) {
                            Image("doc.fill").color(.accent).frame(width: 28, height: 28)
                            VStack(spacing: 2, alignment: .leading) { Text(f.name); Text(f.size).font(.caption).color(.secondary) }
                            Spacer()
                        }.padding(h: 16, v: 8).fillWidth().id("file-\(f.id)")
                    }
                }
            }.grow().id("files")
        }
        if selecting && count(selected) > 0 {
            HStack(spacing: 12) {
                Button("Forward") { emit("forward", selected) }.grow().id("forward")
                Button("Delete") { emit("delete", selected); withAnimation(0.25) { selecting = false; selected = [] } }.background(.red).grow().id("delete")
            }.padding(12).background(.card).transition(.slide).id("actions")
        }
    }.background(.groupedBackground)
    if viewing != 0 {
        ZStack {
            Rect().fill(.black).fillWidth().fillHeight()
            Rect().fill(hsl(first(filter(items, it => it.id == viewing)).hue, 45, 62)).frame(width: "100%").aspect(1).matchedGeometry("media-\(viewing)").id("viewer-media")
            VStack {
                HStack {
                    Button { Image("xmark").color(.white) }.onTap { withAnimation(0.3) { viewing = 0 } }.background(.clear).accessibilityLabel("Close").id("viewer-close")
                    Spacer()
                    Text("\(viewing) of \(count(items))").color(.white).id("viewer-title")
                    Spacer()
                }.padding(12)
                Spacer()
                HStack {
                    Button { Image("chevron.left").color(.white) }.onTap { step(-1) }.background(.clear).accessibilityLabel("Previous").id("viewer-previous")
                    Spacer()
                    Button { Image("chevron.right").color(.white) }.onTap { step(1) }.background(.clear).accessibilityLabel("Next").id("viewer-next")
                }.padding(12)
            }
        }.fillWidth().fillHeight().transition(.fade).id("viewer")
    }
}
```

`media.recipe.test.loom`, two of its tests:

<!-- fragment -->
```loom
test "four columns from 500 pt" {
    scenario("w500")
    expect(state("size").width == 500)
    expect(element("tile-4").frame.y == element("tile-1").frame.y && element("tile-5").frame.y > element("tile-1").frame.y)
}
test "the viewer opens on a tile, steps and closes" {
    tap("tile-5")
    expect(element("viewer-title").text == "5 of 300")
    tap("viewer-next")
    key("right")
    expect(element("viewer-title").text == "7 of 300")
    key("escape")
    expect(!element("viewer").exists && element("tile-7").visible)
}
```

## Profile with a collapsing header

`profile.recipe.loom`. The host sets `name`, `bio` and `username` and handles `copy` and `save`.

| Primitive | Used for | Reference |
|---|---|---|
| `ScrollView(offset: $scrollY)` and `p(scrollY)` | the header's height, the avatar's size and the fading buttons follow the scroll with no animation | `lists`, ScrollView; `animation`, Gesture- and scroll-driven motion |
| `.sticky()` on the first row of the `List` | the tabs pin under the header | `lists`, sticky |
| `lineLimit(bioOpen ? 0 : 2)` | a bio that expands | `text`, Font and lines |
| `after(1.5)` kept in `toastJob` | a toast that a second copy restarts | `state`, Timers; `overlays`, Toast with a timer |
| An `if editing` sheet with draft slots | edit without touching the saved values | `overlays`, Sheet |
| An `if discarding` dialog with `.aboveNatives()` | Cancel with unsaved edits asks first, above the sheet's fields | `overlays`, Rules |
| `on key(name)` | Escape closes the topmost overlay first | `input`, Keys |

```loom
state name = "Alex Morgan"
state bio = "Product designer. Coffee, cameras and long walks; based in Lisbon and happy to talk about type, motion, tools and the small details that make an interface feel calm."
state username = "alexmorgan"
state scrollY = 0
state bioOpen = false
state toast = false
state toastJob = nil
state tab = 0
state editing = false
state draftName = ""
state draftBio = ""
state discarding = false
state rows = [["id": 0, "tabs": true]] + map(range(60), i => ["id": i + 1, "tabs": false])

func p(y) = clamp(y / 140, 0, 1)
func edit() {
    draftName = name
    draftBio = bio
    withAnimation(0.25) { editing = true }
}
func cancel() {
    if draftName != name || draftBio != bio { withAnimation(0.2) { discarding = true } } else { withAnimation(0.25) { editing = false } }
}

on key(name) {
    if name == "escape" && discarding { withAnimation(0.2) { discarding = false } }
    else if name == "escape" && editing { cancel() }
}

component Action(title, icon) {
    VStack(spacing: 4) { Image(icon).color(.accent).frame(width: 18, height: 18); Text(title).font(.caption).color(.accent) }
        .padding(v: 8).fillWidth().background(.surface).cornerRadius(10)
}

ZStack {
    VStack(spacing: 0) {
        VStack(spacing: 6) {
            HStack { Spacer(); Button("Edit") { edit() }.background(.clear).color(.accent).id("edit") }.frame(height: 32)
            Circle().fill(.accent, opacity: 0.25).frame(width: 88 - 64 * p(scrollY), height: 88 - 64 * p(scrollY)).id("avatar")
            Text(name).font(.headline).id("name")
            Text("online").font(.caption).color(.secondary).opacity(1 - p(scrollY))
            HStack(spacing: 8) { Action(title: "Message", icon: "message"); Action(title: "Mute", icon: "bell.slash"); Action(title: "Call", icon: "phone") }
                .opacity(1 - p(scrollY)).padding(h: 16, top: 4)
            Spacer()
        }.frame(height: 248 - 160 * p(scrollY)).fillWidth().clip().background(.card).id("header")
        ScrollView(offset: $scrollY) {
            VStack(spacing: 0, alignment: .leading) {
                VStack(spacing: 2, alignment: .leading) {
                    Text(bio).lineLimit(bioOpen ? 0 : 2).id("bio")
                    if !bioOpen { Text("more").color(.accent).onTap { withAnimation(0.2) { bioOpen = true } }.id("bio-more") }
                    Text("Bio").font(.caption).color(.secondary)
                }.padding(h: 16, v: 10).fillWidth()
                VStack(spacing: 2, alignment: .leading) {
                    Text("@\(username)").color(.accent)
                    Text("Username").font(.caption).color(.secondary)
                }.padding(h: 16, v: 10).fillWidth().onTap {
                    emit("copy", "@\(username)")
                    withAnimation(0.2) { toast = true }
                    toastJob.cancel()
                    toastJob = after(1.5) { withAnimation(0.2) { toast = false } }
                }.id("username")
                List(spacing: 0) {
                    for r in rows key r.id {
                        if r.tabs {
                            HStack(spacing: 0) {
                                for t, i in ["Media", "Links", "Voice"] key i {
                                    Text(t).bold(tab == i).color(tab == i ? .accent : .secondary).textAlign(.center).padding(v: 10).fillWidth().onTap { tab = i }.id("tab-\(i)")
                                }
                            }.fillWidth().background(.card).border(.separator, bottom: 1).sticky().id("tabs")
                        } else {
                            Text("\(["Photo", "Link", "Voice message"][tab]) \(r.id)").padding(h: 16, v: 12).fillWidth().id("row-\(r.id)")
                        }
                    }
                }
            }
        }.grow().id("scroll")
    }.background(.groupedBackground)
    if toast {
        VStack { Spacer(); Text("Username copied").color(.white).padding(h: 14, v: 8).background(.black, opacity: 0.75).cornerRadius(16).margin(bottom: 24) }
            .fillWidth().fillHeight().transition(.fade).id("toast")
    }
    if editing {
        ZStack {
            Rect().fill(.overlay).fillWidth().fillHeight()
            VStack(spacing: 12, alignment: .leading) {
                HStack {
                    Button("Cancel") { cancel() }.background(.clear).color(.accent).id("edit-cancel")
                    Spacer()
                    Text("Edit profile").font(.headline)
                    Spacer()
                    Button("Done") { name = trim(draftName); bio = draftBio; emit("save", name, bio); withAnimation(0.25) { editing = false } }
                        .disabled(trim(draftName) == "").background(.clear).color(.accent).id("edit-done")
                }
                TextField("Name", text: $draftName).accessibilityLabel("Name").padding(h: 8, v: 6).background(.surface).cornerRadius(8).id("edit-name")
                TextField("Bio", text: $draftBio).accessibilityLabel("Bio").padding(h: 8, v: 6).background(.surface).cornerRadius(8).id("edit-bio")
            }.padding(16).frame(width: 340).background(.card).cornerRadius(14)
        }.fillWidth().fillHeight().transition(.fade).id("sheet")
    }
    if discarding {
        ZStack {
            Rect().fill(.overlay).fillWidth().fillHeight()
            VStack(spacing: 12) {
                Text("Discard changes?").font(.headline)
                HStack(spacing: 12) {
                    Button("Keep editing") { withAnimation(0.2) { discarding = false } }.background(.surface).color(.text).id("discard-keep")
                    Button("Discard") { withAnimation(0.2) { discarding = false; editing = false } }.background(.red).id("discard-confirm")
                }
            }.padding(20).background(.card).cornerRadius(14)
        }.fillWidth().fillHeight().aboveNatives().transition(.fade).id("discard")
    }
}
```

`profile.recipe.test.loom`, two of its tests:

<!-- fragment -->
```loom
test "the header collapses as the list scrolls" {
    expect(element("header").frame.height == 248 && element("avatar").frame.width == 88)
    scroll(70, id: "scroll")
    expect(state("scrollY") == 70)
    expect(element("header").frame.height == 168 && element("avatar").frame.width == 56)
    scroll(430, id: "scroll")
    expect(element("header").frame.height == 88 && element("avatar").frame.width == 24)
}
test "Cancel with unsaved edits asks before discarding" {
    tap("edit")
    tap("edit-cancel")
    expect(!element("sheet").exists && !element("discard").exists)
    tap("edit")
    type("edit-bio", "!")
    tap("edit-cancel")
    expect(element("discard").visible)
    tap("discard-keep")
    expect(element("sheet").visible)
    tap("edit-cancel")
    tap("discard-confirm")
    expect(!element("sheet").exists && !contains(state("bio"), "!"))
}
```

## Running the recipes

Copy a recipe's three files into a folder and run:

```sh
loomc check .
loomc test .
loomc shot chat.recipe.loom --all shots/
```

The mock files have a `dark` scenario and one scenario per state: `reply` and `scrolled` (chat), `selecting`, `viewer`, `w500` and `w800` (media), `collapsed`, `edit` and `discard` (profile).
