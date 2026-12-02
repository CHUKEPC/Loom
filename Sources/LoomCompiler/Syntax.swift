import LoomCore

public struct CompileError: Error, CustomStringConvertible {
    public let message: String
    public let line: Int
    public let column: Int
    public var file: String? = nil
    public var strict = false
    public var description: String { "\(line):\(column): \(message)" }
}

struct Location { var line: Int; var column: Int; var offset: Int = 0 }

enum TokenKind: Equatable {
    case ident(String)
    case number(Double, isInt: Bool)
    case string(String)
    case symbol(String)
    case eof
}

struct Token {
    var kind: TokenKind
    var loc: Location
    var end: Int = 0
    var contentLine: Int = 0
    var interpolations: [Location] = []
}

struct Lexer {
    let chars: [Character]
    var i = 0
    var line = 1
    var col = 1
    var u16 = 0
    var comments: [(Int, Int)] = []
    var produced: [Token] = []

    init(_ source: String, offsetBase: Int = 0) {
        chars = Array(source)
        u16 = offsetBase
    }

    private static let symbolsByFirstCharacter: [Character: [(text: String, characters: [Character])]] = {
        let symbols = ["...", "&&", "||", "=>", "==", "!=", "<=", ">=", "+=", "-=", "*=", "??", "?.", "->", "{", "}", "(", ")", "[", "]", ",", ":", ".", "=", "+", "-", "*", "/", "%", "<", ">", "!", "?", "$"]
        let candidates = symbols.map { (text: $0, characters: Array($0)) }
        return Dictionary(grouping: candidates, by: { $0.characters[0] })
    }()

    func isPercentEnd(_ from: Int) -> Bool {
        var j = from
        while j < chars.count, chars[j] == " " || chars[j] == "\t" { j += 1 }
        guard j < chars.count else { return true }
        return [")", ",", "]", "}", ";", "\n", "\r\n"].contains(chars[j])
    }

    mutating func advance() {
        u16 += chars[i].utf16.count
        if chars[i] == "\n" || chars[i] == "\r\n" { line += 1; col = 1 } else { col += 1 }
        i += 1
    }

    mutating func tokens() throws -> [Token] {
        produced = []
        produced.reserveCapacity(chars.count / 3 + 1)
        while true {
            skipTrivia()
            let loc = Location(line: line, column: col, offset: u16)
            guard i < chars.count else {
                produced.append(Token(kind: .eof, loc: loc, end: u16))
                return produced
            }
            let c = chars[i]
            if c.isLetter || c == "_" || c == "@" {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "@" { s.append(chars[i]); advance() }
                produced.append(Token(kind: .ident(s), loc: loc, end: u16))
            } else if c.isNumber {
                var s = ""
                var isInt = true
                while i < chars.count, chars[i].isNumber || chars[i] == "_" || (chars[i] == "." && isInt && i + 1 < chars.count && chars[i + 1].isNumber) {
                    if chars[i] == "." { isInt = false }
                    if chars[i] != "_" { s.append(chars[i]) }
                    advance()
                }
                guard let v = Double(s) else { throw CompileError(message: "bad number \(s)", line: loc.line, column: loc.column) }
                if i < chars.count, chars[i] == "%", isPercentEnd(i + 1) {
                    advance()
                    produced.append(Token(kind: .string(s + "%"), loc: loc, end: u16))
                    continue
                }
                produced.append(Token(kind: .number(v, isInt: isInt), loc: loc, end: u16))
            } else if c == "\"", i + 2 < chars.count, chars[i + 1] == "\"", chars[i + 2] == "\"" {
                advance(); advance(); advance()
                if i < chars.count, chars[i] == "\n" || chars[i] == "\r\n" { advance() }
                let contentLine = line
                var s = ""
                while true {
                    guard i < chars.count else { throw CompileError(message: "unterminated \"\"\" string", line: loc.line, column: loc.column) }
                    if chars[i] == "\"", i + 2 < chars.count, chars[i + 1] == "\"", chars[i + 2] == "\"" {
                        advance(); advance(); advance()
                        break
                    }
                    s.append(chars[i] == "\u{1}" || chars[i] == "\u{2}" ? " " : chars[i])
                    advance()
                }
                produced.append(Token(kind: .string(s), loc: loc, end: u16, contentLine: contentLine))
            } else if c == "\"" {
                advance()
                var s = ""
                var depth = 0
                var interpolations: [Location] = []
                while true {
                    guard i < chars.count else { throw CompileError(message: "unterminated string", line: loc.line, column: loc.column) }
                    let ch = chars[i]
                    if ch == "\"" && depth == 0 { advance(); break }
                    if ch == "\\" && i + 1 < chars.count && depth == 0 {
                        let n = chars[i + 1]
                        advance(); advance()
                        switch n {
                        case "n": s.append("\n")
                        case "t": s.append("\t")
                        case "(":
                            s.append("\u{1}")
                            depth = 1
                            interpolations.append(Location(line: line, column: col, offset: u16))
                        default: s.append(n)
                        }
                        continue
                    }
                    if depth > 0 {
                        if ch == "(" { depth += 1 }
                        if ch == ")" {
                            depth -= 1
                            if depth == 0 { s.append("\u{2}"); advance(); continue }
                        }
                    }
                    s.append(ch)
                    advance()
                }
                produced.append(Token(kind: .string(s), loc: loc, end: u16, interpolations: interpolations))
            } else {
                let match = Lexer.symbolsByFirstCharacter[c]?.first { symbol in
                    let end = i + symbol.characters.count
                    return end <= chars.count && chars[i..<end].elementsEqual(symbol.characters)
                }
                guard let match else { throw CompileError(message: "unexpected character '\(c)'", line: loc.line, column: loc.column) }
                for _ in match.characters { advance() }
                produced.append(Token(kind: .symbol(match.text), loc: loc, end: u16))
            }
        }
    }

