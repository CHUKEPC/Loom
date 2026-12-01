#if DEBUG
import Foundation
import LoomCore
import Security

public enum DevInspectorCommand: String, CaseIterable {
    case ping, windows, shot, tree, screens, open, back, close, wait, click, key, type, scroll, fling, mock

    public var needsInput: Bool {
        switch self {
        case .click, .key, .type, .scroll, .fling: return true
        default: return false
        }
    }
}

public struct DevInspectorError: Error, Equatable {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    public static let malformed = DevInspectorError("malformed", "The request is not a JSON object with a string \"cmd\".")
    public static let unauthorized = DevInspectorError("unauthorized", "Missing or wrong token.")
    public static let inputDisabled = DevInspectorError("input_disabled", "Input commands are off. Enable Developer > Dev Inspector > Allow Input.")
    public static let hiddenChat = DevInspectorError("hidden_chat", "A hidden chat is on screen.")
    public static func unknownCommand(_ name: String) -> DevInspectorError { DevInspectorError("unknown_command", "Unknown command \"\(name)\".") }
    public static func badArgument(_ name: String) -> DevInspectorError { DevInspectorError("bad_argument", "Missing or invalid \"\(name)\".") }
    public static func notFound(_ what: String) -> DevInspectorError { DevInspectorError("not_found", "\(what) not found.") }
}

public struct DevInspectorRequest {
    public static let maxSize = 1 << 20

    public let command: DevInspectorCommand
    public let args: [String: Any]

    public init(command: DevInspectorCommand, args: [String: Any] = [:]) {
        self.command = command
        self.args = args
    }

    public static func parse(_ data: Data, token: String, inputAllowed: Bool) -> Result<DevInspectorRequest, DevInspectorError> {
        guard let object = LoomJSON.decodeUTF8(data, maxBytes: maxSize, maxNodes: 32_768)?.json as? [String: Any] else {
            return .failure(.malformed)
        }
        guard let sent = object["token"] as? String, DevInspectorToken.matches(sent, token) else {
            return .failure(.unauthorized)
        }
        guard let name = object["cmd"] as? String else {
            return .failure(.malformed)
        }
        guard let command = DevInspectorCommand(rawValue: name) else {
            return .failure(.unknownCommand(name))
        }
        if command.needsInput && !inputAllowed {
            return .failure(.inputDisabled)
        }
        var args = object
        args["token"] = nil
        args["cmd"] = nil
        return .success(DevInspectorRequest(command: command, args: args))
    }

    public func string(_ key: String) -> String? {
        switch args[key] {
        case let value as String: return value.isEmpty ? nil : value
        case let value as NSNumber: return value.stringValue
        default: return nil
        }
    }

    public func int(_ key: String) -> Int? {
        switch args[key] {
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value)
        default: return nil
        }
    }

    public func double(_ key: String) -> Double? {
        switch args[key] {
        case let value as NSNumber: return value.doubleValue
        case let value as String: return Double(value)
        default: return nil
        }
    }

    public func bool(_ key: String) -> Bool {
        switch args[key] {
        case let value as NSNumber: return value.boolValue
        case let value as String: return value == "1" || value == "true"
        default: return false
        }
    }

    public func point(_ key: String) -> CGPoint? {
        guard let values = args[key] as? [NSNumber], values.count == 2 else { return nil }
        return CGPoint(x: values[0].doubleValue, y: values[1].doubleValue)
    }
}

public enum DevInspectorToken {
    public static func generate() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            for i in bytes.indices { bytes[i] = UInt8.random(in: 0 ... 255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func matches(_ sent: String, _ expected: String) -> Bool {
        let a = Array(sent.utf8), b = Array(expected.utf8)
        guard !b.isEmpty, a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in a.indices { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}

public enum DevInspectorResponse {
    public static func ok(_ payload: [String: Any] = [:]) -> Data {
        var body = payload
        body["ok"] = true
        return encode(body)
    }

    public static func failure(_ error: DevInspectorError) -> Data {
        encode(["ok": false, "error": error.code, "message": error.message])
    }

    private static func encode(_ body: [String: Any]) -> Data {
        var data = (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data("{\"ok\":false,\"error\":\"encoding\"}".utf8)
        data.append(0x0A)
        return data
    }
}
#endif
