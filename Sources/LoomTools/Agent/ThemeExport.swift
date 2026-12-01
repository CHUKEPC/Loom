import AppKit
@_spi(LoomTools) import LoomUI

extension LoomTheme {
    public var exported: [String: Any] {
        var colors: [String: String] = [:]
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            for (name, color) in self.colors {
                guard let c = color.converted(to: srgb, intent: .defaultIntent, options: nil), let p = c.components, p.count >= 3 else { continue }
                let a = p.count > 3 ? p[3] : 1
                colors[name] = String(format: "#%02x%02x%02x%02x", Int(round(p[0] * 255)), Int(round(p[1] * 255)), Int(round(p[2] * 255)), Int(round(a * 255)))
            }
        }
        var fonts: [String: [Any]] = [:]
        for (name, font) in fontSizes { fonts[name] = [Double(font.0), font.1] }
        return ["colors": colors, "fonts": fonts, "isDark": isDark]
    }

    public init?(exported: [String: Any]) {
        guard let colors = exported["colors"] as? [String: String] else { return nil }
        var cg: [String: CGColor] = [:]
        for (name, hex) in colors {
            guard hex.hasPrefix("#"), hex.count == 7 || hex.count == 9, let value = UInt32(hex.dropFirst(), radix: 16) else { continue }
            let has8 = hex.count == 9
            let rgb = has8 ? value >> 8 : value
            cg[name] = LoomTheme.rgb(rgb, has8 ? CGFloat(value & 0xff) / 255 : 1)
        }
        var fonts: [String: (CGFloat, String)]? = nil
        if let raw = exported["fonts"] as? [String: [Any]] {
            var f: [String: (CGFloat, String)] = [:]
            for (name, pair) in raw {
                if pair.count == 2, let size = (pair[0] as? NSNumber)?.doubleValue, let weight = pair[1] as? String { f[name] = (CGFloat(size), weight) }
            }
            fonts = f
        }
        self.init(colors: cg, fontSizes: fonts, isDark: exported["isDark"] as? Bool ?? false)
    }

    public static func exportThemes(_ themes: [(name: String, theme: LoomTheme)], to directory: URL, imageNames: [String]) {
        var out: [String: Any] = [:]
        for t in themes { out[t.name] = t.theme.exported }
        out["order"] = themes.map { $0.name }
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) else { return }
        let images = directory.appendingPathComponent("images")
        let themesFile = directory.appendingPathComponent("themes.json")
        if (try? Data(contentsOf: themesFile)) == data, let existing = try? FileManager.default.contentsOfDirectory(atPath: images.path), Set(existing).isSuperset(of: imageNames.map { $0 + ".png" }) {
            return
        }
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? data.write(to: themesFile, options: .atomic)
        guard let lookup = themes.first?.theme.images else { return }
        for name in imageNames {
            guard let image = lookup(name), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: images.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    public static func importThemes(from directory: URL) -> [(name: String, theme: LoomTheme)] {
        guard let json = (try? LoomToolJSON.read(directory.appendingPathComponent("themes.json")))?.json as? [String: Any] else { return [] }
        let images = directory.appendingPathComponent("images")
        var cache: [String: CGImage?] = [:]
        let lookup: (String) -> CGImage? = { name in
            if let hit = cache[name] { return hit }
            let image = NSImage(contentsOf: images.appendingPathComponent(name + ".png")).flatMap { img -> CGImage? in
                var rect = CGRect(origin: .zero, size: img.size)
                return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
            cache[name] = image
            return image
        }
        let order = json["order"] as? [String] ?? json.keys.sorted()
        return order.compactMap { name in
            guard var theme = (json[name] as? [String: Any]).flatMap({ LoomTheme(exported: $0) }) else { return nil }
            theme.images = lookup
            return (name, theme)
        }
    }

    public static func exportedImageNames(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path)) ?? [])
            .filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }.sorted()
    }
}
