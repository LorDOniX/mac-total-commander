import CommanderCore
import SwiftUI

enum BonjourServiceKind: String, CaseIterable {
    case smb = "_smb._tcp."
    case dav = "_webdav._tcp."
    case davs = "_webdavs._tcp."
    case sftp = "_sftp-ssh._tcp."
    case ftp = "_ftp._tcp."

    var title: String { remoteProtocol?.rawValue ?? "SMB" }

    var remoteProtocol: RemoteProtocol? {
        switch self {
        case .smb: nil
        case .dav: .webDAVHTTP
        case .davs: .webDAV
        case .sftp: .sftp
        case .ftp: .ftp
        }
    }
}

@MainActor @Observable
final class BonjourDiscovery: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    struct Service: Identifiable {
        let id: String
        let name: String
        let kind: BonjourServiceKind
    }

    struct Destination: Identifiable {
        let id = UUID()
        let smb: String?
        let profile: ServerProfile?
    }

    var services: [Service] = []
    var destination: Destination?
    var error: String?
    var resolving = false
    @ObservationIgnored private var browsers: [NetServiceBrowser] = []
    @ObservationIgnored private var servicesByID: [String: NetService] = [:]
    @ObservationIgnored private var pending: NetService?

    func start() {
        stop()
        services = []
        error = nil
        for kind in BonjourServiceKind.allCases {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browsers.append(browser)
            browser.searchForServices(ofType: kind.rawValue, inDomain: "local.")
        }
    }

    func stop() {
        pending?.stop()
        pending = nil
        resolving = false
        for browser in browsers { browser.stop(); browser.delegate = nil }
        browsers.removeAll()
        servicesByID.removeAll()
    }

    func open(_ item: Service) {
        guard let service = servicesByID[item.id], !resolving else { return }
        error = nil
        pending = service
        resolving = true
        service.delegate = self
        service.resolve(withTimeout: 6)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard let kind = BonjourServiceKind(rawValue: service.type) else { return }
        let id = identity(service)
        if servicesByID[id] == nil {
            services.append(Service(id: id, name: service.name, kind: kind))
            services.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        servicesByID[id] = service
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        let id = identity(service)
        servicesByID.removeValue(forKey: id)
        services.removeAll { $0.id == id }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        error = "Vyhledávání Bonjour se nepodařilo spustit (\(errorDict[NetService.errorCode]?.intValue ?? 0))."
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard pending === sender else { return }
        defer { sender.delegate = nil; pending = nil; resolving = false }
        guard let hostname = sender.hostName, let kind = BonjourServiceKind(rawValue: sender.type),
              (1...65535).contains(sender.port) else {
            error = "Služba neposkytla dostupnou adresu."
            return
        }
        let host = hostname.hasSuffix(".") ? String(hostname.dropLast()) : hostname
        if let transport = kind.remoteProtocol {
            var profile = ServerProfile()
            profile.transport = transport
            profile.host = host
            profile.port = sender.port
            profile.name = sender.name
            if transport.isWebDAV, let data = sender.txtRecordData(),
               let value = NetService.dictionary(fromTXTRecord: data)["path"], value.count <= 4096,
               let path = String(data: value, encoding: .utf8), path.hasPrefix("/") {
                profile.webDAVBasePath = try? RemotePath.resolve(path)
            }
            destination = Destination(smb: nil, profile: profile)
        } else {
            var components = URLComponents()
            components.scheme = "smb"
            components.host = host
            components.port = sender.port == 445 ? nil : sender.port
            components.path = "/"
            if let url = components.url { destination = Destination(smb: url.absoluteString, profile: nil) }
        }
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard pending === sender else { return }
        pending = nil
        resolving = false
        error = "Službu Bonjour se nepodařilo najít na síti (\(errorDict[NetService.errorCode]?.intValue ?? 0))."
    }

    private func identity(_ service: NetService) -> String { service.name + "|" + service.type + "|" + service.domain }
}

struct BonjourSourcesView: View {
    let model: CommanderModel
    let target: FolderTab
    @Environment(\.dismiss) private var dismiss
    @State private var discovery = BonjourDiscovery()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Služby Bonjour").font(.title2.bold())
            List(discovery.services) { item in
                HStack {
                    VStack(alignment: .leading) {
                        Text(item.name)
                        Text(item.kind.title).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Otevřít připojení…") { discovery.open(item) }
                        .disabled(discovery.resolving || model.busy)
                }.buttonStyle(.borderless)
            }.overlay {
                if discovery.services.isEmpty { Text("Na místní síti zatím nejsou vidět podporované služby.").foregroundStyle(.secondary) }
            }
            if let error = discovery.error { Text(error).font(.caption).textSelection(.enabled) }
            HStack {
                Button("Obnovit", action: discovery.start).disabled(discovery.resolving)
                if discovery.resolving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Zavřít") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 615, height: 395)
            .onAppear(perform: discovery.start)
            .onDisappear(perform: discovery.stop)
            .sheet(item: Bindable(discovery).destination) { location in
                if let profile = location.profile { ServerConnectionsView(model: model, target: target, suggestedProfile: profile) }
                else if let smb = location.smb { SMBConnectionsView(model: model, target: target, initialAddress: smb) }
            }
    }
}
