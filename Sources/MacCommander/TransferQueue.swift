import AppKit
import CommanderCore
import SwiftUI

struct QueuedTransfer: Identifiable, Codable, Sendable {
    let id: UUID
    let sources: [URL]
    let destination: URL
    let kind: TransferKind
    let collision: TransferCollision
    let verifyCopy: Bool
    var mergeDestination: FolderMergePlan.Destination?
    var nameMask: String?
    /// Batches of one copy share the answer given for all conflicts.
    var group: UUID?
    /// Chosen in the dialog, answers the questions of `ask`.
    var answer: ConflictAnswer?
    var destinationTitle: String { nameMask.map { destination.appendingPathComponent($0).path } ?? destination.path }
    var title: String {
        guard kind == .copy else { return "Přesun" }
        if mergeDestination != nil { return "Slučování složek" }
        return verifyCopy ? "Kopírování s ověřením" : "Kopírování"
    }
    var sourceTitle: String {
        guard let first = sources.first else { return "0 položek" }
        return first.lastPathComponent + (sources.count > 1 ? " a dalších \(sources.count - 1)" : "")
    }
    var collisionTitle: String {
        if answer == .replace { return "Nahradit existující soubory" }
        if answer == .replaceOlder { return "Nahradit jen starší soubory" }
        return switch collision {
        case .fail: "Při kolizi ohlásit chybu"
        case .skip: "Přeskočit existující"
        case .keepBoth: "Ponechat obě"
        case .ask: "Zeptat se u každé kolize"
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
        return ([summary, "Cíl: \(job.destinationTitle)", job.collisionTitle, "Zdroje:"] + sources + sourceNote + Array(report.failures.prefix(30)) + errorNote).joined(separator: "\n")
    }
}

enum ConflictAnswer: String, Codable, Sendable { case skip, replace, replaceOlder }

/// Names whose automatic replacement could destroy another source of the same batch.
struct RiskyNames {
    let job: UUID
    private let repeated: Set<String>
    private let paths: Set<String>

    init(_ job: QueuedTransfer) {
        self.job = job.id
        var seen: Set<String> = []
        repeated = Set(job.sources.map { Self.key($0.lastPathComponent) }.filter { !seen.insert($0).inserted })
        paths = Set(job.sources.map { Self.key($0.path) })
    }
    func contain(_ conflict: TransferConflict) -> Bool {
        repeated.contains(Self.key(conflict.source.lastPathComponent)) || paths.contains(Self.key(conflict.target.path))
    }
    private static func key(_ text: String) -> String { text.precomposedStringWithCanonicalMapping.lowercased() }
}

struct MergingFolder {
    var jobs: Set<UUID>
    var complete = true
    /// Source folders a move leaves behind, the deepest first.
    let leftovers: [URL]
}

typealias TransferExecutor = @Sendable (
    QueuedTransfer, TransferCancellation, @escaping @Sendable (Int, URL) throws -> Void,
    @escaping @Sendable (TransferProgress) -> Void
) -> OperationReport

@MainActor extension CommanderModel {
    var canAddTransfer: Bool { !terminateAfterTransfer && (!busy || activeTransfer != nil) }

    func startTransfer(_ sources: [URL], to destination: URL, kind: TransferKind, collision: TransferCollision, verifyCopy: Bool = false,
                       nameMask: String? = nil, group: UUID? = nil, answer: ConflictAnswer? = nil) {
        guard canAddTransfer, !sources.isEmpty else { return }
        let job = QueuedTransfer(id: UUID(), sources: sources, destination: destination, kind: kind, collision: collision, verifyCopy: verifyCopy,
                                 nameMask: nameMask, group: group, answer: answer)
        guard saveWaitingTransfers(transferQueue + [job]) else { return }
        if busy || transferQueuePaused { message = "Zařazeno do fronty: \(job.title) · \(sources.count) položek → \(job.destinationTitle)" }
        runNextTransfer()
    }

