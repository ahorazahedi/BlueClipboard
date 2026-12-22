import BlueClipboardCore
import SwiftUI

struct PanelRow: Identifiable {
    let clip: Clip?
    let slot: Int?
    var id: String { slot.map { "slot\($0)" } ?? clip!.id.uuidString }

    @MainActor static func rows(state: PanelState, store: ClipStore) -> [PanelRow] {
        switch state.tab {
        case .history:
            return store.ordered.filter { SearchText.matches($0, query: state.query) }.map { PanelRow(clip: $0, slot: nil) }
        case .slots:
            return ClipStore.slotNumbers.map { PanelRow(clip: store.slots[$0], slot: $0) }
                .filter { row in state.query.isEmpty || row.clip.map { SearchText.matches($0, query: state.query) } == true }
        }
    }
}

struct PanelView: View {
    @ObservedObject var state: PanelState
    @ObservedObject var store: ClipStore
    @ObservedObject var monitor: ClipboardMonitor
    @ObservedObject var settings: AppSettings
    let choose: (PanelRow) -> Void
    let openSettings: () -> Void
    @FocusState private var searching: Bool

    var body: some View {
        let rows = PanelRow.rows(state: state, store: store)
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Group {
            if rows.isEmpty { empty } else { list(rows) }
        }
        .floatingBar(.top) {
            VStack(spacing: 8) {
                searchBar
                if let notice { NoticeBar(text: notice, action: openSettings) }
            }
            .padding([.horizontal, .top], 12).padding(.bottom, 6)
        }
        .floatingBar(.bottom) {
            footer(rows.indices.contains(state.selection) ? rows[state.selection] : nil)
                .padding([.horizontal, .bottom], 12).padding(.top, 6)
        }
        .frame(width: 560, height: 480)
        .background(.regularMaterial)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .onAppear { searching = true }
        .onChange(of: state.session) { searching = true }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $state.query,
                          prompt: Text(state.tab == .history ? "Search history" : "Search slots").foregroundStyle(.secondary))
                    .textFieldStyle(.plain).font(.system(size: 17)).focused($searching)
            }
            .padding(.horizontal, 16).frame(height: 44)
            .glassSurface(Capsule())
            Picker("Show", selection: $state.tab) {
                ForEach(PanelState.Tab.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented).controlSize(.large).labelsHidden().fixedSize()
        }
    }

    private var notice: String? {
        if let error = store.lastError { return error }
        if ClipboardAccess.isBlocked { return "macOS is blocking clipboard access, so new copies are not saved." }
        if monitor.isPaused { return "Saving is paused. New copies are not kept." }
        return nil
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Text(state.query.isEmpty ? "Nothing copied yet" : "No matches").font(.headline)
            Text(state.query.isEmpty ? "Text, images and files you copy will appear here." : "Try a different word.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ rows: [PanelRow]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        RowView(row: row, selected: index == state.selection, store: store, shortcut: shortcut(row))
                            .contentShape(Rectangle())
                            .onTapGesture { state.selection = index; choose(row) }
                            .contextMenu { menu(row) }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(index == state.selection ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { choose(row) }
                    }
                }
                .padding(.horizontal, 12)
            }
            .onChange(of: state.selection) { _, index in
                if rows.indices.contains(index) { proxy.scrollTo(rows[index].id) }
            }
            .onChange(of: state.session) { if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) } }
        }
    }

    private func shortcut(_ row: PanelRow) -> String? { row.slot.flatMap { settings.hotkeys[.pasteSlot($0)]?.label } }

    @ViewBuilder private func menu(_ row: PanelRow) -> some View {
        if let clip = row.clip {
            Button("Paste") { choose(row) }
            if let slot = row.slot {
                Button("Clear Slot \(slot)", role: .destructive) { store.clearSlot(slot) }
            } else {
                Button(clip.pinned ? "Unpin" : "Pin") { store.togglePin(clip.id) }
                Menu("Save to Slot") {
                    ForEach(ClipStore.slotNumbers, id: \.self) { n in
                        Button(store.slots[n].map { "\(n): replaces “\($0.preview.prefix(24))”" } ?? "\(n)") {
                            if let payload = store.payload(for: clip) { store.setSlot(n, payload: payload, sourceName: clip.sourceName) }
                        }
                    }
                }
                Divider()
                Button("Delete", role: .destructive) { store.delete(clip.id) }
            }
        }
    }

    private func footer(_ row: PanelRow?) -> some View {
        HStack(spacing: 14) {
            Text(details(row)).lineLimit(1)
            Spacer()
            if row?.clip != nil {
                Text("↩ Paste")
                if row?.slot == nil { Text("⌘P \(row?.clip?.pinned == true ? "Unpin" : "Pin")") }
                Text("⌘⌫ \(row?.slot == nil ? "Delete" : "Clear")")
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .padding(.horizontal, 16).frame(height: 34)
        .glassSurface(Capsule())
    }

    private func details(_ row: PanelRow?) -> String {
        if let slot = row?.slot, row?.clip == nil {
            return settings.hotkeys[.copySlot(slot)].map { "Select something, then press \($0.label) to fill this slot" } ?? "Empty slot"
        }
        guard let clip = row?.clip else { return "" }
        return [clip.sourceName, clip.createdAt.formatted(date: .abbreviated, time: .shortened),
                ByteCountFormatter.string(fromByteCount: Int64(clip.byteCount), countStyle: .file)]
            .compactMap { $0 }.joined(separator: "  ·  ")
    }
}

private struct NoticeBar: View {
    let text: String
    let action: () -> Void
    var body: some View {
        HStack {
            Label(text, systemImage: "exclamationmark.triangle.fill").lineLimit(2)
            Spacer()
            Button("Settings", action: action)
        }
        .font(.system(size: 12)).padding(.horizontal, 16).padding(.vertical, 8)
        .background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct RowView: View {
    let row: PanelRow
    let selected: Bool
    let store: ClipStore
    let shortcut: String?

    var body: some View {
        HStack(spacing: 12) {
            if let slot = row.slot {
                Text("\(slot)").font(.system(size: 15, weight: .semibold).monospacedDigit()).frame(width: 18)
            }
            if let clip = row.clip {
                if clip.kind == .image {
                    Thumbnail(clip: clip, store: store)
                } else if row.slot == nil {
                    Image(systemName: symbol(clip.kind)).frame(width: 18).opacity(0.65)
                        .accessibilityLabel(clip.kind.rawValue)
                }
                let rtl = SearchText.isRightToLeft(clip.preview)
                Text(clip.preview).lineLimit(2).font(.system(size: 13))
                    .multilineTextAlignment(rtl ? .trailing : .leading)
                    .frame(maxWidth: .infinity, alignment: rtl ? .trailing : .leading)
                if clip.pinned { Image(systemName: "pin.fill").font(.system(size: 11)).opacity(0.7).accessibilityLabel("Pinned") }
            } else {
                Text("Empty").font(.system(size: 13)).opacity(0.65).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let shortcut { Text(shortcut).font(.system(size: 12)).opacity(0.65) }
        }
        .foregroundStyle(selected ? Color.white : .primary)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(minHeight: 36)
        .background(selected ? Color(nsColor: .selectedContentBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func symbol(_ kind: ClipKind) -> String {
        switch kind {
        case .text: "text.alignleft"
        case .richText: "textformat"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .other: "questionmark.square.dashed"
        }
    }
}

private struct Thumbnail: View {
    let clip: Clip
    let store: ClipStore
    @State private var image: NSImage?
    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.08))
            if let image { Image(nsImage: image).resizable().scaledToFit() }
        }
        .frame(width: 64, height: 44).clipShape(RoundedRectangle(cornerRadius: 5))
        .task(id: clip.id) { image = load() }
    }

    private func load() -> NSImage? {
        let key = clip.id.uuidString as NSString
        if let hit = Self.cache.object(forKey: key) { return hit }
        guard let data = store.payload(for: clip)?.imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 160,
                kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        Self.cache.setObject(image, forKey: key)
        return image
    }
}
