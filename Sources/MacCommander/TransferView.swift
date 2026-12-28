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
    @FocusState private var skipFocused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(statusTitle).fontWeight(.semibold)
                    Text("\(min(progress.processedItems + 1, progress.totalItems)) / \(progress.totalItems) položek")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(model.transferPausedAt == nil ? "Pozastavit" : "Pokračovat", action: model.toggleActiveTransferPause)
                        .disabled(model.transferStopping || model.transferConflict != nil)
                        .help("Pozastaví nebo obnoví právě běžící přenos.")
                    Button("Zastavit", action: model.cancelTransfer)
                        .disabled(model.transferStopping)
                        .accessibilityLabel("Zastavit přenos")
                }
                if let conflict = model.transferConflict {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("V cíli už existuje položka se stejným názvem.").fontWeight(.medium)
                        Text("Zdroj: \(conflict.source.path)").textSelection(.enabled)
                        conflictDetails(conflict.sourceDetails, newer: conflict.targetIsOlder)
                        Text("Cíl: \(conflict.target.path)").textSelection(.enabled)
                        conflictDetails(conflict.targetDetails, newer: conflict.sourceIsOlder)
                        HStack {
                            Button("Přeskočit  ⌘1") { model.resolveTransferConflict(conflict, decision: .skip) }
                                .keyboardShortcut("1", modifiers: .command)
                                .focused($skipFocused)
                                .onChange(of: conflict.id, initial: true) { skipFocused = true }
                            Button("Ponechat obě  ⌘2") { model.resolveTransferConflict(conflict, decision: .keepBoth) }
                                .keyboardShortcut("2", modifiers: .command)
                            Button("Nahradit soubor  ⌘3") { model.resolveTransferConflict(conflict, decision: .replace) }
                                .keyboardShortcut("3", modifiers: .command)
                                .disabled(!conflict.canReplace)
                        }
                        HStack {
                            Button("Přeskočit vše  ⌥⌘1") { model.resolveTransferConflict(conflict, forAll: .skip) }
                                .keyboardShortcut("1", modifiers: [.command, .option])
                                .help("Přeskočí i všechny další kolize tohoto kopírování nebo přesunu.")
                            Button("Nahradit vše  ⌥⌘3") { model.resolveTransferConflict(conflict, forAll: .replace) }
                                .keyboardShortcut("3", modifiers: [.command, .option])
                                .disabled(!conflict.canReplace)
                                .help("Nahradí i všechny další stejnojmenné soubory. Původní verze nejde vrátit.")
                            Button("Nahradit starší  ⌥⌘4") { model.resolveTransferConflict(conflict, forAll: .replaceOlder) }
                                .keyboardShortcut("4", modifiers: [.command, .option])
                                .disabled(!conflict.canReplace)
                                .help("Nahradí soubory, které jsou v cíli starší než zdroj, ostatní přeskočí. Původní verze nejde vrátit.")
                        }
                    }
                } else {
                    Text(progress.currentPath.isEmpty ? "Příprava…" : progress.currentPath)
                        .lineLimit(1).truncationMode(.middle).help(progress.currentPath)
                }
                if progress.verifying, progress.comparisonBytes > 0 {
                    ProgressView(value: Double(progress.comparedBytes), total: Double(progress.comparisonBytes))
                } else if progress.preparing || progress.verifying || progress.totalBytes == 0 {
                    ProgressView().progressViewStyle(.linear)
                } else {
                    ProgressView(value: Double(min(progress.copiedBytes, progress.totalBytes)), total: Double(progress.totalBytes))
                }
                HStack {
                    if progress.verifying {
                        if progress.comparisonBytes > 0 {
                            Text("Ověřeno v souboru \(bytes(progress.comparedBytes)) / \(bytes(progress.comparisonBytes))")
                        }
                    } else {
                        Text(progress.preparing ? "Zjišťuji velikost a obsah…" : "\(bytes(progress.copiedBytes)) / \(bytes(progress.totalBytes))")
                    }
                    Spacer()
                    if !progress.preparing && !progress.verifying && !model.transferStopping && model.transferPausedAt == nil {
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
    private var statusTitle: String {
        if model.transferStopping { return "Zastavuji a uklízím…" }
        if model.transferConflict != nil { return "Čeká na rozhodnutí" }
        if model.transferPausedAt != nil { return "Přenos pozastaven" }
        return progress.verifying ? "Ověřuji obsah kopie…" : model.operationTitle
    }
    private func bytes(_ value: Int64) -> String { DisplayFormat.size(value, exact: false) }

    @ViewBuilder private func conflictDetails(_ details: TransferConflict.Details?, newer: Bool) -> some View {
        if let details {
            let size = details.bytes.map { "\($0.formatted()) B · " } ?? ""
            Text(size + details.modified.formatted(date: .numeric, time: .standard) + (newer ? " · novější" : ""))
                .foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