    /// A folder that already exists in the destination receives only the content, everything else is transferred whole.
    func startMergingTransfer(_ sources: [URL], to destination: URL, kind: TransferKind, collision: TransferCollision, verifyCopy: Bool = false,
                              answer: ConflictAnswer? = nil) {
        guard canAddTransfer, !sources.isEmpty else { return }
        let folders = sources.filter { mergesIntoExisting($0, in: destination) }
        let group = UUID()
        startTransfer(sources.filter { !folders.contains($0) }, to: destination, kind: kind, collision: collision, verifyCopy: verifyCopy,
                      group: group, answer: answer)
        guard !folders.isEmpty else { return }
        message = "Připravuji sloučení složek…"
        planningGroups.insert(group)
        Task {
            defer { planningGroups.remove(group); forgetFinishedAnswers() }
            for folder in folders {
                let target = destination.appendingPathComponent(folder.lastPathComponent)
                let result = await Task.detached(priority: .userInitiated) { Result { try FolderMergePlan.read(source: folder, target: target) } }.value
                do {
                    let plan = try result.get()
                    guard canAddTransfer else { throw CommanderError.message("Probíhá jiná operace. Zkuste to po jejím dokončení.") }
                    if plan.batches.isEmpty {
                        let failures = kind == .move ? await removeEmptyFolders(leftovers(of: plan, in: folder)) : []
                        unmark([folder])
                        message = "\(folder.lastPathComponent): v cíli už nic nechybí"
                        if kind == .move { refreshAll() }
                        if !failures.isEmpty { alertMessage = failures.joined(separator: "\n") }
                    } else { enqueueMerge(plan, kind: kind, collision: collision, verifyCopy: verifyCopy, folder: folder, group: group, answer: answer) }
                } catch { alertMessage = "Složku \(folder.lastPathComponent) se nepodařilo sloučit. \(error.localizedDescription)" }
            }
        }
    }

    /// Links, the same folder and nested folders keep the ordinary transfer with its own checks.
    private func mergesIntoExisting(_ source: URL, in destination: URL) -> Bool {
        func folderPath(_ url: URL) -> String? {
            var info = stat()
            guard url.isFileURL, lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
            return url.resolvingSymlinksInPath().standardizedFileURL.path
        }
        guard let from = folderPath(source), let to = folderPath(destination.appendingPathComponent(source.lastPathComponent)) else { return false }
        return from != to && !from.hasPrefix(to + "/") && !to.hasPrefix(from + "/")
    }

    func enqueueMerge(_ plan: FolderMergePlan, kind: TransferKind = .copy, collision: TransferCollision, verifyCopy: Bool = false,
                      folder: URL? = nil, group: UUID = UUID(), answer: ConflictAnswer? = nil) {
        guard canAddTransfer, !plan.batches.isEmpty else { return }
        let jobs = plan.batches.map { batch in
            QueuedTransfer(id: UUID(), sources: batch.sources, destination: batch.destination.url, kind: kind,
                           collision: collision, verifyCopy: verifyCopy, mergeDestination: batch.destination, group: group, answer: answer)
        }
        guard saveWaitingTransfers(transferQueue + jobs) else { return }
        if let folder {
            mergingFolders[folder] = MergingFolder(jobs: Set(jobs.map(\.id)), leftovers: kind == .move ? leftovers(of: plan, in: folder) : [])
        }
        message = "Slučování složek: zařazeno \(jobs.count) dávek"
        runNextTransfer()
    }

