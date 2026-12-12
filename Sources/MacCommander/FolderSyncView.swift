import CommanderCore
import SwiftUI

struct FolderSyncView: View {
    let model: CommanderModel
    let left: URL
    let right: URL
    @Environment(\.dismiss) private var dismiss
    @State private var direction: FolderSyncPlan.Direction = .both
    @State private var currentPlan: FolderSyncPlan?
    @State private var decisions: [Data: FolderSyncPlan.Decision] = [:]
    @State private var failure: String?
    @State private var report: OperationReport?
    @State private var scanner: Task<FolderSyncPlan, Error>?
    @State private var cancellation: TransferCancellation?
    @State private var progress = ""
    @State private var revision = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Synchronizovat složky").font(.title2.bold())
                Spacer()
                Picker("Směr", selection: $direction) {
                    ForEach(FolderSyncPlan.Direction.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.fixedSize().disabled(cancellation != nil)
            }
            LabeledContent("Vlevo", value: left.path)
            LabeledContent("Vpravo", value: right.path)
            contents
            Text("Rozdílné soubory vyžadují volbu verze. Položky se synchronizují kopírováním.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if scanner != nil || cancellation != nil {
                    Button("Zastavit") { scanner?.cancel(); cancellation?.cancel() }
                } else {
                    Button("Připravit nový náhled") { restart() }
                }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction).disabled(cancellation != nil)
                if let plan = currentPlan, report == nil {
                    let operations = selectedSteps(plan)
                    Button("Synchronizovat \(operations.count) položek") { apply(operations) }
                        .disabled(operations.isEmpty || model.busy)
                }
            }
        }
        .padding(22).frame(width: 870, height: 565)
        .interactiveDismissDisabled(cancellation != nil)
        .task(id: revision) { await scan() }
        .onChange(of: direction) { _, _ in restart() }
    }

    @ViewBuilder private var contents: some View {
        if cancellation != nil {
            VStack(spacing: 10) {
                ProgressView("Synchronizuji…")
                Text(progress).lineLimit(1).truncationMode(.middle)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let report {
            VStack(alignment: .leading, spacing: 10) {
                Text(report.cancelled ? "Synchronizace zastavena" : "Výsledek synchronizace").font(.headline)
                Text("Zkopírováno \(report.completed.count) · chyby \(report.failures.count)")
                List(Array(report.failures.enumerated()), id: \.offset) { _, failure in Text(failure).textSelection(.enabled) }
            }
        } else if let failure {
            Text(failure).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let plan = currentPlan {
            List(plan.rows) { row in
                HStack {
                    VStack(alignment: .leading) {
                        Text(row.path).lineLimit(1).truncationMode(.middle).help(row.path)
                        if let issue = row.issue { Text(issue).font(.caption).foregroundStyle(.secondary) }
                        else if row.conflict { Text("Rozdílný obsah").font(.caption).foregroundStyle(.orange) }
                    }
                    Spacer()
                    if row.left != nil || row.right != nil {
                        Picker("Akce pro \(row.path)", selection: Binding(get: { decisions[row.id] ?? row.defaultDecision }, set: {
                            decisions[row.id] = $0
                        })) {
                            Text(FolderSyncPlan.Decision.skip.rawValue).tag(FolderSyncPlan.Decision.skip)
                            if row.left != nil { Text(row.conflict ? FolderSyncPlan.Decision.leftToRight.rawValue : "Zkopírovat doprava →").tag(FolderSyncPlan.Decision.leftToRight) }
                            if row.right != nil { Text(row.conflict ? FolderSyncPlan.Decision.rightToLeft.rawValue : "← Zkopírovat doleva").tag(FolderSyncPlan.Decision.rightToLeft) }
                        }.labelsHidden().frame(width: 206)
                    }
                }
            }.overlay {
                if plan.rows.isEmpty { Text("Ve zvoleném směru není co synchronizovat.").foregroundStyle(.secondary) }
            }
        } else {
            ProgressView("Porovnávám obsah složek…").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func selectedSteps(_ plan: FolderSyncPlan) -> [FolderSyncPlan.Step] {
        plan.rows.compactMap { row in
            switch decisions[row.id] ?? row.defaultDecision {
            case .skip: nil
            case .leftToRight: row.left
            case .rightToLeft: row.right
            }
        }
    }

    private func restart() {
        currentPlan = nil
        report = nil
        failure = nil
        decisions = [:]
        revision += 1
    }

    private func scan() async {
        let run = revision
        let task = Task.detached(priority: .utility) { [left, right, direction] in
            try FolderSyncPlan.read(left: left, right: right, direction: direction)
        }
        scanner = task
        let result = await withTaskCancellationHandler { await task.result } onCancel: { task.cancel() }
        guard !Task.isCancelled, revision == run else { return }
        scanner = nil
        switch result {
        case .success(let plan): currentPlan = plan
        case .failure(let error): failure = error is CancellationError ? "Příprava náhledu zastavena." : error.localizedDescription
        }
    }

    private func apply(_ steps: [FolderSyncPlan.Step]) {
        guard !model.busy, !steps.isEmpty else { return }
        let control = TransferCancellation()
        cancellation = control
        model.busy = true
        model.operationTitle = "Synchronizace složek"
        let throttle = TransferUpdates()
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                FolderSyncPlan.apply(steps, cancellation: control) { index, count, path in
                    if throttle.shouldSend() {
                        Task { @MainActor in
                            if cancellation === control { progress = "\(index + 1) / \(count) · \(path)" }
                        }
                    }
                }
            }.value
            report = result
            cancellation = nil
            model.busy = false
            model.message = "Synchronizace · zkopírováno \(result.completed.count) · chyby \(result.failures.count)"
            model.recordOperation("Synchronizace složek", report: result)
            model.refreshAll()
            model.runNextTransfer()
        }
    }
}
