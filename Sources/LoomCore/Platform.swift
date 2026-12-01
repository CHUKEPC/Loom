import Foundation

public enum LoomPlatform {
    public static let untrustedContentUnavailable = "plugins and widgets need macOS 10.15 or later"

    public static let supportsUntrustedContent: Bool = {
        if #available(macOS 10.15, *) { return true }
        return false
    }()

    public static func allows(_ trust: LoomTrust) -> Bool {
        trust == .app || supportsUntrustedContent
    }
}