    func runNextTransfer() {
        guard !busy, !transferQueuePaused, !terminateAfterTransfer, alertMessage == nil,
              transferRecovery == nil, !transferQueue.isEmpty else { return }
        let job = transferQueue[0]
        guard saveWaitingTransfers(Array(transferQueue.dropFirst()), beginning: job) else { return }
        let cancellation = TransferCancellation { [weak self] conflict in
            Task { @MainActor in
                guard let self, self.activeTransfer?.id == job.id, !self.transferStopping else { return }
                if let decision = self.answerForAll(conflict, in: job) { self.transferCancellation?.resolve(conflict.id, with: decision) }
                else { self.transferConflict = conflict }
            }
        }
        activeTransfer = job
        transferCancellation = cancellation
        transferProgress = TransferProgress(totalItems: job.sources.count)
        transferStarted = Date()
        transferPausedAt = nil
        transferStopping = false
        busy = true
        operationTitle = job.title
        message = job.title
        let updates = TransferUpdates()
        let executor = transferExecutor
        let store = transferQueueStore
        let model = self
        Task {
            var report = await Task.detached(priority: .userInitiated) {
                executor(job, cancellation, { index, staging in
                    try store?.checkpoint(job, index: index, staging: staging)
                }) { value in
                    guard updates.shouldSend() else { return }
                    Task { @MainActor in
                        guard model.transferCancellation === cancellation else { return }
                        if model.transferProgress?.preparing == true && !value.preparing {
                            model.transferStarted = model.transferPausedAt ?? Date()
                        }
                        model.transferProgress = value
                    }
                }
            }.value
            if let store {
                do {
                    if report.interrupted { transferRecovery = store.active }
                    else { try store.finish() }
                } catch {
                    transferRecovery = store.active
                    transferQueueStorageIssue = "Výsledek dávky se nepodařilo uložit. \(error.localizedDescription)"
                }
                if transferRecovery != nil { transferQueuePaused = true }
            }
            report.failures += await finishMerging(job, complete: !report.cancelled && report.skipped.isEmpty && report.failures.isEmpty)
            transferConflict = nil
            transferCancellation = nil
            transferProgress = nil
            activeTransfer = nil
            transferPausedAt = nil
            transferStopping = false
            busy = false
            unmark(report.completed)
            forgetFinishedAnswers()
            refreshAll()
            let finished = FinishedTransfer(job: job, report: report)
            rememberTransfer(finished)
            recordOperation(job.title, report: report)
            message = finished.summary
            // A merge preview can enqueue several directory branches at once.
            if report.cancelled, job.mergeDestination != nil, !transferQueue.isEmpty {
                transferQueuePaused = true
            }
            if !report.failures.isEmpty && !terminateAfterTransfer {
                // Only batches that already wait are held, a later copy starts normally.
                if !transferQueue.isEmpty { transferQueuePaused = true }
                alertMessage = finished.detail + (transferQueuePaused
                    ? "\n\nDalší dávky jsou pozastavené. Po kontrole pokračujte tlačítkem Spustit frontu." : "")
            }
            if terminateAfterTransfer { NSApp.reply(toApplicationShouldTerminate: true) }
            else { runNextTransfer() }
        }
    }

    /// A merged folder loses its mark after its last batch, a skipped or failed item keeps it.
    private func finishMerging(_ job: QueuedTransfer, complete: Bool) async -> [String] {
        guard let (folder, current) = mergingFolders.first(where: { $0.value.jobs.contains(job.id) }) else { return [] }
        var merging = current
        merging.jobs.remove(job.id)
        merging.complete = merging.complete && complete
        mergingFolders[folder] = merging.jobs.isEmpty ? nil : merging
        guard merging.jobs.isEmpty else { return [] }
        if merging.complete { unmark([folder]) }
        return await removeEmptyFolders(merging.leftovers)
    }

    /// Batches removed from the queue no longer hold back the cleanup of a moved folder.
    private func abandonMerging(_ jobs: [QueuedTransfer]) {
        let jobs = jobs.filter { $0.mergeDestination != nil }
        guard !jobs.isEmpty else { return }
        Task {
            for job in jobs { _ = await finishMerging(job, complete: false) }
            if jobs.contains(where: { $0.kind == .move }) { refreshAll() }
        }
    }

    private func leftovers(of plan: FolderMergePlan, in folder: URL) -> [URL] {
        plan.rows.filter { $0.kind == .merge }.map(\.source).reversed() + [folder]
    }

