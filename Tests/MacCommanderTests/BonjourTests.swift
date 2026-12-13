import dnssd
import Foundation
import Testing
@testable import MacCommander

@MainActor struct BonjourTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["COMMANDER_TEST_BONJOUR"] == "1"))
    func discoversAndResolvesLocalWebDAVService() async throws {
        let name = "MacCommander-Test-" + UUID().uuidString
        let txt = NetService.data(fromTXTRecord: ["path": Data("/test".utf8)])
        var registration: DNSServiceRef?
        let result = txt.withUnsafeBytes { bytes in
            DNSServiceRegister(&registration, 0, UInt32.max, name, "_webdav._tcp", "local.",
                               nil, UInt16(28087).bigEndian, UInt16(bytes.count), bytes.baseAddress, nil, nil)
        }
        try #require(result == kDNSServiceErr_NoError)
        let service = try #require(registration)
        defer { DNSServiceRefDeallocate(service) }
        let discovery = BonjourDiscovery()
        discovery.start()
        defer { discovery.stop() }
        let deadline = ContinuousClock.now.advanced(by: .seconds(12))
        while !discovery.services.contains(where: { $0.name == name }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        let item = try #require(discovery.services.first { $0.name == name }, "\(discovery.error ?? "Služba chybí")")
        discovery.open(item)
        while discovery.resolving { try await Task.sleep(for: .milliseconds(100)) }
        let profile = try #require(discovery.destination?.profile)
        #expect(profile.transport == .webDAVHTTP)
        #expect(profile.port == 28087)
        #expect(profile.webDAVBasePath == "/test")
    }
}
