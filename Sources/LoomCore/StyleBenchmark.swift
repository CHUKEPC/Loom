import Foundation

@_spi(LoomBench)
public enum LoomBenchStyleFixture {
    public static func document(unique: Bool, window: Int = 0, plainConstants: Int = 0) -> Document {
        let plain: [PropKey] = [.padding, .cornerRadius, .grow, .spacing]
        let styleNodes = (0..<10).map { index in
            if plainConstants > 0 {
                let constants = plain.prefix(plainConstants).map { Prop($0, .constant(.int(index % 3 + 1))) }
                return Node(kind: .rect, props: constants + [Prop(.opacity, .expr(Int32(index + 1)))])
            }
            let border: PropValue = unique ? .expr(Int32(index + 1)) : .constant(.string("#\(String(format: "%06x", index * 200_000 + 51))"))
            return Node(kind: .rect, props: [
                Prop(.borderColor, border), Prop(.borderWidth, .constant(.int(index % 3 + 1))),
                Prop(.shadow, .constant(.double(0.25))), Prop(.padding, .constant(.int(2))),
                Prop(.background, .constant(.string("#101010")))
            ])
        }
        let data = (0..<40).map { row -> Value in
            .record(LoomRecord(Dictionary(uniqueKeysWithValues: (0..<10).map { material in
                let color = window * 10_000 + row * 10 + material + 50
                return ("c\(material)", Value.string("#\(String(format: "%06x", color))"))
            })))
        }
        let expressions = [Expr(code: [.slot(0)])] + (0..<10).map { Expr(code: [.local(0), .field(.make("c\($0)"))]) }
        return Document(state: [StateSlot(name: "rows", initial: .list(data))], exprs: expressions,
                        nodes: styleNodes + [Node(kind: .forEach, props: [Prop(.items, .expr(0))], children: Array(0..<10)), Node(kind: .vstack, children: [10])], root: 11)
    }

    public static func make(document: Document, shared: Bool) -> LoomRuntime {
        LoomRuntime(document: document, trust: .app, sharesStaticStyles: shared)
    }

    public static func counts(_ runtime: LoomRuntime) -> (elements: Int, staticStyles: Int, rareBoxes: Int) {
        var boxes: Set<ObjectIdentifier> = []
        var elements = 0
        runtime.root.forEachDescendant { element in
            elements += 1
            if let rare = element.storedStyle.rare { boxes.insert(ObjectIdentifier(rare)) }
        }
        return (elements, runtime.staticStyleCount, boxes.count)
    }
}