    /// `rmdir` refuses a folder that still contains anything.
    private func removeEmptyFolders(_ folders: [URL]) async -> [String] {
        guard !folders.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            folders.compactMap { folder in
                guard rmdir(folder.path) != 0, ![ENOTEMPTY, EEXIST, ENOENT].contains(errno) else { return nil }
                return "Prázdnou složku \(folder.path) se nepodařilo odstranit. \(String(cString: strerror(errno)))"
            }
        }.value
    }

    private func answerForAll(_ conflict: TransferConflict, in job: QueuedTransfer) -> TransferConflictDecision? {
        guard let answer = conflictAnswers[job.group ?? job.id] ?? job.answer else { return nil }
        if answer == .skip { return .skip }
        if riskyNames?.job != job.id { riskyNames = RiskyNames(job) }
        guard conflict.canReplace, riskyNames?.contain(conflict) == false else { return nil }
        return answer == .replace || conflict.targetIsOlder ? .replace : .skip
    }

    private func forgetFinishedAnswers() {
        guard !conflictAnswers.isEmpty else { return }
        let used = Set((transferQueue + (activeTransfer.map { [$0] } ?? [])).map { $0.group ?? $0.id }).union(planningGroups)
        conflictAnswers = conflictAnswers.filter { used.contains($0.key) }
    }

    func resolveTransferConflict(_ conflict: TransferConflict, forAll answer: ConflictAnswer) {
        guard transferConflict?.id == conflict.id, let job = activeTransfer else { return }
        let decision: TransferConflictDecision = switch answer {
        case .skip: .skip
        case .replace: .replace
        case .replaceOlder: conflict.targetIsOlder ? .replace : .skip
        }
        guard conflict.canReplace || answer == .skip else { return }
        conflictAnswers[job.group ?? job.id] = answer
        resolveTransferConflict(conflict, decision: decision)
    }

    func resolveTransferConflict(_ conflict: TransferConflict, decision: TransferConflictDecision) {
        guard transferConflict?.id == conflict.id, decision != .replace || conflict.canReplace else { return }
        transferConflict = nil
        transferCancellation?.resolve(conflict.id, with: decision)
    }

    func resolveTransferRecovery(keepRemaining: Bool, retryCurrent: Bool = false) {
        guard let recovery = transferRecovery, activeTransfer == nil else { return }
        let job = recovery.job
        let sources = recovery.remainingSources
        var waiting = transferQueue
        if keepRemaining && !sources.isEmpty {
            waiting.insert(QueuedTransfer(id: UUID(), sources: sources, destination: job.destination, kind: job.kind,
                                          collision: job.collision, verifyCopy: job.verifyCopy, mergeDestination: job.mergeDestination,
                                          nameMask: job.nameMask, answer: job.answer), at: 0)
        }
        if retryCurrent, let source = recovery.currentSource {
            waiting.insert(QueuedTransfer(id: UUID(), sources: [source], destination: job.destination, kind: job.kind,
                                          collision: .ask, verifyCopy: job.verifyCopy, mergeDestination: job.mergeDestination,
                                          nameMask: job.nameMask), at: 0)
        }
        guard saveWaitingTransfers(waiting, resolvingRecovery: true) else { return }
        transferRecovery = nil
        transferQueuePaused = !waiting.isEmpty
        message = keepRemaining ? "Zbývající položky jsou připravené ve frontě." : "Obnova přerušené dávky byla uzavřena."
    }

