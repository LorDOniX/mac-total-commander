import AppKit
import CommanderCore
import SwiftUI

// Throttle before dispatching to the main actor, including batches with many small files.
final class TransferUpdates: @unchecked Sendable {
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
