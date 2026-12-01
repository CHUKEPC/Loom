import Foundation
import LoomCore

extension Codegen {
    static let scene3DLabels: Set<String> = ["camera", "background", "fog", "fogColor", "shadows", "paused", "exposure", "gravity", "seed", "fields", "timeScale", "tickHz", "layers", "tickBudget"]
    static let follow3DLabels: Set<String> = ["case", "_0", "id", "offset", "smoothing", "size", "fov", "target", "position", "deadZone", "lookAhead", "lookAheadSmoothing", "bounds", "shake", "shakeDecay"]
    static let node3DModifiers: [String: String] = [
        "position": "position", "rotation": "rotation", "scale": "scale", "size": "size", "material": "material", "color": "color",
        "move": "move", "tag": "tag", "castShadow": "castShadow", "shadow": "castShadow", "receiveShadow": "receiveShadow", "spin": "spin", "visible": "visible",
        "speed": "speed", "time": "time", "events": "events", "navmesh": "navmesh",
    ]
    static let play3DLabels: Set<String> = ["clip", "loop", "blend", "speed", "time"]
    static let attach3DLabels: Set<String> = ["to", "joint"]
    static let mix3DLabels: Set<String> = ["clip", "weight", "joint", "sync", "loop"]
    static let body3DLabels = Set(["type", "shape", "density", "friction", "restitution", "bullet", "sensor", "events", "linearDamping", "angularDamping", "gravityScale", "fixedRotation", "velocity", "spin", "collide", "minVolume", "step", "slope", "jump", "vehicle", "drive", "engine", "brake", "steer", "hertz", "damping", "travel", "grip", "layer", "collidesWith", "mass", "inertia"]).union(deformableLabels)
    static let body3DTypes = bodyTypes.subtracting(["fluid", "particles", "platformer"]).union(["character", "vehicle", "wheel", "custom"])
    static let body3DShapes: Set<String> = ["box", "sphere", "capsule", "hull"]
    static let joint3DLabels: Set<String> = ["to", "kind", "at", "anchor", "axis", "lower", "upper", "motor", "force", "hertz", "damping", "min", "max", "length", "collide", "breakImpulse", "ratio", "pulleyAnchor"]
    static let joint3DKinds: Set<String> = ["ball", "hinge", "fixed", "slider", "distance", "spring", "weld", "prismatic", "revolute", "wheel", "rope", "motor", "mouse", "gear", "pulley"]
    static let maxJoints3DPerNode = 16
    static let meshShapes: Set<String> = ["box", "sphere", "plane", "cylinder"]
    static let lightKinds: Set<String> = ["directional", "ambient", "point"]
    static let panelModes: Set<String> = ["layers", "texture"]
    static let panelDepths: Set<String> = ["auto", "front", "back"]
    static let lightLabels: Set<String> = ["color", "intensity", "direction", "shadow", "range"]
    static let maxVoxelSide = 64
    static let maxVoxelColors = 60

    static func isScene3D(_ args: [Arg]) -> Bool {
        args.contains { $0.label.map { scene3DLabels.contains($0) } ?? false }
    }

    mutating func scene3DProps(_ args: [Arg], scope: Scope, loc: Location) throws -> Prop {
        var fields: [(String, ExprAST)] = []
        for a in args {
            guard case let .expr(e) = a.value, let label = a.label else { throw error("Scene3D(camera:) takes labelled values (\(Codegen.scene3DLabels.sorted().joined(separator: ", ")))", loc) }
            guard Codegen.scene3DLabels.contains(label) else { throw error("unknown Scene3D argument \(label) (\(Codegen.scene3DLabels.sorted().joined(separator: ", ")))", loc) }
            if label == "camera", case let .record(r) = e, let c = r.first(where: { $0.0 == "case" }), case let .literal(.string(kind)) = c.1, !["perspective", "ortho", "follow"].contains(kind) {
                throw error("camera is .perspective(fov:), .ortho(size:) or .follow(\"id\", offset:, smoothing:)", loc)
            }
            if label == "camera", case let .record(r) = e, r.contains(where: { if $0.0 == "case", case .literal(.string("follow")) = $0.1 { return true } else { return false } }) {
                for (k, _) in r where !Codegen.follow3DLabels.contains(k) {
                    throw error("unknown follow camera argument \(k) (\(Codegen.follow3DLabels.filter { !$0.hasPrefix("_") && $0 != "case" }.sorted().joined(separator: ", ")))", loc)
                }
            }
            if label == "camera", case let .enumCase(kind) = e, !["perspective", "ortho"].contains(kind) {
                throw error("camera is .perspective(fov:), .ortho(size:) or .follow(\"id\", offset:, smoothing:)", loc)
            }
            if label == "fields" { try validateFields(e, loc) }
            fields.append((label, e))
        }
        return Prop(.scene3d, try propValue(.record(fields), scope))
    }