    func rememberTransfer(_ result: FinishedTransfer) {
        transferHistory.insert(result, at: 0)
        if transferHistory.count > 20 { transferHistory.removeLast(transferHistory.count - 20) }
    }
    func cancelTransfer() {
        guard let transferCancellation else { return }
        transferStopping = true
        transferConflict = nil
        transferCancellation.cancel()
        message = "Zastavuji a uklízím nedokončenou kopii…"
    }
    func toggleActiveTransferPause() {
        guard let transferCancellation, !transferStopping else { return }
        if let pause = transferPausedAt {
            transferStarted += max(0, Date().timeIntervalSince(pause))
            transferPausedAt = nil
            transferCancellation.setPaused(false)
        } else {
            transferPausedAt = Date()
            transferCancellation.setPaused(true)
        }
    }
    func removeQueuedTransfer(_ id: UUID) {
        guard let index = transferQueue.firstIndex(where: { $0.id == id }) else { return }
        var waiting = transferQueue
        let job = waiting.remove(at: index)
        guard saveWaitingTransfers(waiting) else { return }
        var report = OperationReport(); report.cancelled = true
        rememberTransfer(FinishedTransfer(job: job, report: report))
        abandonMerging([job])
        if activeTransfer == nil { message = "Odebráno z fronty: \(job.sourceTitle)" }
    }
    func moveQueuedTransfer(_ id: UUID, by offset: Int) {
        guard offset == -1 || offset == 1,
              let index = transferQueue.firstIndex(where: { $0.id == id }),
              transferQueue.indices.contains(index + offset) else { return }
        var waiting = transferQueue
        waiting.swapAt(index, index + offset)
        _ = saveWaitingTransfers(waiting)
    }
    func stopAllTransfers() {
        let waiting = transferQueue
        if waiting.isEmpty || saveWaitingTransfers([]) {
            for job in waiting { var report = OperationReport(); report.cancelled = true; rememberTransfer(FinishedTransfer(job: job, report: report)) }
            abandonMerging(waiting)
            transferQueuePaused = false
            if transferCancellation == nil { message = "Čekající přenosy zrušeny" }
        }
        if transferCancellation != nil { cancelTransfer() }
    }
    func resumeTransfers() {
        guard alertMessage == nil, transferRecovery == nil else { return }
        transferQueuePaused = false
        runNextTransfer()
    }
}

