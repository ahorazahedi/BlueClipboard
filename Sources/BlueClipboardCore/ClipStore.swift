import AppKit

/// Saves history and slots on disk. Slots are separate from history, so trimming never empties a slot.
@MainActor
public final class ClipStore: ObservableObject {
    public static let slotNumbers = 1...9

    @Published public private(set) var history: [Clip] = []
    @Published public private(set) var slots: [Int: Clip] = [:]
    @Published public private(set) var lastError: String?

    private let directory: URL
    private let limit: Int
    private var blobs: URL { directory.appendingPathComponent("clips") }
    private var historyFile: URL { directory.appendingPathComponent("history.json") }
    private var slotsFile: URL { directory.appendingPathComponent("slots.json") }

    public init(directory: URL, limit: Int = 500) throws {
        self.directory = directory
        self.limit = limit
        // Owner-only access: clipboard history is private.
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("clips"), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let loadedHistory: [Clip]? = load(historyFile)
        let loadedSlots: [Int: Clip]? = load(slotsFile)
        history = loadedHistory ?? []
        slots = loadedSlots ?? [:]
        // Clean up only when both indexes were readable, so damage to one never destroys clips.
        if loadedHistory != nil && loadedSlots != nil { removeOrphans() }
    }

    /// Pinned clips first, then newest first.
    public var ordered: [Clip] { history.filter(\.pinned) + history.filter { !$0.pinned } }

    // MARK: History

    @discardableResult
    public func add(_ payload: ClipPayload, sourceName: String?) -> Clip? {
        guard var clip = ClipClassifier.describe(payload, sourceName: sourceName) else { return nil }
        var updated = history
        if let index = updated.firstIndex(where: { $0.hash == clip.hash }) {
            let old = updated.remove(at: index)
            clip.id = old.id
            clip.pinned = old.pinned
        }
        guard perform({ try writeBlob(payload, id: clip.id) }) else { return nil }
        updated.insert(clip, at: 0)
        commitHistory(updated)
        return clip
    }

    public func togglePin(_ id: UUID) {
        var updated = history
        guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
        updated[index].pinned.toggle()
        commitHistory(updated)
    }

    public func delete(_ id: UUID) { commitHistory(history.filter { $0.id != id }) }

    /// Removes everything except pinned clips and slots.
    public func clearHistory() { commitHistory(history.filter(\.pinned)) }

    // MARK: Slots

    @discardableResult
    public func setSlot(_ number: Int, payload: ClipPayload, sourceName: String?) -> Clip? {
        guard Self.slotNumbers.contains(number),
              let clip = ClipClassifier.describe(payload, sourceName: sourceName) else { return nil }
        var updated = slots
        updated[number] = clip
        // The old slot is deleted only after the new one is safely on disk.
        guard perform({
            try writeBlob(payload, id: clip.id)
            try save(updated, to: slotsFile)
        }) else {
            try? FileManager.default.removeItem(at: blobURL(clip.id))
            return nil
        }
        let old = slots[number]
        slots = updated
        if let old { try? FileManager.default.removeItem(at: blobURL(old.id)) }
        return clip
    }

    public func clearSlot(_ number: Int) {
        guard let old = slots[number] else { return }
        var updated = slots
        updated[number] = nil
        guard perform({ try save(updated, to: slotsFile) }) else { return }
        slots = updated
        try? FileManager.default.removeItem(at: blobURL(old.id))
    }

    public func payload(for clip: Clip) -> ClipPayload? {
        guard let data = try? Data(contentsOf: blobURL(clip.id)) else { return nil }
        return try? PropertyListDecoder().decode(ClipPayload.self, from: data)
    }

    // MARK: Files

    private func commitHistory(_ clips: [Clip]) {
        var unpinned = 0
        let kept = clips.filter { clip in
            if clip.pinned { return true }
            unpinned += 1
            return unpinned <= limit
        }
        guard perform({ try save(kept, to: historyFile) }) else { return }
        let keptIDs = Set(kept.map(\.id))
        for clip in history + clips where !keptIDs.contains(clip.id) {
            try? FileManager.default.removeItem(at: blobURL(clip.id))
        }
        history = kept
    }

    private func blobURL(_ id: UUID) -> URL { blobs.appendingPathComponent(id.uuidString + ".plist") }

    private func writeBlob(_ payload: ClipPayload, id: UUID) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(payload).write(to: blobURL(id), options: .atomic)
    }

    private func save<T: Encodable>(_ value: T, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    /// A missing file loads as nil. A damaged file is set aside, not overwritten.
    private func load<T: Decodable>(_ url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            let backup = url.appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: url, to: backup)
            lastError = "\(url.lastPathComponent) was damaged. A copy was kept as \(backup.lastPathComponent)."
            return nil
        }
    }

    private func removeOrphans() {
        let known = Set((history + slots.values).map { $0.id.uuidString + ".plist" })
        for file in (try? FileManager.default.contentsOfDirectory(at: blobs, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "plist" && !known.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func perform(_ work: () throws -> Void) -> Bool {
        do { try work(); lastError = nil; return true } catch {
            lastError = "Could not save: \(error.localizedDescription)"
            return false
        }
    }
}
