import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let developerPages: [LoomGalleryPage] = toolIDs.map { id, tool in
        let fixture = developerFixture(tool)
        let source = """
        title "\(tool.title)"
        \(fixture.declarations)

        ScrollView {
            VStack(spacing: 16, alignment: .leading) {
                Text("\(tool.title)").font(.largeTitle)
                Text("\(tool.help)").font(.body).color(.secondary)
                VStack(spacing: 12, alignment: .leading) {
                    \(fixture.body.replacingOccurrences(of: "\n", with: "\n            "))
                }.padding(16).fillWidth().background(.card).cornerRadius(14)
            }.padding(22).fillWidth()
        }.id("tools.scroll")
        """
        return LoomGalleryPage(id: "tools-" + id, title: tool.title, summary: fixture.summary, source: source)
    }

    private static func developerFixture(_ tool: LoomDemoTool) -> (summary: String, declarations: String, body: String) {
        switch tool {
        case .properties:
            return ("Pick a styled element", "", #"""
            Text("Element properties").font(.headline).id("tools.heading")
            HStack(spacing: 8) {
                Image("sf:cursorarrow.click").frame(width: 24, height: 24)
                Text("Pick this card").font(.title)
            }.padding(12).background(.accent).color("#ffffff").cornerRadius(8).id("tools.card")
            Text("The inspector follows the element you pick and points back to its source.").font(.caption)
            """#)
        case .state:
            return ("Edit a counter and a binding", "state count = 0\nstate enabled = true", #"""
            Text("Count: \(count)").font(.title).id("tools.count")
            HStack { Text("Enabled"); Toggle(isOn: $enabled).id("tools.enabled") }
            Button("Increment") { count += 1 }.id("tools.increment")
            """#)
        case .events, .journal, .replay:
            let summary = tool == .events ? "Emit an event from the preview" : tool == .journal ? "Trace a state write and event" : "Record two increments and export a test"
            return (summary, "state count = 0\nstate label = \"Draft\"", #"""
            Text("Count: \(count)").font(.title).id("tools.count")
            Button("Increment") { count += 1; emit("incremented", count) }.id("tools.increment")
            Button("Clear count") { count = 0; emit("cleared") }.id("tools.clear")
            TextField("Label", text: $label).id("tools.label")
            """#)
        case .tree:
            return ("Inspect nested and conditional nodes", "state expanded = false", #"""
            HStack(spacing: 8) {
                Circle().frame(width: 14, height: 14).color(.accent).id("tools.marker")
                Text("Parent stack").font(.headline).id("tools.parent")
            }.id("tools.stack")
            Button("Toggle details") { expanded = !expanded }.id("tools.expand")
            if expanded { Text("Dynamically inserted").id("tools.details") }
            """#)
        case .profile:
            return ("Measure layout with 500 lazy rows", "state rows = range(500)", #"""
            ScrollView {
                List(spacing: 4) {
                    for index in rows key index {
                        Text("Sample row \(index)").padding(6).fillWidth().background(.background)
                    }
                }
            }.frame(height: 180).id("tools.profile.list")
            Spacer().frame(height: 8)
            """#)
        case .presentation:
            return ("Try theme, locale, raster and overlays", "state loomDemoRTL = false\nstate sample = \"\"", #"""
            Text(l10n("LoomDemo.Tools.Localized")).font(.title).id("tools.localized")
            HStack(spacing: 12) {
                Text(loomDemoRTL ? "مرحبا" : "Aa").font(.title)
                Rect().frame(width: 48, height: 22).color(.accent)
                Text(loomDemoRTL ? "Aa" : "مرحبا").font(.title)
            }.id("tools.layout")
            TextField("Type here", text: $sample).id("tools.input")
            Text("Toggle Bounds or Perf, switch Day and Night, then select another locale.").font(.caption)
            """#)
        case .accessibility:
            return ("Inspect explicit VoiceOver labels", "state selected = false", #"""
            Text("Actions for a document").font(.headline).id("tools.ax.heading")
            Button("★") { selected = !selected }
                .accessibilityLabel(selected ? "Remove favorite" : "Add favorite")
                .accessibilityHelp("Changes the favorite status")
                .id("tools.ax.favorite")
            Text(selected ? "Favorited" : "Regular").id("tools.ax.status")
            """#)
        case .store:
            return ("Write a value and watch its key", "import store\nstate count = 0 from store.watch(\"tools.count\", 0)", #"""
            Text("Stored count: \(count)").font(.title).id("tools.store.count")
            Button("Write to store") { store.set("tools.count", count + 1) }.id("tools.store.write")
            Text("Set tools.count to another number in the pane to update this card.").font(.caption)
            """#)
        case .sources:
            return ("Restart a live clock subscription", "import time\nstate cadence = 500\nstate ticks = 0 from time.tick(cadence, 0)", #"""
            Text("Last clock value: \(ticks)").font(.title).id("tools.source.value")
            Button("Change interval") { cadence = cadence == 500 ? 1000 : 500 }.id("tools.source.rate")
            Text("The pane shows the updated source arguments and latest value.").font(.caption)
            """#)
        case .tasks:
            return ("Schedule a timer and suspend a call", "import time\nstate message = \"Idle\"", #"""
            Text(message).font(.title).id("tools.tasks.message")
            Button("Schedule timer") {
                message = "Timer pending"
                after(8) { message = "Timer completed" }
            }.id("tools.timer")
            Button("Start await", exclusive: true) {
                message = "Await pending"
                await time.sleep(8000)
                message = "Await completed"
            }.id("tools.await")
            """#)
        case .bytecode:
            return ("Read expression and action instructions", "state count = 2", #"""
            Text("The expression evaluates to \(count * 3)").font(.title).id("tools.bytecode.value")
            Button("Add two") { count += 2 }.id("tools.bytecode.add")
            Text("The Bytecode pane shows the instructions behind both operations.").font(.caption)
            """#)
        case .diagnostics:
            return ("Fix compiler-reported padding", "", #"""
            Text("This text has a fixed frame").frame(width: 240).padding(8).background(.background).id("tools.warning")
            Text("Apply the quick fix to move the padding outside the frame.").font(.caption)
            """#)
        case .snapshots:
            return ("Compare a changed card against its golden", "state changed = false", #"""
            Rect().frame(width: 124, height: 62).color(changed ? "#ef795d" : "#3d9ad6").cornerRadius(8).id("tools.sample")
            Button("Change color") { changed = !changed }.id("tools.snapshot.toggle")
            Text("Capture and set a golden, change the color, then capture and compare.").font(.caption)
            """#)
        case .agent:
            return ("Call loom_docs and inspect JSON", "", #"""
            Text("Run loom_docs").font(.title).id("tools.agent")
            Text("Leave the input as {} to list topics, or pass a topic such as language.").font(.caption)
            HStack(spacing: 8) { Image("sf:terminal"); Text("The response appears in the console.") }
            """#)
        }
    }
}