struct TransferQueueView: View {
    @Bindable var model: CommanderModel
    var expanded = false
    @Environment(\.openWindow) private var openWindow
    @State private var showResults = false
    @State private var details: FinishedTransfer?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(model.transferQueue.count) čeká\(model.transferQueuePaused ? " · další dávky pozastavené" : "")").fontWeight(.medium)
                Spacer()
                if !expanded {
                    Button("Otevřít frontu") { openWindow.showQueue(for: model) }
                }
                if model.transferQueuePaused && model.transferRecovery == nil {
                    Button("Spustit frontu", action: model.resumeTransfers)
                } else if model.activeTransfer != nil || !model.transferQueue.isEmpty {
                    Button("Pozastavit další dávky") { model.transferQueuePaused = true }
                        .help("Právě běžící přenos pokračuje. Další dávka se spustí až po obnovení fronty.")
                }
                if model.activeTransfer != nil || !model.transferQueue.isEmpty {
                    Button("Zastavit vše", action: model.stopAllTransfers)
                }
                if model.activeTransfer == nil && model.transferQueue.isEmpty && model.transferRecovery == nil {
                    Button(model.transferHistory.isEmpty ? "Zavřít frontu" : "Skrýt výsledky") { model.transferHistory = []; model.transferQueuePaused = false }
                }
            }
            if let issue = model.transferQueueStorageIssue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
            if let recovery = model.transferRecovery {
                VStack(alignment: .leading, spacing: 5) {
                    Label("Přerušená dávka · \(recovery.job.title)", systemImage: "arrow.clockwise").fontWeight(.semibold)
                    Text("Cíl: \(recovery.job.destinationTitle)").textSelection(.enabled)
                    if let source = recovery.currentSource {
                        Text("Zkontrolujte výsledek u rozpracované položky: \(source.path)").textSelection(.enabled)
                    }
                    if let staging = recovery.staging {
                        Text("Umístění případné dočasné kopie: \(staging.path)").textSelection(.enabled)
                    }
                    HStack {
                        if !recovery.remainingSources.isEmpty {
                            Button("Obnovit zbývající (\(recovery.remainingSources.count))") {
                                model.resolveTransferRecovery(keepRemaining: true)
                            }
                        }
                        if recovery.currentSource != nil {
                            Button("Zařadit i rozpracovanou") {
                                model.resolveTransferRecovery(keepRemaining: true, retryCurrent: true)
                            }
                            .help("Přidá rozpracovanou položku jako samostatnou dávku s dotazem u kolize.")
                        }
                        Button("Uzavřít obnovu") { model.resolveTransferRecovery(keepRemaining: false) }
                    }
                }
            }
            if !model.transferQueue.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(model.transferQueue.enumerated()), id: \.element.id) { index, job in
                            HStack {
                                Text("\(index + 1). \(job.title) · \(job.sourceTitle) → \(job.destinationTitle)")
                                    .lineLimit(1).truncationMode(.middle).help(job.sources.prefix(10).map(\.path).joined(separator: "\n") + "\n" + job.collisionTitle)
                                Spacer()
                                Button {
                                    model.moveQueuedTransfer(job.id, by: -1)
                                } label: { Image(systemName: "arrow.up") }
                                    .disabled(index == 0)
                                    .help("Posunout dříve")
                                    .accessibilityLabel("Posunout dříve: \(job.sourceTitle)")
                                Button {
                                    model.moveQueuedTransfer(job.id, by: 1)
                                } label: { Image(systemName: "arrow.down") }
                                    .disabled(index == model.transferQueue.count - 1)
                                    .help("Posunout později")
                                    .accessibilityLabel("Posunout později: \(job.sourceTitle)")
                                Button("Odebrat") { model.removeQueuedTransfer(job.id) }
                            }
                        }
                    }
                }.frame(height: CGFloat(min(model.transferQueue.count, expanded ? 9 : 3)) * 25)
            }
            if let latest = model.transferHistory.first {
                Text(latest.summary).foregroundStyle(latest.report.failures.isEmpty ? Color.secondary : .red).lineLimit(1)
                DisclosureGroup("Výsledky přenosů (\(model.transferHistory.count))", isExpanded: $showResults) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(model.transferHistory) { result in
                                HStack {
                                    Text(result.summary + " → " + result.job.destinationTitle).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Podrobnosti") { details = result }
                                }
                            }
                        }
                    }.frame(height: CGFloat(min(model.transferHistory.count, expanded ? 8 : 4)) * 26)
                }
            }
        }
        .font(.system(size: 12)).padding(.horizontal, 12).padding(.vertical, 7)
        .background(Color.white.opacity(0.45)).overlay(alignment: .top) { Divider() }
        .sheet(item: $details) { TransferDetailsView(result: $0) }
    }
}

private struct TransferDetailsView: View {
    let result: FinishedTransfer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Podrobnosti přenosu").font(.headline)
            ScrollView {
                Text(result.detail).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(18).frame(width: 560, height: 330)
    }
}

struct TransferManagerView: View {
    @Bindable var model: CommanderModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Fronta přenosů", systemImage: "list.bullet.rectangle").font(.title2.bold())
                Spacer()
                Button("Souborové panely") {
                    if model.windowSlot == 0 { openWindow(id: "commander") }
                    else { openWindow(id: "additional-panel", value: model.windowSlot) }
                }
            }.padding(.horizontal, 12)
            if let job = model.activeTransfer, let progress = model.transferProgress {
                Text("\(job.sourceTitle) → \(job.destinationTitle)")
                    .lineLimit(1).truncationMode(.middle).padding(.horizontal, 12)
                TransferView(model: model, progress: progress)
            }
            ScrollView {
                TransferQueueView(model: model, expanded: true)
                if model.activeTransfer == nil && model.transferQueue.isEmpty && model.transferHistory.isEmpty && model.transferRecovery == nil {
                    Text("Přidejte kopírování nebo přesun přes F5 nebo F6. F2 v dialogu otevře tento přehled.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
            }
        }
        .padding(.vertical, 14)
        .frame(minWidth: 680, minHeight: 360)
        .background(MainWindowReader(model: model, queue: true))
    }
}
