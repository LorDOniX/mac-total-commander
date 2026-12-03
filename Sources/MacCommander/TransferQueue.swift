import AppKit
import CommanderCore
import SwiftUI

struct QueuedTransfer: Identifiable, Sendable {
    let id = UUID()
    let sources: [URL]
    let destination: URL
    let kind: TransferKind
    let collision: TransferCollision
    var title: String { kind == .copy ? "Kopírování" : "Přesun" }
    var sourceTitle: String {
        guard let first = sources.first else { return "0 položek" }
        return first.lastPathComponent + (sources.count > 1 ? " a dalších \(sources.count - 1)" : "")
    }
    var collisionTitle: String {
        switch collision {
        case .fail: "Při kolizi ohlásit chybu"
        case .skip: "Přeskočit existující"
        case .keepBoth: "Ponechat obě"
        }
    }
}

struct FinishedTransfer: Identifiable, Sendable {
    var id: UUID { job.id }
    let job: QueuedTransfer
    let report: OperationReport
    var summary: String {
        let state = (report.cancelled ? "zastaveno" : "hotovo") + (report.failures.isEmpty ? "" : " s chybami")
        return "\(job.title): \(state) · dokončeno \(report.completed.count), přeskočeno \(report.skipped.count), chyby \(report.failures.count)"
    }
    var detail: String {
        let sources = job.sources.prefix(50).map(\.path)
        let sourceNote = job.sources.count > 50 ? ["… a dalších \(job.sources.count - 50) zdrojů."] : []
        let errorNote = report.failures.count > 30 ? ["Zobrazeno prvních 30 chyb z \(report.failures.count)."] : []
        return ([summary, "Cíl: \(job.destination.path)", job.collisionTitle, "Zdroje:"] + sources + sourceNote + Array(report.failures.prefix(30)) + errorNote).joined(separator: "\n")
    }
}

typealias TransferExecutor = @Sendable (QueuedTransfer, TransferCancellation, @escaping @Sendable (TransferProgress) -> Void) -> OperationReport

@MainActor extension CommanderModel {
    var canAddTransfer: Bool { !terminateAfterTransfer && (!busy || activeTransfer != nil) }

    func startTransfer(_ sources: [URL], to destination: URL, kind: TransferKind, collision: TransferCollision) {
        guard canAddTransfer, !sources.isEmpty else { return }
        let job = QueuedTransfer(sources: sources, destination: destination, kind: kind, collision: collision)
        transferQueue.append(job)
        if busy || transferQueuePaused { message = "Zařazeno do fronty: \(job.title) · \(sources.count) položek → \(destination.path)" }
        runNextTransfer()
    }

    func runNextTransfer() {
        guard !busy, !transferQueuePaused, !terminateAfterTransfer, alertMessage == nil, !transferQueue.isEmpty else { return }
        let job = transferQueue.removeFirst()
        let cancellation = TransferCancellation()
        activeTransfer = job
        transferCancellation = cancellation
        transferProgress = TransferProgress(totalItems: job.sources.count)
        transferStarted = Date()
        transferStopping = false
        busy = true
        operationTitle = job.title
        message = job.title
        let updates = TransferUpdates()
        let executor = transferExecutor
        let model = self
        Task {
            let report = await Task.detached(priority: .userInitiated) {
                executor(job, cancellation) { value in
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
            activeTransfer = nil
            transferStopping = false
            busy = false
            refreshAll()
            let finished = FinishedTransfer(job: job, report: report)
            rememberTransfer(finished)
            message = finished.summary
            if !report.failures.isEmpty && !terminateAfterTransfer {
                transferQueuePaused = true
                alertMessage = finished.detail + "\n\nDalší dávky jsou pozastavené. Po kontrole pokračujte tlačítkem Spustit frontu."
            }
            if terminateAfterTransfer { NSApp.reply(toApplicationShouldTerminate: true) }
            else { runNextTransfer() }
        }
    }

    func rememberTransfer(_ result: FinishedTransfer) {
        transferHistory.insert(result, at: 0)
        if transferHistory.count > 20 { transferHistory.removeLast(transferHistory.count - 20) }
    }
    func cancelTransfer() {
        guard let transferCancellation else { return }
        transferStopping = true
        transferCancellation.cancel()
        message = "Zastavuji a uklízím nedokončenou kopii…"
    }
    func removeQueuedTransfer(_ id: UUID) {
        guard let index = transferQueue.firstIndex(where: { $0.id == id }) else { return }
        let job = transferQueue.remove(at: index)
        var report = OperationReport(); report.cancelled = true
        rememberTransfer(FinishedTransfer(job: job, report: report))
        if activeTransfer == nil { message = "Odebráno z fronty: \(job.sourceTitle)" }
    }
    func stopAllTransfers() {
        for job in transferQueue { var report = OperationReport(); report.cancelled = true; rememberTransfer(FinishedTransfer(job: job, report: report)) }
        transferQueue = []
        transferQueuePaused = false
        if transferCancellation != nil { cancelTransfer() }
        else { message = "Čekající přenosy zrušeny" }
    }
    func resumeTransfers() {
        guard alertMessage == nil else { return }
        transferQueuePaused = false
        runNextTransfer()
    }
}

struct TransferQueueView: View {
    @Bindable var model: CommanderModel
    @State private var showResults = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Fronta: \(model.transferQueue.count) čeká\(model.transferQueuePaused ? " · další dávky pozastavené" : "")").fontWeight(.medium)
                Spacer()
                if model.transferQueuePaused {
                    Button("Spustit frontu", action: model.resumeTransfers)
                } else if model.activeTransfer != nil || !model.transferQueue.isEmpty {
                    Button("Pozastavit další dávky") { model.transferQueuePaused = true }
                        .help("Právě běžící přenos pokračuje. Další dávka se spustí až po obnovení fronty.")
                }
                if model.activeTransfer != nil || !model.transferQueue.isEmpty {
                    Button("Zastavit vše", action: model.stopAllTransfers)
                }
                if model.activeTransfer == nil && model.transferQueue.isEmpty {
                    Button(model.transferHistory.isEmpty ? "Zavřít frontu" : "Skrýt výsledky") { model.transferHistory = []; model.transferQueuePaused = false }
                }
            }
            if !model.transferQueue.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(model.transferQueue.enumerated()), id: \.element.id) { index, job in
                            HStack {
                                Text("\(index + 1). \(job.title) · \(job.sourceTitle) → \(job.destination.path)")
                                    .lineLimit(1).truncationMode(.middle).help(job.sources.prefix(10).map(\.path).joined(separator: "\n") + "\n" + job.collisionTitle)
                                Spacer()
                                Button("Odebrat") { model.removeQueuedTransfer(job.id) }
                            }
                        }
                    }
                }.frame(height: CGFloat(min(model.transferQueue.count, 3)) * 25)
            }
            if let latest = model.transferHistory.first {
                Text(latest.summary).foregroundStyle(latest.report.failures.isEmpty ? Color.secondary : .red).lineLimit(1)
                DisclosureGroup("Výsledky přenosů (\(model.transferHistory.count))", isExpanded: $showResults) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(model.transferHistory) { result in
                                HStack {
                                    Text(result.summary + " → " + result.job.destination.path).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Podrobnosti") { model.alertMessage = result.detail }
                                }
                            }
                        }
                    }.frame(height: CGFloat(min(model.transferHistory.count, 4)) * 26)
                }
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.white.opacity(0.45)).overlay(alignment: .top) { Divider() }
    }
}
