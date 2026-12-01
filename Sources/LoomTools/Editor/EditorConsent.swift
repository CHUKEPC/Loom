import AppKit
import LoomCore

public enum LoomEditorConsentState: Equatable {
    case allowed
    case blocked(title: String, detail: String)
}

public struct LoomEditorConsent {
    public var check: (LoomConsentSubject, Document, String) -> LoomEditorConsentState
    public var review: (LoomConsentSubject, Document, String, @escaping () -> Void) -> Void

    public init(check: @escaping (LoomConsentSubject, Document, String) -> LoomEditorConsentState,
                review: @escaping (LoomConsentSubject, Document, String, @escaping () -> Void) -> Void) {
        self.check = check
        self.review = review
    }
}

extension LoomEditorView {
    public static var consent: LoomEditorConsent?

    public static func recheckConsent() {
        for editor in liveEditors.allObjects {
            editor.recheckConsent()
        }
        recheckPreviewPanes()
    }

    public var configuration: LoomEditorConfiguration { config }


    func consentState(_ document: Document, source: String) -> LoomEditorConsentState {
        LoomEditorView.consent?.check(self, document, source) ?? .allowed
    }

    func recheckConsent() {
        if let blocked = blockedCompilation {
            applyCompilation(.success(blocked))
        } else if let compilation {
            applyCompilation(.success(compilation))
        }
    }

    func reviewConsent() {
        guard let blocked = blockedCompilation, let consent = LoomEditorView.consent else { return }
        consent.review(self, blocked.document, blocked.source) { [weak self] in
            guard let self else { return }
            if self.blockedCompilation?.source == blocked.source {
                self.applyCompilation(.success(blocked))
            } else {
                self.compile(immediately: true)
            }
        }
    }
}
