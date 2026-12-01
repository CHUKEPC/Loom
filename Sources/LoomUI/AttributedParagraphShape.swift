import AppKit
import CoreText

extension TextSystem {
    public struct AttributedParagraphBlock {
        public let range: NSRange
        public let padding: CGFloat
        public let trailingInset: CGFloat
        public let headerSize: CGSize

        public init(range: NSRange, padding: CGFloat, trailingInset: CGFloat, headerSize: CGSize = .zero) {
            self.range = range
            self.padding = padding
            self.trailingInset = trailingInset
            self.headerSize = headerSize
        }
    }

    public struct AttributedParagraphShape {
        public struct Line {
            public let line: CTLine
            public let range: NSRange
            public let frame: CGRect
            public let flush: CGFloat
            public let isLastAllowedLine: Bool
        }
        public struct Block {
            public let index: Int
            public let firstLine: NSRange
            public var frame: CGRect
        }

        public let lines: [Line]
        public let blocks: [Block]
        public let size: CGSize
        public let lineHeight: CGFloat
        public let truncated: Bool
    }

    public static func shapeAttributedParagraph(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil,
                                                truncationReserve: CGFloat = 0, blocks: [AttributedParagraphBlock] = [],
                                                defaultFont: NSFont? = nil) -> AttributedParagraphShape {
        shapeAttributedParagraph(text, width: width, lineLimit: lineLimit, truncationReserve: truncationReserve,
                                 blocks: blocks, defaultFont: defaultFont, topLeadingCutout: nil)
    }

    public static func shapeAttributedParagraph(_ text: NSAttributedString, width: CGFloat, lineLimit: Int? = nil,
                                                truncationReserve: CGFloat = 0, blocks: [AttributedParagraphBlock] = [],
                                                defaultFont: NSFont? = nil, topLeadingCutout: CGSize?) -> AttributedParagraphShape {
        guard text.length > 0, width.isFinite, let font = (text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont) ?? defaultFont else {
            return AttributedParagraphShape(lines: [], blocks: [], size: .zero, lineHeight: 0, truncated: false)
        }
        let typesetter = CTTypesetterCreateWithAttributedString(text)
        let height = floor(CTFontGetAscent(font) + CTFontGetDescent(font))
        let spacing = floor(height * 0.12)
        var cursor = 0
        var breakInset: CGFloat = 0
        var size = CGSize.zero
        var lines: [AttributedParagraphShape.Line] = []
        var visibleBlocks: [AttributedParagraphShape.Block] = []
        var hadBlock = false
        var truncated = false

        func block(at location: Int) -> AttributedParagraphBlock? {
            blocks.first { NSLocationInRange(location, $0.range) }
        }
        func measuredWidth(_ line: CTLine) -> CGFloat {
            CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        }
        func tokenColor(at index: Int) -> NSColor {
            func visibleColor(_ location: Int, range: inout NSRange) -> NSColor? {
                let value = text.attribute(.foregroundColor, at: location, effectiveRange: &range) as? NSColor ?? .black
                return value.alphaComponent > 0 ? value : nil
            }
            let start = min(max(index, 0), text.length - 1)
            var location = start
            while location >= 0 {
                var range = NSRange()
                if let color = visibleColor(location, range: &range) { return color }
                location = range.location - 1
            }
            location = start + 1
            while location < text.length {
                var range = NSRange()
                if let color = visibleColor(location, range: &range) { return color }
                location = NSMaxRange(range)
            }
            return .black
        }

        while cursor < text.length {
            let section = block(at: cursor)
            let startsBlock = section != nil && !hadBlock
            let inset = (section?.padding ?? 0) * 2
            var additionalWidth: CGFloat = 0
            var minimumWidth: CGFloat = 0
            if let section {
                breakInset = inset + section.trailingInset
                additionalWidth = breakInset
                minimumWidth = section.headerSize.width + breakInset
                if startsBlock { size.height += section.padding + spacing + section.headerSize.height }
            }
            hadBlock = section != nil

            let baseline = floor(size.height + height - spacing * 2) + (lines.isEmpty ? 0 : spacing)
            var lineWidth = width
            var leading = inset
            if let cutout = topLeadingCutout, baseline < cutout.height + spacing, baseline + height > -spacing {
                lineWidth = max(1, width - cutout.width)
                leading = cutout.width
                additionalWidth = cutout.width
            }
            let lastAllowed = lines.count + 1 == lineLimit
            let availableWidth = lineWidth - breakInset
            let count = lastAllowed && availableWidth > 0 ? 1 : CTTypesetterSuggestLineBreak(typesetter, cursor, Double(availableWidth))
            guard count > 0 else { break }

            let line: CTLine
            let range: NSRange
            if lastAllowed {
                let wholeTail = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: cursor, length: text.length - cursor), 0)
                if measuredWidth(wholeTail) < width {
                    line = wholeTail
                } else {
                    let colorIndex = availableWidth > 0 ? cursor + max(CTTypesetterSuggestClusterBreak(typesetter, cursor, Double(availableWidth)), 1) - 1 : cursor
                    let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: tokenColor(at: colorIndex)]))
                    line = CTLineCreateTruncatedLine(wholeTail, Double(width - truncationReserve), .end, token) ?? token
                    truncated = true
                }
                let coreRange = CTLineGetStringRange(line)
                range = NSRange(location: coreRange.location, length: coreRange.length)
            } else {
                line = CTTypesetterCreateLineWithOffset(typesetter, CFRange(location: cursor, length: count), 100)
                range = NSRange(location: cursor, length: count)
            }

            let runs = CTLineGetGlyphRuns(line) as! [CTRun]
            let isRTL: (CTRun) -> Bool = { CTRunGetStatus($0).contains(.rightToLeft) }
            let rightAligned = lastAllowed ? runs.contains(where: isRTL) : (runs.first.map(isRTL) ?? false)
            if lastAllowed && rightAligned { additionalWidth = 0 }
            let frame = CGRect(x: leading, y: baseline, width: ceil(measuredWidth(line)), height: height)
            if !lines.isEmpty { size.height += spacing }
            size.width = max(size.width, frame.width + additionalWidth, minimumWidth)
            size.height += height
            lines.append(.init(line: line, range: range, frame: frame, flush: rightAligned ? 1 : 0, isLastAllowedLine: lastAllowed))
            if lastAllowed { break }

            if let blockIndex = blocks.lastIndex(where: { $0.range.intersection(range) != nil }) {
                let block = blocks[blockIndex]
                let padding = block.padding * 2
                let header = startsBlock ? block.headerSize.height : 0
                let rect = CGRect(x: 0, y: frame.minY - height - header,
                                  width: max(frame.width + max(padding + block.trailingInset, additionalWidth), minimumWidth),
                                  height: height + padding + header)
                visibleBlocks.append(.init(index: blockIndex, firstLine: range, frame: rect))
            }
            cursor += count
            if let section, block(at: cursor) == nil { size.height += section.padding * 1.5 }
        }
        if !lines.isEmpty { size.height += spacing }
        var merged: [AttributedParagraphShape.Block] = []
        let blockWidth = visibleBlocks.map(\.frame.width).max()
        for entry in visibleBlocks {
            if let previous = merged.last, previous.frame.intersects(entry.frame) {
                merged[merged.count - 1].frame = previous.frame.union(entry.frame)
            } else {
                merged.append(entry)
            }
        }
        if let blockWidth {
            for index in merged.indices { merged[index].frame.size.width = blockWidth }
        }
        return AttributedParagraphShape(lines: lines, blocks: merged, size: size, lineHeight: height, truncated: truncated)
    }
}
