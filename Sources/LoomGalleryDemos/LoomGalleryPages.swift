import AppKit
import ImageIO
import LoomCore
import LoomTools
import LoomUI

extension LoomGallery {
    public static let sections: [(title: String, pages: [LoomGalleryPage])] = [
        ("Basics", [layout, text, controls, charts, visuals, motion, media, state, storage, language, asyncAwait, dataAndTypes, scopedActions]),
        ("Developer tools", developerPages),
        ("Games", [gameBreaker, gamePlatformer, gameShooter, gameTilt, gameStack, gameGlide, messageFinder]),
        ("Game core", gameCorePages),
        ("Loom2D", [loom2d, p2dJoints, p2dPicking, p2dStress, softBodies, ropesAndCloth, fluidsAndParticles, jointPlayground, fieldsAndBuoyancy]),
        ("Native + 2D", [loom2dNative, native2dControls, native2dWalls]),
        ("Loom3D", [loom3d, g3dLighting, g3dMaterials, g3dModels, g3dGLTF, g3dJoints, g3dPicking, g3dCamera, g3dStress, softAndCloth3D, character3D, vehicleRagdoll3D, flight3D]),
        ("Native + 3D", [loom3dNative, native3dViewer, native3dGlass, native3dPanels]),
        ("Audio", audioPages),
    ]

    public static let pages: [LoomGalleryPage] = sections.flatMap { section in
        section.pages.map { page in
            var page = page
            page.section = section.title
            return page
        }
    }

    public static func page(_ id: String) -> LoomGalleryPage? {
        pages.first { $0.id == id }
    }

    public static func browserItems(context: @escaping () -> LoomUIContext, prelude: String?, completion: LoomCompletionData, themes: [(name: String, theme: LoomTheme)] = [], configure: ((inout LoomEditorConfiguration) -> Void)? = nil) -> [LoomEditorBrowserItem] {
        browserItems(pages, context: context, prelude: prelude, completion: completion, themes: themes, configure: configure)
    }

    static let messageFinder = LoomGalleryPage(
        id: "game-message-finder",
        title: "Message Finder",
        summary: "Search the message piles and watch a little courier retrieve the best match. Escape clears the search.",
        source: try! String(contentsOf: messageFinderResource("message-finder", "loom"), encoding: .utf8),
        images: messageFinderMask.map { [messageFinderMaskName: $0] } ?? [:]
    )

    private static let messageFinderMask: CGImage? = {
        let url = messageFinderResource("message-finder-mask", "png")
        return CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }()

    private static func messageFinderResource(_ name: String, _ ext: String) -> URL {
        Bundle.module.url(forResource: name, withExtension: ext)!
    }

    static let dataAndTypes = LoomGalleryPage(id: "data-and-types", title: "JSON, dates and types", summary: "Decode a typed record, match an enum payload and format dates in a named time zone", source: #"""
    type Ticket { title: string, time: string }
    enum Selection { empty, ticket(Ticket) }
    func repeatWith(value, transform: fn) = [transform(value), transform(value)]
    func identity<T>(value: T) -> T = value
    state input = "{\"title\":\"Review\",\"time\":\"2026-11-24T12:00:00Z\"}"
    state selection: Selection = .empty

    VStack(spacing: 12) {
        TextField("Ticket JSON", text: $input)
        Button("Decode") {
            let item = jsonDecode(input, Ticket)
            if item != nil { selection = Selection.ticket(item ?? ["title": "", "time": ""]) }
        }
        Text(match(selection, Selection.ticket, item => item.title, "No ticket"))
        Text(match(selection, Selection.ticket, item => dateFormat(dateParse(item.time), "Asia/Dubai") ?? "Invalid date", ""))
        let caption = x => "[\(identity(x))]"
        Text(join(repeatWith("Preview", caption), " "))
    }.padding(20)
    """#)

    static let scopedActions = LoomGalleryPage(id: "scoped-actions", title: "Parallel work and messages", summary: "Run or cancel an await group and inspect messages in the journal", source: #"""
    import time
    import events
    import journal
    state status = "Ready"
    on message(topic, payload) { status = payload; journal.print(payload) }
    on load() {
        status = "Working"
        try {
            let results = await all(time.sleep(300), time.sleep(500))
            events.send("loaded", "Finished \(count(results)) calls")
        } catch err { status = err }
    }
    VStack(spacing: 12) {
        Text(status)
        Button("Start") { emit("load") }
        Button("Cancel") { time.cancelAwaits(); status = "Cancelled" }
    }.padding(20)
    """#)
}
