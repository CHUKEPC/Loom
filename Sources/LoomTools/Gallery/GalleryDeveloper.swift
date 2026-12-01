import Foundation

extension LoomGallery {
    public static let toolIDs: [(String, LoomDemoTool)] = [
        ("inspect", .properties), ("state", .state), ("events", .events), ("tree", .tree),
        ("journal", .journal), ("profile", .profile), ("preview", .presentation), ("accessibility", .accessibility),
        ("store", .store), ("sources", .sources), ("tasks", .tasks), ("bytecode", .bytecode),
        ("diagnostics", .diagnostics), ("snapshots", .snapshots), ("replay", .replay), ("agent", .agent),
    ]


    public static func developerString(_ key: String, locale: Locale?) -> String? {
        guard key == "LoomDemo.Tools.Localized" else { return nil }
        switch locale?.identifier.prefix(2) {
        case "ar": return "مرحبًا بك في لوم"
        case "de": return "Willkommen in Loom"
        default: return "Welcome to Loom"
        }
    }

}
