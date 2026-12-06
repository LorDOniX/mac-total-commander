import CommanderCore
import SwiftUI

struct TextFileDiffView: View {
    let name: String
    let left: URL
    let right: URL
    let back: () -> Void
    @State private var result: Result<TextFileDiff, Error>?
    @State private var showUnchanged = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Rozdíly v textu", systemImage: "doc.text.magnifyingglass").font(.title2.bold())
                Spacer()
                Button("Zpět k porovnání", action: back).keyboardShortcut(.cancelAction)
            }
            Text(name).font(.headline).lineLimit(1).truncationMode(.middle).help(name)
            HStack(alignment: .top, spacing: 20) {
                path("Vlevo", left)
                path("Vpravo", right)
            }
            switch result {
            case .success(let diff):
                if diff.additions == 0 && diff.removals == 0 {
                    Label("Text je shodný", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    lines(diff)
                    HStack {
                        Label("Odebráno \(diff.removals)", systemImage: "minus.circle").foregroundStyle(.red)
                        Label("Přidáno \(diff.additions)", systemImage: "plus.circle").foregroundStyle(.green)
                        Spacer()
                        Toggle("Zobrazit nezměněné řádky", isOn: $showUnchanged)
                    }.font(.callout)
                }
            case .failure(let error):
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case nil:
                ProgressView("Porovnávám text…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            let worker = Task.detached(priority: .utility) { [left, right] in
                try TextFileDiff.read(left: left, right: right)
            }
            let outcome = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            if !Task.isCancelled { result = outcome }
        }
    }

    private func path(_ label: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold))
            Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lines(_ diff: TextFileDiff) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Vlevo").frame(width: 42, alignment: .trailing)
                Text("Vpravo").frame(width: 42, alignment: .trailing)
                Spacer()
            }.padding(.horizontal, 10).padding(.vertical, 5).font(.caption).foregroundStyle(.secondary)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(showUnchanged ? diff.lines : diff.lines.filter { $0.kind != .context }) { row in
                        line(row)
                    }
                }
            }
        }
        .background(.background)
        .overlay { RoundedRectangle(cornerRadius: 4).stroke(.quaternary) }
    }

    private func line(_ row: TextFileDiff.Line) -> some View {
        let tone: Color = switch row.kind {
        case .removed: .red
        case .added: .green
        case .context: .clear
        }
        let marker = switch row.kind {
        case .removed: "−"
        case .added: "+"
        case .context: " "
        }
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            number(row.leftNumber)
            number(row.rightNumber)
            Text(marker).foregroundStyle(tone).accessibilityHidden(true)
            Text(verbatim: row.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if row.hasBOM { Text("BOM").font(.caption2).foregroundStyle(.secondary) }
            if row.ending != .lf {
                Text(row.ending == .crlf ? "CRLF" : "bez konce řádku")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.font(.system(.body, design: .monospaced))
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(tone.opacity(0.09))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(row.kind == .removed ? "Odebraný řádek" : (row.kind == .added ? "Přidaný řádek" : "Nezměněný řádek"))
            .accessibilityValue(accessibilityLine(row))
    }

    private func number(_ number: Int?) -> some View {
        Text(number.map(String.init) ?? "").foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
    }

    private func accessibilityLine(_ row: TextFileDiff.Line) -> String {
        var parts = [row.leftNumber.map { "Vlevo \($0)" }, row.rightNumber.map { "Vpravo \($0)" }].compactMap { $0 }
        parts.append(row.text)
        if row.hasBOM { parts.append("BOM") }
        if row.ending != .lf { parts.append(row.ending == .crlf ? "CRLF" : "bez konce řádku") }
        return parts.joined(separator: ", ")
    }
}