    private static func setField(_ key: String, _ value: ExprAST, in fields: inout [(String, ExprAST)]) {
        if let i = fields.firstIndex(where: { $0.0 == key }) { fields[i].1 = value } else { fields.append((key, value)) }
    }

    private func validatedEnumCase(_ expr: ExprAST, allowed: Set<String>, subject: String, loc: Location) throws -> String {
        guard case let .enumCase(choice) = expr, allowed.contains(choice) else {
            throw error("\(subject) is one of \(allowed.sorted().map { "." + $0 }.joined(separator: ", "))", loc)
        }
        return choice
    }

    private func parse3DModifierFields(
        _ m: Modifier,
        name: String,
        allowed: Set<String>,
        positional: [String],
        rejectDuplicates: Bool = false,
        transform: (String, ExprAST) throws -> ExprAST = { _, expr in expr }
    ) throws -> [(String, ExprAST)] {
        var fields: [(String, ExprAST)] = []
        for (i, a) in m.args.enumerated() {
            guard case let .expr(e) = a.value else { throw error("\(name) takes values, not actions", m.loc) }
            let label = a.label ?? (i < positional.count ? positional[i] : "")
            guard allowed.contains(label), !rejectDuplicates || !fields.contains(where: { $0.0 == label }) else {
                throw error("unknown \(name) argument \(label.isEmpty ? "#\(i + 1)" : label) (\(allowed.sorted().joined(separator: ", ")))", m.loc)
            }
            fields.append((label, try transform(label, e)))
        }
        return fields
    }

    mutating func node3D(_ name: String, _ args: [Arg], _ children: [ViewAST]?, _ trailing: [StmtAST]?, _ modifiers: [Modifier], _ scope: Scope, _ loc: Location) throws -> [Int32]? {
        var fields: [(String, ExprAST)] = []
        switch name {
        case "Mesh":
            Self.setField("kind", .literal(.string("mesh")), in: &fields)
            for (i, a) in args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("Mesh takes values", loc) }
                if a.label == nil && i == 0 {
                    let shape = try validatedEnumCase(e, allowed: Codegen.meshShapes, subject: "Mesh shape", loc: loc)
                    Self.setField("shape", .literal(.string(shape)), in: &fields)
                } else if let label = a.label, ["size", "color", "material"].contains(label) {
                    Self.setField(label, e, in: &fields)
                } else {
                    throw error("Mesh takes a shape, then size:, color: and material:", loc)
                }
            }
            if !fields.contains(where: { $0.0 == "shape" }) { Self.setField("shape", .literal(.string("box")), in: &fields) }
        case "Light":
            Self.setField("kind", .literal(.string("light")), in: &fields)
            for (i, a) in args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("Light takes values", loc) }
                if a.label == nil && i == 0 {
                    let kind = try validatedEnumCase(e, allowed: Codegen.lightKinds, subject: "Light", loc: loc)
                    Self.setField("light", .literal(.string(kind)), in: &fields)
                } else if let label = a.label, Codegen.lightLabels.contains(label) {
                    Self.setField(label, e, in: &fields)
                } else {
                    throw error("Light takes a kind, then \(Codegen.lightLabels.sorted().map { $0 + ":" }.joined(separator: ", "))", loc)
                }
            }
            if !fields.contains(where: { $0.0 == "light" }) { Self.setField("light", .literal(.string("directional")), in: &fields) }
        case "Terrain":
            Self.setField("kind", .literal(.string("terrain")), in: &fields)
            Self.setField("terrain", try terrainArguments(args, scope, loc), in: &fields)
        case "Voxels":
            Self.setField("kind", .literal(.string("voxels")), in: &fields)
            if args.count == 1, args[0].label == nil, case let .expr(e) = args[0].value {
                guard case let .literal(.string(model)) = e else { throw error("Voxels(\"name\") names a top-level voxels declaration", loc) }
                Self.setField("model", .literal(try namedVoxelModel(model, loc)), in: &fields)
            } else {
                var labelled: [(String?, ExprAST)] = []
                for a in args {
                    guard case let .expr(e) = a.value else { throw error("Voxels takes values", loc) }
                    labelled.append((a.label, e))
                }
                Self.setField("model", .literal(try voxelModel(labelled, scope, loc)), in: &fields)
            }
        case "Model":
            Self.setField("kind", .literal(.string("model")), in: &fields)
            var hasAsset = false
            for (i, a) in args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("Model takes values", loc) }
                if (a.label == nil && i == 0) || a.label == "asset" {
                    Self.setField("asset", e, in: &fields)
                    hasAsset = true
                } else if let label = a.label, ["color", "material"].contains(label) {
                    Self.setField(label, e, in: &fields)
                } else {
                    throw error("Model takes an asset name, then optional color: and material:", loc)
                }
            }
            guard hasAsset else { throw error("Model(\"asset.usdz\") needs an asset name", loc) }
        case "Group":
            Self.setField("kind", .literal(.string("group")), in: &fields)
            guard args.isEmpty else { throw error("Group takes no arguments inside Scene3D", loc) }
        case "Panel3D":
            Self.setField("kind", .literal(.string("panel")), in: &fields)
            var panel: [(String, ExprAST)] = [("mode", .literal(.string("layers")))]
            for (i, a) in args.enumerated() {
                guard case let .expr(e) = a.value else { throw error("Panel3D takes values", loc) }
                if a.label == nil && i == 0 {
                    guard case let .enumCase(mode) = e, Codegen.panelModes.contains(mode) else { throw error("Panel3D mode is .layers or .texture", loc) }
                    panel[0].1 = .literal(.string(mode))
                } else if a.label == "width" {
                    panel.append(("width", e))
                } else if a.label == "depth" {
                    guard case let .enumCase(d) = e, Codegen.panelDepths.contains(d) else { throw error("Panel3D depth: is .auto, .front or .back", loc) }
                    panel.append(("depth", .literal(.string(d))))
                } else {
                    throw error("Panel3D takes a mode (.layers or .texture), then width: and depth:", loc)
                }
            }
            guard let children else { throw error("Panel3D { … } needs its views", loc) }
            panel3D = true
            return try panel3DNode(fields: fields, panel: panel, children, trailing, modifiers, scope, loc)
        default:
            guard in3D else { return nil }
            throw error("only Mesh, Light, Voxels, Terrain, Model, Group, Panel3D, for, if and components go inside Scene3D(camera:); \(name) is not a 3D node", loc)
        }
        guard name == "Group" || name == "Model" || children == nil else { throw error("\(name) takes no children", loc) }
        let (rest, all) = try node3DModifiers(modifiers, fields, terrain: name == "Terrain")
        var props: [Prop] = [Prop(.node3d, try propValue(.record(all), scope))]
        var childIdx: [Int32] = []
        if let c = children {
            let was = in3D
            in3D = true
            defer { in3D = was }
            childIdx = try views(c, scope)
        }
        for m in rest { try modifier(m, props: &props, scope: scope) }
        if let t = trailing { props.append(Prop(.onTap, .action(try action(t, scope)))) }
        return [add(Node(kind: (name == "Group" || name == "Model") ? .zstack : .rect, props: dedupe(props), children: childIdx))]
    }

    static let panel3DModifiers: Set<String> = ["position", "rotation", "scale", "move", "spin", "tag", "visible", "castShadow", "receiveShadow", "material", "attach"]

    mutating func node3DModifiers(_ modifiers: [Modifier], _ input: [(String, ExprAST)], only: Set<String>? = nil, terrain: Bool = false) throws -> ([Modifier], [(String, ExprAST)]) {
        var fields = input
        var rest: [Modifier] = []
        var joints: [ExprAST] = []
        var mixes: [ExprAST] = []
        for m in modifiers {
            if m.name == "mix", only == nil {
                mixes.append(try mix3D(m))
                guard mixes.count <= 4 else { throw error("at most 4 .mix layers per model", m.loc) }
                Self.setField("mix", .list(mixes), in: &fields)
                continue
            }
            if m.name == "body3d", only == nil {
                Self.setField("body", try body3D(m, terrain: terrain), in: &fields)
                continue
            }
            if m.name == "joint3d", only == nil {
                joints.append(try joint3D(m))
                guard joints.count <= Codegen.maxJoints3DPerNode else { throw error("at most \(Codegen.maxJoints3DPerNode) joints per node", m.loc) }
                Self.setField("joints", .list(joints), in: &fields)
                continue
            }
            if m.name == "play", only == nil {
                Self.setField("play", try play3D(m), in: &fields)
                continue
            }
            if m.name == "stop", only == nil {
                if m.args.isEmpty {
                    Self.setField("stop", .literal(.bool(true)), in: &fields)
                } else if m.args.count == 1, m.args[0].label == nil, case let .expr(e) = m.args[0].value {
                    Self.setField("stop", e, in: &fields)
                } else {
                    throw error(".stop takes no arguments or one boolean", m.loc)
                }
                continue
            }
            if m.name == "attach", only?.contains("attach") ?? true {
                Self.setField("attach", try attach3D(m), in: &fields)
                continue
            }
            guard let key = Codegen.node3DModifiers[m.name], only?.contains(m.name) ?? true else {
                guard m.views == nil else { throw error(".\(m.name) { } doesn't apply to 3D nodes", m.loc) }
                rest.append(m)
                continue
            }
            var values: [ExprAST] = []
            for a in m.args {
                guard case let .expr(e) = a.value else { throw error(".\(m.name) takes values", m.loc) }
                if key == "move", a.label == "wrap" { Self.setField("wrap", e, in: &fields); continue }
                guard a.label == nil else { throw error(".\(m.name) takes unlabelled values\(key == "move" ? " and wrap:" : "")", m.loc) }
                values.append(e)
            }
            switch values.count {
            case 0: Self.setField(key, .literal(.bool(true)), in: &fields)
            case 1: Self.setField(key, values[0], in: &fields)
            default: Self.setField(key, .list(values), in: &fields)
            }
        }
        return (rest, fields)
    }

    mutating func panel3DNode(fields: [(String, ExprAST)], panel: [(String, ExprAST)], _ children: [ViewAST], _ trailing: [StmtAST]?, _ modifiers: [Modifier], _ scope: Scope, _ loc: Location) throws -> [Int32] {
        let (rest, all) = try node3DModifiers(modifiers, fields, only: Codegen.panel3DModifiers)
        var props: [Prop] = [Prop(.node3d, try propValue(.record(all), scope)), Prop(.panel3d, try propValue(.record(panel), scope))]
        let was = in3D
        in3D = false
        defer { in3D = was }
        let childIdx = try views(children, scope)
        for m in rest { try modifier(m, props: &props, scope: scope) }
        if let t = trailing { props.append(Prop(.onTap, .action(try action(t, scope)))) }
        return [add(Node(kind: .zstack, props: dedupe(props), children: childIdx))]
    }

    mutating func body3D(_ m: Modifier, terrain: Bool) throws -> ExprAST {
        var terrainNonStatic = false
        var fields = try parse3DModifierFields(m, name: "body3d", allowed: Codegen.body3DLabels, positional: ["type"]) { label, expr in
            guard ["type", "shape", "material"].contains(label) else { return expr }
            let allowed = label == "type" ? Codegen.body3DTypes : (label == "material" ? Codegen.physicsMaterials : Codegen.body3DShapes)
            let choice = try validatedEnumCase(expr, allowed: allowed, subject: "body3d \(label)", loc: m.loc)
            if terrain && label == "type" && choice != "static" { terrainNonStatic = true }
            return .literal(.string(terrain && label == "type" ? "static" : choice))
        }
        if terrainNonStatic { warnings.append(error("Terrain uses a static heightfield body", m.loc)) }
        if !fields.contains(where: { $0.0 == "type" }) { fields.append(("type", .literal(.string(terrain ? "static" : "dynamic")))) }
        return .record(fields)
    }

    func joint3D(_ m: Modifier) throws -> ExprAST {
        var fields = try parse3DModifierFields(m, name: "joint3d", allowed: Codegen.joint3DLabels, positional: ["to"]) { label, expr in
            guard label == "kind" else { return expr }
            return .literal(.string(try validatedEnumCase(expr, allowed: Codegen.joint3DKinds, subject: "joint3d kind", loc: m.loc)))
        }
        if !fields.contains(where: { $0.0 == "kind" }) { fields.append(("kind", .literal(.string("ball")))) }
        return .record(fields)
    }

    func play3D(_ m: Modifier) throws -> ExprAST {
        let fields = try parse3DModifierFields(m, name: ".play", allowed: Codegen.play3DLabels, positional: ["clip"])
        guard fields.contains(where: { $0.0 == "clip" }) else {
            throw error(".play(\"clip\", loop:, blend:) needs a clip name", m.loc)
        }
        return .record(fields)
    }

    func mix3D(_ m: Modifier) throws -> ExprAST {
        let fields = try parse3DModifierFields(m, name: ".mix", allowed: Codegen.mix3DLabels, positional: ["clip", "weight"], rejectDuplicates: true)
        guard fields.contains(where: { $0.0 == "clip" }) else {
            throw error(".mix(\"clip\", weight:) needs a clip name", m.loc)
        }
        return .record(fields)
    }

    func attach3D(_ m: Modifier) throws -> ExprAST {
        let fields = try parse3DModifierFields(m, name: ".attach", allowed: Codegen.attach3DLabels, positional: ["joint"])
        guard fields.contains(where: { $0.0 == "joint" || $0.0 == "to" }) else {
            throw error(".attach(\"joint\"), .attach(to: \"id\") or .attach(to: \"id\", joint: \"name\") needs a joint or a node", m.loc)
        }
        return .record(fields)
    }

    mutating func namedVoxelModel(_ name: String, _ loc: Location) throws -> Value {
        if let v = voxelCache[name] { return v }
        guard let decl = file.voxels.first(where: { $0.name == name }) else { throw error("unknown voxels \(name)", loc) }
        let v = try voxelModel(decl.args, Scope(parent: nil), decl.loc)
        voxelCache[name] = v
        return v
    }

    static func hexColor(_ v: Value) -> Int? {
        if let i = v.asInt, i >= 0, i <= 0xFFFFFF { return i }
        guard case var .string(s) = v else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let n = Int(s, radix: 16) else { return nil }
        return n
    }

    mutating func voxelModel(_ args: [(String?, ExprAST)], _ scope: Scope, _ loc: Location) throws -> Value {
        var palette: [(String, Int)] = []
        var size: [Int] = []
        var data = ""
        var scale = 1.0 / 16
        for (label, e) in args {
            guard let label else { throw error("voxels take palette:, size:, data: and scale:", loc) }
            guard let v = try constant(e, scope) else { throw error("voxels \(label): must be a constant", loc) }
            switch label {
            case "palette":
                guard case let .record(r) = v else { throw error("voxels palette: is a record [\"a\": \"#rrggbb\", …]", loc) }
                for k in r.keys {
                    guard k.count == 1, k != ".", !(k.first?.isWhitespace ?? true), let value = r[k] else { throw error("voxels palette keys are single characters (not \".\" or space)", loc) }
                    guard let c = Codegen.hexColor(value) else { throw error("voxels palette colour for \(k) is \"#rrggbb\"", loc) }
                    palette.append((k, c))
                }
                guard palette.count <= Codegen.maxVoxelColors else { throw error("at most \(Codegen.maxVoxelColors) voxel colours", loc) }
            case "size":
                guard case let .list(l) = v, l.count == 3 else { throw error("voxels size: is [x, y, z]", loc) }
                size = l.compactMap { $0.asInt }
                guard size.count == 3, size.allSatisfy({ $0 >= 1 && $0 <= Codegen.maxVoxelSide }) else { throw error("voxels size: is [x, y, z], each 1…\(Codegen.maxVoxelSide)", loc) }
            case "data":
                guard case let .string(s) = v else { throw error("voxels data: is a string", loc) }
                data = s
            case "scale":
                guard let d = v.asDouble, d.isFinite, d > 0, d <= 100 else { throw error("voxels scale: is a positive number", loc) }
                scale = d
            default:
                throw error("unknown voxels argument \(label) (data, palette, scale, size)", loc)
            }
        }
        guard size.count == 3 else { throw error("voxels need size: [x, y, z]", loc) }
        guard !palette.isEmpty else { throw error("voxels need a palette:", loc) }
        var index: [Character: Int] = [:]
        for (i, p) in palette.enumerated() { index[Character(p.0)] = i + 1 }
        let total = size[0] * size[1] * size[2]
        var cells: [UInt8] = []
        cells.reserveCapacity(total)
        for ch in data where !ch.isWhitespace {
            if ch == "." { cells.append(0); continue }
            guard let i = index[ch] else { throw error("voxels data uses \"\(ch)\", which is not in the palette", loc) }
            cells.append(UInt8(i))
        }
        guard cells.count == total else { throw error("voxels data has \(cells.count) cells, size [\(size[0]), \(size[1]), \(size[2])] needs \(total)", loc) }
        var grid = ""
        var i = 0
        while i < cells.count {
            var j = i + 1
            while j < cells.count && cells[j] == cells[i] { j += 1 }
            if j - i > 1 { grid += String(j - i) }
            grid.unicodeScalars.append(UnicodeScalar(65 + cells[i]))
            i = j
        }
        return .record(LoomRecord([
            "size": .list(size.map { .int($0) }),
            "palette": .list([.int(0)] + palette.map { .int($0.1) }),
            "grid": .string(grid),
            "scale": .double(scale),
        ]))
    }
}