    mutating func skipTrivia() {
        while i < chars.count {
            if chars[i].isWhitespace || chars[i] == ";" { advance(); continue }
            if chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "/" {
                let start = u16
                while i < chars.count && chars[i] != "\n" && chars[i] != "\r\n" { advance() }
                comments.append((start, u16))
                continue
            }
            if chars[i] == "/" && i + 1 < chars.count && chars[i + 1] == "*" {
                let start = u16
                advance(); advance()
                while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { advance() }
                if i + 1 < chars.count { advance(); advance() }
                comments.append((start, u16))
                continue
            }
            return
        }
    }
}

indirect enum ExprAST {
    case literal(Value)
    case ident(String, Location)
    case binding(String, Location)
    case enumCase(String)
    case interpolation([ExprAST])
    case list([ExprAST])
    case record([(String, ExprAST)])
    case unary(UnaryOp, ExprAST)
    case binary(BinaryOp, ExprAST, ExprAST)
    case ternary(ExprAST, ExprAST, ExprAST)
    case field(ExprAST, String, Location? = nil)
    case index(ExprAST, ExprAST)
    case call(String, [ExprAST], Location)
    case lambda([String], ExprAST, Location)
    case awaitCall(name: String, args: [ExprAST], timeout: ExprAST?, loc: Location)
}

indirect enum StmtAST {
    case assign(String, ExprAST, Location)
    case compound(String, BinaryOp, ExprAST, Location)
    case toggle(String, Location)
    case append(String, ExprAST, Location)
    case remove(String, ExprAST, Location)
    case setField(String, ExprAST, String, ExprAST, Location)
    case setIndex(String, ExprAST, ExprAST, Location)
    case emit(String, [ExprAST])
    case animate(Double, [StmtAST])
    case timer(LoomTimerKind, ExprAST?, ExprAST, TimerBinding, [StmtAST], Location)
    case cancelTimer(String, Location)
    case ifElse(ExprAST, [StmtAST], [StmtAST])
    case host(String, [ExprAST], Location)
    case local(String, ExprAST, mutable: Bool, Location, LoomType? = nil)
    case awaitStmt(name: String, args: [ExprAST], timeout: ExprAST?, loc: Location)
    case forEach(item: String, index: String?, items: ExprAST, body: [StmtAST], loc: Location)
    case tryCatch(body: [StmtAST], error: String?, catchBody: [StmtAST], loc: Location)
    case callAction(name: String, args: [ExprAST], loc: Location)
    case returnStmt(ExprAST?, Location)
}

enum ArgValue {
    case expr(ExprAST)
    case action([StmtAST])
}

struct Arg {
    var label: String?
    var value: ArgValue
}

struct Modifier {
    var name: String
    var args: [Arg]
    var loc: Location
    var views: [ViewAST]? = nil
}

indirect enum ViewAST {
    case call(name: String, args: [Arg], children: [ViewAST]?, trailingAction: [StmtAST]?, modifiers: [Modifier], loc: Location)
    case conditional(ExprAST, [ViewAST], [ViewAST]?)
    case forEach(item: String, index: String?, items: ExprAST, key: ExprAST?, body: [ViewAST], modifiers: [Modifier], loc: Location)
    case local(String, ExprAST, Location, LoomType? = nil)
    case content
    case slot(String, [ExprAST], [ViewAST]?, Location)
}

struct ComponentAST {
    var name: String
    var params: [(String, ExprAST?)]
    var body: [ViewAST]
    var paramTypes: [String: LoomType] = [:]
}

struct ActionFuncAST {
    var name: String
    var params: [String]
    var body: [StmtAST]
    var isAsync: Bool
    var loc: Location
}

struct PureBinding {
    var name: String
    var type: LoomType?
    var value: ExprAST
    var loc: Location
}

struct FileAST {
    var spans: [Int: Int] = [:]
    var imports: Set<String> = []
    var moduleImports: [ModuleImport] = []
    var constantNames: Set<String> = []
    var types: [String: TypeDeclaration] = [:]
    var stateTypes: [String: LoomType] = [:]
    var functionTypes: [String: FunctionTypes] = [:]
    var funcBindings: [String: [PureBinding]] = [:]
    var handlers: [(name: String, params: [String], body: [StmtAST], exclusive: Bool, loc: Location)] = []
    var sources: [(slot: String, call: String, args: [ExprAST], loc: Location)] = []
    var meta: [(key: String, value: ExprAST, loc: Location)] = []
    var shaders: [(name: String, source: String, loc: Location)] = []
    var title = ""
    var state: [(String, ExprAST, Location)] = []
    var components: [String: ComponentAST] = [:]
    var functions: [(name: String, params: [String], body: ExprAST, loc: Location)] = []
    var actionFunctions: [String: ActionFuncAST] = [:]
    var voxels: [(name: String, args: [(String?, ExprAST)], loc: Location)] = []
    var gameAssets: [(keyword: String, name: String, args: [(String?, ExprAST)], loc: Location)] = []
    var roots: [ViewAST] = []
}
