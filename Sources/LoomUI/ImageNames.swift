import AppKit
import LoomCore

public enum LoomImageNames {
    final class Entry {
        weak var layer: ImageLayer?
        var theme: LoomTheme

        init(_ layer: ImageLayer, theme: LoomTheme) {
            self.layer = layer
            self.theme = theme
        }
    }

    static var watched: [String: Int] = [:]
    static var layers: [String: [ObjectIdentifier: Entry]] = [:]

    public static func watch(_ name: String) {
        watched[name, default: 0] += 1
    }

    public static func unwatch(_ name: String) {
        guard let count = watched[name] else { return }
        if count > 1 {
            watched[name] = count - 1
            return
        }
        watched[name] = nil
        layers[name] = nil
        ImageLayer.forget([name])
    }

    public static func isWatched(_ name: String) -> Bool {
        !watched.isEmpty && watched[name] != nil
    }

    static func note(_ layer: ImageLayer, name: String, theme: LoomTheme) {
        if let entry = layers[name]?[ObjectIdentifier(layer)], entry.layer === layer {
            entry.theme = theme
            return
        }
        layers[name, default: [:]][ObjectIdentifier(layer)] = Entry(layer, theme: theme)
    }

    public static func invalidate(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { invalidate(names) }
            return
        }
        ImageLayer.forget(names)
        guard names.contains(where: { layers[$0] != nil }) else { return }
        LoomFrameCommit.deliver { reload(names) }
    }

    private static func reload(_ names: Set<String>) {
        for name in names {
            guard let list = layers[name] else { continue }
            for (id, entry) in list {
                guard let l = entry.layer, l.superlayer != nil, let e = l.owner, e.renderObject === l, (l.stateImage ?? e.style.image) == name else {
                    layers[name]?[id] = nil
                    continue
                }
                l.reloadThemed(e, theme: entry.theme)
            }
            if layers[name]?.isEmpty == true { layers[name] = nil }
        }
    }

    public static func forget(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        ImageLayer.forget(names)
    }
}

extension ImageLayer {
    static func forget(_ names: Set<String>) {
        cache.remove { key in
            guard let bar = key.firstIndex(of: "|") else { return names.contains(key) }
            return names.contains(String(key[..<bar]))
        }
        for name in names { themedNames[name] = nil }
    }
}
