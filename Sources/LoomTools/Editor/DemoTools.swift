import AppKit
import LoomCore

public enum LoomDemoTool: String, CaseIterable {
    case properties, state, events, tree, journal, profile, presentation, accessibility, store, sources, tasks, bytecode, diagnostics, snapshots, replay, agent

    public var title: String {
        switch self {
        case .properties: return "Properties"
        case .state: return "State"
        case .events: return "Events"
        case .tree: return "Element tree"
        case .journal: return "Journal"
        case .profile: return "Profile"
        case .presentation: return "Preview settings"
        case .accessibility: return "Accessibility"
        case .store: return "Live store"
        case .sources: return "Sources & network"
        case .tasks: return "Timers & async"
        case .bytecode: return "Bytecode"
        case .diagnostics: return "Diagnostics"
        case .snapshots: return "Snapshots"
        case .replay: return "Record & replay"
        case .agent: return "Agent console"
        }
    }

    public var help: String {
        switch self {
        case .properties: return "Turn on Inspect and pick an element to see its frame, style and source."
        case .state: return "Toggle a Boolean or edit a value as a Loom literal. Reset state restores the defaults."
        case .events: return "Interact with the preview to see the events it emits."
        case .tree: return "Expand the rendered tree. Select an element to highlight it and reveal its source."
        case .journal: return "Read the ordered trace of runtime events, state updates and library calls."
        case .profile: return "Measure a separate preview using the current fixture and viewport."
        case .presentation: return "Use the preview toolbar for width and theme. Change locale, direction, raster scale and overlays here."
        case .accessibility: return "Read the native accessibility hierarchy, including labels, roles, values and frames."
        case .store: return "Read and edit the Demo store. Enter a key and a JSON value, or delete the key."
        case .sources: return "See source connections, host limits, arguments and the last value delivered to each slot."
        case .tasks: return "Watch scheduled timers and suspended awaits. Cancel either group from the pane."
        case .bytecode: return "Inspect compiler instructions and export the latest successful preview as a .loomb file."
        case .diagnostics: return "Select a message to jump to the source. Apply a quick fix when one is available."
        case .snapshots: return "Capture a preview, set or load a golden, then compare pixels at the selected raster scale."
        case .replay: return "Record interactions with identified elements. Replay from the starting state or export a Loom test."
        case .agent: return "Choose an agent tool, enter a JSON object and run it against the connected host."
        }
    }
}

public struct LoomDemoStore {
    public var read: () -> [String: Value]
    public var write: (String, Value?) throws -> Void

    public init(read: @escaping () -> [String: Value], write: @escaping (String, Value?) throws -> Void) {
        self.read = read
        self.write = write
    }
}

public struct LoomDemoTools {
    public var initialTool: LoomDemoTool
    public var store: LoomDemoStore?
    public var agent: (() -> LoomAgentTools?)?
    public var sourceLimits: ((String) -> String?)?
    public var localized: ((String, Locale) -> String?)?

    public init(initialTool: LoomDemoTool = .properties, store: LoomDemoStore? = nil, agent: (() -> LoomAgentTools?)? = nil, sourceLimits: ((String) -> String?)? = nil, localized: ((String, Locale) -> String?)? = nil) {
        self.initialTool = initialTool
        self.store = store
        self.agent = agent
        self.sourceLimits = sourceLimits
        self.localized = localized
    }
}
