import AppKit

@MainActor
final class EmailComposer: NSObject, NSSharingServiceDelegate {
    private let service: NSSharingService
    private weak var model: CommanderModel?

    init?(model: CommanderModel, files: [URL]) {
        guard let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: files) else { return nil }
        self.model = model
        self.service = service
        super.init()
        service.delegate = self
    }

    func compose(_ files: [URL]) { service.perform(withItems: files) }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        if (error as NSError).code != NSUserCancelledError { model?.alertMessage = error.localizedDescription }
        model?.emailComposer = nil
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        model?.emailComposer = nil
    }
}

extension CommanderModel {
    var canComposeEmail: Bool {
        !busy && emailComposer == nil && tab.remote == nil && !selected.isEmpty &&
        selected.allSatisfy { !$0.isDirectory && $0.url.isFileURL }
    }

    func composeEmail() {
        guard canComposeEmail else { return }
        let files = selected.map(\.url)
        guard let composer = EmailComposer(model: self, files: files) else {
            alertMessage = "V macOS není k dispozici e-mailová aplikace pro vytvoření zprávy s vybranými přílohami."
            return
        }
        emailComposer = composer
        composer.compose(files)
    }
}
