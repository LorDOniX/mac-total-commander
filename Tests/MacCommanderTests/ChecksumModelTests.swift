import Foundation
import Testing
import CommanderCore
@testable import MacCommander

@MainActor struct ChecksumModelTests {
    @Test func verificationDistinguishesMatchMismatchMalformedAndStaleResults() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("commander-hash-model-\(UUID().uuidString)")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = ChecksumModel(urls: [file])
        model.report = ChecksumService.calculate([file], algorithm: .sha256)
        #expect(model.verification == nil)
        model.expected = model.report.results[0].digest!.uppercased()
        #expect(model.verification?.text == "Kontrolní součet souhlasí.")
        model.expected = String(repeating: "0", count: 64)
        #expect(model.verification?.text == "Kontrolní součet NESOUHLASÍ.")
        model.running = true
        #expect(model.verification?.text.contains("dokončený") == true)
        model.running = false
        model.expected = "invalid"
        #expect(model.verification?.text.contains("64") == true)
        model.algorithm = .sha512
        model.expected = String(repeating: "0", count: 128)
        #expect(model.verification?.text.contains("dokončený") == true)
        model.report = ChecksumService.calculate([file], algorithm: .sha512)
        model.expected = model.report.results[0].digest!
        #expect(model.verification?.text == "Kontrolní součet souhlasí.")
    }
}
