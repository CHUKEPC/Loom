import Foundation

public enum LoomWireBytes {
    @inlinable
    @inline(__always)
    public static func word<Word: FixedWidthInteger & UnsignedInteger>(_ data: Data, at index: Int, as: Word.Type) -> Word {
        var result: Word = 0
        for byte in 0..<MemoryLayout<Word>.size {
            result |= Word(data[index + byte]) << (byte * 8)
        }
        return result
    }

    @available(macOS 10.14.4, *)
    @inlinable
    @inline(__always)
    public static func u32(_ bytes: Span<UInt8>, at index: Int) -> UInt32 {
        #if compiler(>=6.4)
        return UInt32(littleEndian: bytes.bytes.load(fromByteOffset: index, as: UInt32.self))
        #else
        return UInt32(bytes[index])
            | (UInt32(bytes[index + 1]) << 8)
            | (UInt32(bytes[index + 2]) << 16)
            | (UInt32(bytes[index + 3]) << 24)
        #endif
    }

    @available(macOS 10.14.4, *)
    @inlinable
    @inline(__always)
    public static func u16(_ bytes: Span<UInt8>, at index: Int) -> UInt16 {
        #if compiler(>=6.4)
        return UInt16(littleEndian: bytes.bytes.load(fromByteOffset: index, as: UInt16.self))
        #else
        return UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
        #endif
    }

    @inlinable
    public static func words16(_ data: Data, in range: Range<Int>) -> [UInt16] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 2 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 2
            var result = [UInt16](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = u16(bytes, at: index &* 2)
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt16.self) { $0 }
    }

    @inlinable
    public static func words32(_ data: Data, in range: Range<Int>) -> [UInt32] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 4 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 4
            var result = [UInt32](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = u32(bytes, at: index &* 4)
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt32.self) { $0 }
    }

    @inlinable
    public static func signedWords32(_ data: Data) -> [Int32] {
        precondition(data.count % 4 == 0)
        if data.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let bytes = data.span
            let count = bytes.count / 4
            var result = [Int32](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = Int32(bitPattern: u32(bytes, at: index &* 4))
            }
            return result
        }
        return fallbackWords(data, in: data.startIndex..<data.endIndex, as: UInt32.self) { Int32(bitPattern: $0) }
    }

    @inlinable
    public static func floats(_ data: Data, in range: Range<Int>) -> [Float] {
        precondition(range.lowerBound >= data.startIndex && range.upperBound <= data.endIndex && range.count % 4 == 0)
        if range.isEmpty { return [] }
        if #available(macOS 10.14.4, *) {
            let start = range.lowerBound - data.startIndex
            let bytes = data.span.extracting(start..<(start + range.count))
            let count = bytes.count / 4
            var result = [Float](repeating: 0, count: count)
            for index in 0..<count {
                result[index] = Float(bitPattern: u32(bytes, at: index &* 4))
            }
            return result
        }
        return fallbackWords(data, in: range, as: UInt32.self) { Float(bitPattern: $0) }
    }

    @inlinable
    @inline(__always)
    static func fallbackWords<Element, Word: FixedWidthInteger & UnsignedInteger>(
        _ data: Data,
        in range: Range<Int>,
        as: Word.Type,
        convert: (Word) -> Element
    ) -> [Element] {
        let width = MemoryLayout<Word>.size
        var result: [Element] = []
        result.reserveCapacity(range.count / width)
        for index in stride(from: range.lowerBound, to: range.upperBound, by: width) {
            result.append(convert(word(data, at: index, as: Word.self)))
        }
        return result
    }

    @inlinable
    @inline(__always)
    public static func append<Word: FixedWidthInteger & UnsignedInteger>(_ value: Word, to data: inout Data) {
        for byte in 0..<MemoryLayout<Word>.size {
            data.append(UInt8(truncatingIfNeeded: value >> (8 * byte)))
        }
    }

    @inlinable
    @safe public static func append(_ value: UInt32, to data: inout Data) {
        #if compiler(>=6.4)
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        #else
        unsafe withUnsafeBytes(of: value.littleEndian) { unsafe data.append(contentsOf: $0) }
        #endif
    }

    @inlinable
    public static func appendWords(_ values: [Float], to data: inout Data) {
        #if _endian(little)
        appendNativeWords(values, to: &data)
        #else
        for value in values { append(value.bitPattern, to: &data) }
        #endif
    }

    @inlinable
    public static func appendWords(_ values: [UInt16], to data: inout Data) {
        #if _endian(little)
        appendNativeWords(values, to: &data)
        #else
        for value in values { append(value, to: &data) }
        #endif
    }

    @inlinable
    public static func appendWords(_ values: [UInt32], to data: inout Data) {
        #if _endian(little)
        appendNativeWords(values, to: &data)
        #else
        for value in values { append(value, to: &data) }
        #endif
    }

    @inlinable
    @safe static func appendNativeWords<Word: BitwiseCopyable>(_ values: [Word], to data: inout Data) {
        guard !values.isEmpty else { return }
        #if compiler(>=6.4)
        values.withUnsafeBufferPointer { data.append($0) }
        #else
        unsafe values.withUnsafeBufferPointer { unsafe data.append($0) }
        #endif
    }
}
