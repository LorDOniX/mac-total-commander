import AppKit
import CommanderCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct FileThumbnail: View {
    let item: FileEntry
    @Environment(\.displayScale) private var scale
    @State private var rendered: (key: String, image: NSImage)?
    @State private var pendingRequest: QLThumbnailGenerator.Request?

    private static let thumbnailSize = CGSize(width: 76, height: 56)
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 12 * 1_024 * 1_024
        return cache
    }()

    private var key: String? {
        guard item.url.isFileURL, item.availability == .local, !item.isDirectory, let type = UTType(filenameExtension: item.fileExtension),
              type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video) else { return nil }
        return "\(item.url.absoluteString)|\(item.modified.timeIntervalSinceReferenceDate)|\(item.size)|\(scale)"
    }

    var body: some View {
        let key = key
        Group {
            if let rendered, rendered.key == key {
                Image(nsImage: rendered.image).resizable().interpolation(.high).scaledToFit()
            } else {
                FileIcon(item: item, size: 44)
            }
        }
        .task(id: key) { await load(key) }
        .onDisappear { cancelPendingRequest() }
    }

    private func load(_ key: String?) async {
        guard !Task.isCancelled else { return }
        cancelPendingRequest()
        guard let key else { rendered = nil; return }
        if let image = Self.cache.object(forKey: key as NSString) {
            rendered = (key, image)
            return
        }

        let generator = QLThumbnailGenerator.shared
        let request = QLThumbnailGenerator.Request(fileAt: item.url, size: Self.thumbnailSize,
                                                   scale: scale, representationTypes: [.thumbnail, .lowQualityThumbnail])
        pendingRequest = request
        defer { if pendingRequest === request { pendingRequest = nil } }
        guard let result = try? await generator.generateBestRepresentation(for: request),
              !Task.isCancelled, pendingRequest === request else { return }
        let image = result.nsImage
        let pixels = result.cgImage.width * result.cgImage.height
        Self.cache.setObject(image, forKey: key as NSString, cost: pixels * 4)
        rendered = (key, image)
    }

    private func cancelPendingRequest() {
        guard let pendingRequest else { return }
        self.pendingRequest = nil
        QLThumbnailGenerator.shared.cancel(pendingRequest)
    }
}
