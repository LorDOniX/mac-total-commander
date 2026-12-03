import AppKit
import CommanderCore
import SwiftUI

// Throttle before dispatching to the main actor, including batches with many small files.
private final class TransferUpdates: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    func shouldSend() -> Bool {
        lock.withLock {
            let now = Date()
            guard now.timeIntervalSince(last) >= 0.08 else { return false }
            last = now
            return true
        }
    }
}

@MainActor
extension CommanderModel {
    func startTransfer(_ sources: [URL], to destination: URL, kind: TransferKind, collision: TransferCollision) {
        guard !busy else { return }
        let cancellation = TransferCancellation()
        transferCancellation = cancellation
        transferProgress = TransferProgress(totalItems: sources.count)
        transferStarted = Date()
        transferStopping = false
        busy = true
        let title = kind == .copy ? "Kopírování" : "Přesun"
        operationTitle = title
        message = title
        let updates = TransferUpdates()
        let model = self
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                FileOperations.transfer(sources, to: destination, kind: kind, collision: collision, cancellation: cancellation) { value in
                    guard updates.shouldSend() else { return }
                    Task { @MainActor in
                        guard model.transferCancellation === cancellation else { return }
                        if model.transferProgress?.preparing == true && !value.preparing { model.transferStarted = Date() }
                        model.transferProgress = value
                    }
                }
            }.value
            transferCancellation = nil
            transferProgress = nil
            transferStopping = false
            busy = false
            refreshAll()
            message = "\(title): \(report.cancelled ? "zastaveno" : "hotovo") · dokončeno \(report.completed.count), přeskočeno \(report.skipped.count), chyby \(report.failures.count)"
            if !report.failures.isEmpty { alertMessage = message + "\n\n" + report.failures.joined(separator: "\n") }
            if terminateAfterTransfer { NSApp.reply(toApplicationShouldTerminate: true) }
        }
    }

    func cancelTransfer() {
        guard let transferCancellation else { return }
        transferStopping = true
        transferCancellation.cancel()
        message = "Zastavuji a uklízím nedokončenou kopii…"
    }
}

struct TransferView: View {
    @Bindable var model: CommanderModel
    let progress: TransferProgress

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(model.transferStopping ? "Zastavuji a uklízím…" : model.operationTitle)
                        .fontWeight(.semibold)
                    Text("\(min(progress.processedItems + 1, progress.totalItems)) / \(progress.totalItems) položek")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Zastavit", action: model.cancelTransfer)
                        .disabled(model.transferStopping)
                        .accessibilityLabel("Zastavit přenos")
                }
                Text(progress.currentPath.isEmpty ? "Příprava…" : progress.currentPath)
                    .lineLimit(1).truncationMode(.middle).help(progress.currentPath)
                if progress.preparing || progress.totalBytes == 0 {
                    ProgressView().progressViewStyle(.linear)
                } else {
                    ProgressView(value: Double(min(progress.copiedBytes, progress.totalBytes)), total: Double(progress.totalBytes))
                }
                HStack {
                    Text(progress.preparing ? "Zjišťuji velikost a obsah…" : "\(bytes(progress.copiedBytes)) / \(bytes(progress.totalBytes))")
                    Spacer()
                    if !progress.preparing && !model.transferStopping {
                        let elapsed = max(0.1, context.date.timeIntervalSince(model.transferStarted))
                        let speed = Double(progress.copiedBytes) / elapsed
                        if speed > 0 {
                            Text("\(bytes(Int64(speed))) / s")
                            let seconds = Double(max(0, progress.totalBytes - progress.copiedBytes)) / speed
                            if seconds.isFinite, seconds < 86400 * 100 {
                                Text("· zbývá přibližně \(Int(seconds) / 60) min \(Int(seconds) % 60) s")
                            }
                        }
                    }
                }.foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.white.opacity(0.65))
            .overlay(alignment: .top) { Divider() }
        }
    }
    private func bytes(_ value: Int64) -> String { DisplayFormat.size(value, exact: false) }
}
