import CommanderCore
import Foundation

/// One cancellable worker per visible table. A refresh invalidates even the
/// cached results of offscreen rows because descendants can change independently.
@MainActor
final class FolderSizeColumn {
    private var revision: UUID?
    private var values: [URL: DirectorySizeReport] = [:]
    private var order: [URL] = []
    private var pending: [URL] = []
    private var active: (url: URL, cancellation: DirectorySizeCancellation)?
    var changed: ((URL) -> Void)?

    func configure(revision: UUID?) {
        guard self.revision != revision else { return }
        self.revision = revision
        pending.removeAll()
        values.removeAll()
        order.removeAll()
        active?.cancellation.cancel()
    }

    func value(for url: URL) -> DirectorySizeReport? {
        if let value = values[url] { return value }
        let alreadyMeasuring = active?.url == url && active?.cancellation.isCancelled == false
        guard revision != nil, !alreadyMeasuring, !pending.contains(url) else { return nil }
        pending.append(url)
        // A fast scroll should not require measuring all the folders it passed.
        if pending.count > 80 { pending.removeFirst() }
        advance()
        return nil
    }

    private func advance() {
        guard active == nil, revision != nil, let url = pending.popLast() else { return }
        let cancellation = DirectorySizeCancellation()
        active = (url, cancellation)
        Task { [weak self] in
            let result = await Task.detached(priority: .utility) {
                DirectorySizeService.measure([url], cancellation: cancellation)
            }.value
            guard let self else { return }
            self.active = nil
            if !result.cancelled, !cancellation.isCancelled {
                if self.order.count == 256 { self.values.removeValue(forKey: self.order.removeFirst()) }
                self.order.append(url)
                self.values[url] = result
                self.changed?(url)
            }
            self.advance()
        }
    }
}
