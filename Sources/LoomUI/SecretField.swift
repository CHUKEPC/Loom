import AppKit
import LoomCore

public protocol LoomSecretInput: LoomNativeTextInput {
    var secretText: String { get }
    func setSecretText(_ text: String)
    func submitSecretText()
}

public final class LoomSecretField {
    public var onSubmit: ((String) -> Void)?
    public var onAttach: (() -> Void)?
    private weak var input: LoomSecretInput?

    public init() {}

    public var isAttached: Bool { input != nil }

    public var text: String { input?.secretText ?? "" }

    public func set(_ text: String) {
        input?.setSecretText(text)
    }

    public func clear() {
        guard let input, !input.secretText.isEmpty else { return }
        input.setSecretText("")
    }

    public func submit() {
        input?.submitSecretText()
    }

    @discardableResult
    public func focus() -> Bool {
        guard let input, let responder = input.responder, let window = input.view.window else { return false }
        return window.firstResponder === responder || window.makeFirstResponder(responder)
    }

    func attach(_ input: LoomSecretInput) {
        self.input = input
        onAttach?()
    }
}

extension LoomView {
    public func bindSecretField(_ name: String, _ field: LoomSecretField) {
        secretFields[name] = field
        for (id, control) in natives {
            guard let input = control as? LoomSecretInput, let e = renderer.controls[id], e.style.secretField == name else { continue }
            field.attach(input)
        }
        for (id, input) in fallbackSecrets {
            guard let e = renderer.controls[id], e.style.secretField == name else { continue }
            field.attach(input)
        }
    }

    public func secretField(_ name: String) -> LoomSecretField {
        if let field = secretFields[name] { return field }
        let field = LoomSecretField()
        bindSecretField(name, field)
        return field
    }

    func attachSecretField(_ e: Element, _ control: LoomNativeControl) {
        let name = e.style.secretField
        guard !name.isEmpty, let input = control as? LoomSecretInput else { return }
        secretField(name).attach(input)
    }

    func secretEdit(_ value: Value) -> Value {
        switch value {
        case let .record(fields):
            if let code = fields["code"] {
                return .record(["kind": fields["kind"] ?? .string("type"), "length": .int(code.text.utf16.count)])
            }
            if let text = fields["text"] {
                return .record(["kind": .string("type"), "length": .int(text.text.utf16.count)])
            }
            return .record(["kind": .string("type"), "length": .int(0)])
        default:
            return .record(["kind": .string("type"), "length": .int(value.text.utf16.count)])
        }
    }

    func performSecretEdit(_ e: Element, _ value: Value) {
        guard let action = e.style.onChange else { return }
        runtime.perform(action: action, on: e, arguments: [secretEdit(value)])
    }

    func performSecretSubmit(_ e: Element, _ text: String) {
        secretFields[e.style.secretField]?.onSubmit?(text)
        if let action = e.style.onTap { runtime.perform(action: action, on: e) }
    }
}

final class LoomFieldSecretInput: LoomSecretInput {
    let field: NSTextField
    private weak var owner: LoomView?
    private weak var element: Element?
    var onSubmit: ((String) -> Void)?

    init(field: NSTextField, owner: LoomView, element: Element) {
        self.field = field
        self.owner = owner
        self.element = element
    }

    var view: NSView { field }

    var responder: NSResponder? { field }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func shake() {
        NSSound.beep()
    }

    var secretText: String { field.stringValue }

    func setSecretText(_ text: String) {
        field.stringValue = text
    }

    func submitSecretText() {
        guard let owner, let element else { return }
        owner.performSecretSubmit(element, field.stringValue)
    }
}

extension LoomView {
    func attachFallbackSecret(_ e: Element, _ field: NSTextField, id: ObjectIdentifier) {
        guard !e.style.secretField.isEmpty else { return }
        let input = LoomFieldSecretInput(field: field, owner: self, element: e)
        fallbackSecrets[id] = input
        secretField(e.style.secretField).attach(input)
    }

    @_spi(LoomTools) public func automationTypeSecret(_ input: String, into element: Element) -> Bool {
        guard automationVisible(element), !element.style.disabled, element.kind == .textField || element.kind == .codeField else { return false }
        let control: LoomSecretInput? = (materialize(element) as? LoomSecretInput) ?? fallbackSecrets[ObjectIdentifier(element)]
        guard let control else { return false }
        let text = control.secretText + input
        control.setSecretText(text)
        let kind: Value = .string("type")
        performSecretEdit(element, element.kind == .codeField ? .record(["code": .string(control.secretText), "kind": kind]) : .string(control.secretText))
        return true
    }
}
