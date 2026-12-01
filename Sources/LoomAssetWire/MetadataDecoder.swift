import Foundation
import LoomWireBytes

public enum LoomAssetMetadataDecoder {
    public static func decode<T: Decodable>(
        _ type: T.Type, from value: LoomAssetValue, userInfo: [CodingUserInfoKey: Any] = [:]
    ) throws -> T {
        try Input(value: value, codingPath: [], userInfo: userInfo).decode(type)
    }

    private struct Input: Decoder, SingleValueDecodingContainer {
        let value: LoomAssetValue
        let codingPath: [CodingKey]
        let userInfo: [CodingUserInfoKey: Any]

        var failure: DecodingError {
            .dataCorrupted(.init(codingPath: codingPath, debugDescription: "Invalid metadata value"))
        }

        func child(_ value: LoomAssetValue, key: CodingKey) -> Input {
            Input(value: value, codingPath: codingPath + [key], userInfo: userInfo)
        }

        func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
            guard case let .record(record) = value else { throw failure }
            return KeyedDecodingContainer(Fields<Key>(input: self, values: record))
        }

        func unkeyedContainer() throws -> UnkeyedDecodingContainer {
            guard case let .list(list) = value else { throw failure }
            return Items(input: self, values: list)
        }

        func singleValueContainer() throws -> SingleValueDecodingContainer { self }

        func decodeNil() -> Bool { value == .null }

        func decode(_ type: Bool.Type) throws -> Bool {
            guard case let .bool(result) = value else { throw failure }
            return result
        }

        func decode(_ type: String.Type) throws -> String {
            guard case let .string(result) = value else { throw failure }
            return result
        }

        func decode(_ type: Double.Type) throws -> Double {
            switch value {
            case let .int(result): return Double(result)
            case let .double(result): return result
            default: throw failure
            }
        }

        func decode(_ type: Float.Type) throws -> Float {
            let result = Float(try decode(Double.self))
            guard result.isFinite else { throw failure }
            return result
        }

        private func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            let result: T?
            switch value {
            case let .int(number): result = T(exactly: number)
            case let .double(number): result = T(exactly: number)
            default: result = nil
            }
            guard let result else { throw failure }
            return result
        }

        func decode(_ type: Int.Type) throws -> Int { try integer(type) }
        func decode(_ type: Int8.Type) throws -> Int8 { try integer(type) }
        func decode(_ type: Int16.Type) throws -> Int16 { try integer(type) }
        func decode(_ type: Int32.Type) throws -> Int32 { try integer(type) }
        func decode(_ type: Int64.Type) throws -> Int64 { try integer(type) }
        func decode(_ type: UInt.Type) throws -> UInt { try integer(type) }
        func decode(_ type: UInt8.Type) throws -> UInt8 { try integer(type) }
        func decode(_ type: UInt16.Type) throws -> UInt16 { try integer(type) }
        func decode(_ type: UInt32.Type) throws -> UInt32 { try integer(type) }
        func decode(_ type: UInt64.Type) throws -> UInt64 { try integer(type) }

        func decode<T: Decodable>(_ type: T.Type) throws -> T {
            if type == Data.self {
                guard let bytes = LoomBase64.decode(try decode(String.self)), let result = bytes as? T else { throw failure }
                return result
            }
            if type == URL.self {
                guard let url = URL(string: try decode(String.self)), let result = url as? T else { throw failure }
                return result
            }
            return try T(from: self)
        }
    }

    private struct Fields<Key: CodingKey>: KeyedDecodingContainerProtocol {
        let input: Input
        let values: [String: LoomAssetValue]

        var codingPath: [CodingKey] { input.codingPath }
        var allKeys: [Key] { values.keys.compactMap { Key(stringValue: $0) } }

        func contains(_ key: Key) -> Bool { values[key.stringValue] != nil }

        private func field(_ key: CodingKey) throws -> Input {
            guard let value = values[key.stringValue] else {
                throw DecodingError.keyNotFound(key, .init(codingPath: codingPath, debugDescription: "Missing metadata field"))
            }
            return input.child(value, key: key)
        }

        func decodeNil(forKey key: Key) throws -> Bool { try field(key).decodeNil() }
        func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { try field(key).decode(type) }
        func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> {
            try field(key).container(keyedBy: type)
        }
        func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer { try field(key).unkeyedContainer() }
        func superDecoder() throws -> Decoder { try field(EntryKey(stringValue: "super")) }
        func superDecoder(forKey key: Key) throws -> Decoder { try field(key) }
    }

    private struct Items: UnkeyedDecodingContainer {
        let input: Input
        let values: [LoomAssetValue]
        var currentIndex = 0

        var codingPath: [CodingKey] { input.codingPath }
        var count: Int? { values.count }
        var isAtEnd: Bool { currentIndex == values.count }

        private mutating func next() throws -> Input {
            guard !isAtEnd else { throw input.failure }
            let index = currentIndex
            currentIndex += 1
            return input.child(values[index], key: EntryKey(intValue: index))
        }

        mutating func decodeNil() throws -> Bool {
            guard !isAtEnd else { throw input.failure }
            guard values[currentIndex] == .null else { return false }
            currentIndex += 1
            return true
        }

        mutating func decode<T: Decodable>(_ type: T.Type) throws -> T { try next().decode(type) }
        mutating func nestedContainer<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
            try next().container(keyedBy: type)
        }
        mutating func nestedUnkeyedContainer() throws -> UnkeyedDecodingContainer { try next().unkeyedContainer() }
        mutating func superDecoder() throws -> Decoder { try next() }
    }

    private struct EntryKey: CodingKey {
        let stringValue: String
        let intValue: Int?

        init(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init(intValue: Int) {
            self.stringValue = String(intValue)
            self.intValue = intValue
        }
    }
}
