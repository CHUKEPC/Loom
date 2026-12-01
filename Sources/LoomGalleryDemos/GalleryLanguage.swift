import Foundation
import LoomCore
import LoomTools

extension LoomGallery {
    static let language = LoomGalleryPage(
        id: "language",
        title: "Loom Language",
        summary: "Build reusable views, transform records, and schedule actions.",
        source: #"""
        import gallery from "./language-components.loom"

        type Message { id: string, text: string, date: int? }
        enum Tab { all, unread }
        state tab: Tab = .all
        state messages: [Message] = [
            ["id": "1", "text": "Plan the demo", "date": 0],
            ["id": "2", "text": "Review the gallery"],
            ["id": "3", "text": "Share the update"],
        ]
        state tick = 0
        state clock = nil
        state status = "Ready"

        on startClock {
            clock.cancel()
            tick = 0
            clock = every(1) { tick += 1 }
            status = "Running"
        }
        on stopClock {
            clock.cancel()
            clock = nil
            status = "Stopped"
        }

        ScrollView {
            VStack(spacing: 16, alignment: .leading) {
                Text("Loom Language").font(size: 24).bold()
                gallery.DemoPanel {
                    slot header { Text(gallery.heading).font(size: 17).bold() }
                    slot footer(label) { Text(label + formatNumber(count(messages))).color(.secondary) }
                    HStack(spacing: 10) {
                        Button("All") { tab = .all }
                        Button("Unread") { tab = .unread }
                    }
                    let visible = tab == Tab.all ? messages : filter(messages, message => message.date == nil)
                    for message in sortBy(visible, message => message.text) key message.id {
                        Text(gallery.displayTitle(message.text)).padding(v: 4)
                    }
                }
                gallery.DemoPanel(title: "Actions") {
                    Text(status + " · " + formatDuration(tick))
                    HStack(spacing: 10) {
                        Button("Start") { emit("startClock") }
                        Button("Stop") { emit("stopClock") }
                        Button("Debounce") {
                            status = "Waiting"
                            debounce("message", 0.35) { status = "Debounced" }
                        }
                        Button("After") { after(0.5) { status = "Finished" } }
                    }
                }
            }.padding(20).fillWidth()
        }
        """#,
        modules: ["./language-components.loom": """
        let heading = "Messages"
        func displayTitle(text: string) -> string = trim(text)

        component DemoPanel(title = "Overview", prefix = "Total: ") {
            VStack(spacing: 10, alignment: .leading) {
                slot header { Text(title).font(size: 17).bold() }
                content
                slot footer(prefix) {}
            }.padding(16).background(.card).cornerRadius(12).fillWidth()
        }
        """]
    )
}
