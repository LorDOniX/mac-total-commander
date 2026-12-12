import AppKit
import CommanderCore
import Testing
@testable import MacCommander

@MainActor
struct FileDropReceiverTests {
    private func fixture() throws -> (URL, URL, URL, CommanderModel) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("commander-provider-test-\(UUID().uuidString)")
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let model = CommanderModel()
        model.left = PaneState(paths: [source.path])
        model.right = PaneState(paths: [target.path])
        return (root, source, target, model)
    }
    private func waitFor(_ predicate: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return predicate()
    }

    @Test func nativeProvidersCopyWholeBatchToCapturedDestination() async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let first = source.appendingPathComponent("čeština a mezery.txt")
        let second = source.appendingPathComponent("second.txt")
        try Data("první".utf8).write(to: first)
        try Data("second".utf8).write(to: second)
        let providers = [NSItemProvider(object: first as NSURL), NSItemProvider(object: second as NSURL)]
        #expect(model.loadFileDrop(providers, to: target))
        // Loading providers is asynchronous. A later tab change must not change the drop destination.
        model.right.current.navigate(source, showHidden: false)
        #expect(await waitFor { !model.busy && FileOperations.exists(target.appendingPathComponent("second.txt")) })
        #expect(model.alertMessage == nil)
        #expect(try Data(contentsOf: first) == Data(contentsOf: target.appendingPathComponent(first.lastPathComponent)))
        #expect(try Data(contentsOf: second) == Data(contentsOf: target.appendingPathComponent(second.lastPathComponent)))
        #expect(model.message.contains("dokončeno 2"))
    }

    @Test func unsupportedProviderRejectsWholeBatchWithoutCopyingValidFile() async throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = source.appendingPathComponent("file.txt")
        try Data("keep".utf8).write(to: file)
        let providers = [NSItemProvider(object: file as NSURL), NSItemProvider(object: "ordinary text" as NSString)]
        #expect(model.loadFileDrop(providers, to: target))
        #expect(await waitFor { model.alertMessage != nil })
        #expect(!model.busy)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
        #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
    }

    @Test func busyApplicationRejectsDropBeforeLoadingProviders() throws {
        let (root, source, target, model) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = source.appendingPathComponent("file")
        try Data("source".utf8).write(to: file)
        model.busy = true
        #expect(!model.loadFileDrop([NSItemProvider(object: file as NSURL)], to: target))
        #expect(!model.loadFileDrop([], to: target))
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).isEmpty)
    }
}

@MainActor
private final class FileDragInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingSourceOperationMask: NSDragOperation = .copy
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func resetSpringLoading() {}
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?, classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor
struct NativeDropDestinationTests {
    @Test func nativePasteboardAndDestinationCopyWithoutRemovingSource() async throws {
        let fm = FileManager()
        let root = fm.temporaryDirectory.appendingPathComponent("commander-native-drop-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        let target = root.appendingPathComponent("target")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let file = source.appendingPathComponent("file.txt")
        let otherFile = source.appendingPathComponent("druhý soubor.txt")
        try Data("native drag".utf8).write(to: file)
        try Data("výběr s mezerami".utf8).write(to: otherFile)
        let model = CommanderModel()
        model.left = PaneState(paths: [source.path])
        model.right = PaneState(paths: [target.path])
        let drag = FileDragInfo()
        defer { drag.draggingPasteboard.releaseGlobally() }
        let tab = model.left.current
        let table = CommanderFileTable(model: model, tab: tab, isLeft: true, snapshot: .init(model: model, tab: tab, isLeft: true))
        let sender = table.makeCoordinator()
        sender.entries = try [FileEntry(url: file), FileEntry(url: otherFile)]
        sender.hasParent = true
        let nativeTable = NSTableView()
        #expect(sender.tableView(nativeTable, pasteboardWriterForRow: 0) == nil)
        let writers = [1, 2].compactMap { sender.tableView(nativeTable, pasteboardWriterForRow: $0) }
        #expect(writers.count == 2)
        #expect(drag.draggingPasteboard.writeObjects(writers))
        let finderCompatible = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(finderCompatible?.map(\.path) == [file.path, otherFile.path])
        let receiver = FileDropScrollView()
        let nested = target.appendingPathComponent("podsložka", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: false)
        receiver.location = { _ in (nested, 1) }
        receiver.validateFiles = { urls, destination in
            model.canReceiveFileDrop && (try? FileDropPlan(sources: urls, destination: destination)) != nil
        }
        receiver.receiveFiles = { urls, destination in model.receiveFileDrop(urls, to: destination) }
        #expect(receiver.draggingEntered(drag) == .copy)
        #expect(receiver.prepareForDragOperation(drag))
        #expect(receiver.performDragOperation(drag))
        receiver.concludeDragOperation(drag)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while model.busy && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!model.busy)
        #expect(model.alertMessage == nil)
        #expect(try Data(contentsOf: file) == Data(contentsOf: nested.appendingPathComponent("file.txt")))
        #expect(try Data(contentsOf: otherFile) == Data(contentsOf: nested.appendingPathComponent(otherFile.lastPathComponent)))
        #expect(!FileOperations.exists(target.appendingPathComponent(file.lastPathComponent)))
        drag.draggingSourceOperationMask = .move
        #expect(receiver.draggingEntered(drag).isEmpty)
        #expect(!receiver.prepareForDragOperation(drag))
    }
}
