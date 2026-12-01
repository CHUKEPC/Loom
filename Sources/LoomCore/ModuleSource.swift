public struct LoomModuleSource {
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public typealias LoomModuleResolver = (_ path: String, _ importer: String?) throws -> LoomModuleSource
