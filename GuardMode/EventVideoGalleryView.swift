import AVFoundation
import AVKit
import SwiftUI
import UIKit

struct EventVideoClip: Identifiable {
    let url: URL
    let createdAt: Date
    let duration: TimeInterval
    let fileSize: Int64

    var id: String { url.path }
}

struct EventSnapshotItem: Identifiable {
    let url: URL
    let createdAt: Date
    let fileSize: Int64

    var id: String { url.path }
}

struct EventVideoGalleryView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var selectedTab: GalleryTab = .videos
    @State private var clips: [EventVideoClip] = []
    @State private var snapshots: [EventSnapshotItem] = []
    @State private var isSelecting = false
    @State private var selectedClipIDs = Set<String>()
    @State private var selectedSnapshotIDs = Set<String>()

    var body: some View {
        List {
            Picker("Gallery", selection: $selectedTab) {
                ForEach(GalleryTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))

            if selectedTab == .videos {
                videoRows
            } else {
                snapshotRows
            }
        }
        .navigationTitle("Gallery")
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                selectionBar
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("Done") {
                    presentationMode.wrappedValue.dismiss()
                }
            }

            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if activeItemsEmpty {
                    EmptyView()
                } else if isSelecting {
                    Button(allActiveItemsSelected ? "Clear" : "Select All") {
                        toggleSelectAll()
                    }

                    Button("Cancel") {
                        isSelecting = false
                        clearActiveSelection()
                    }
                } else {
                    Button("Select") {
                        isSelecting = true
                    }
                }
            }
        }
        .onAppear(perform: loadGalleryItems)
        .onChange(of: selectedTab) { _ in
            isSelecting = false
        }
    }

    private var videoRows: some View {
        Group {
            if clips.isEmpty {
                EmptyGalleryRow(
                    title: "No event videos yet",
                    message: "Motion clips will appear here after GuardMode records an alarm event.",
                    systemImage: "video.slash"
                )
            } else {
                ForEach(clips) { clip in
                    if isSelecting {
                        Button {
                            toggleSelection(for: clip)
                        } label: {
                            EventVideoRow(
                                clip: clip,
                                isSelecting: true,
                                isSelected: selectedClipIDs.contains(clip.id)
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            EventVideoPlayerView(clip: clip)
                        } label: {
                            EventVideoRow(
                                clip: clip,
                                isSelecting: false,
                                isSelected: false
                            )
                        }
                    }
                }
                .onDelete(perform: deleteClips)
            }
        }
    }

    private var snapshotRows: some View {
        Group {
            if snapshots.isEmpty {
                EmptyGalleryRow(
                    title: "No snapshots yet",
                    message: "Motion snapshots will appear here when snapshot saving is enabled.",
                    systemImage: "photo.on.rectangle.angled"
                )
            } else {
                ForEach(snapshots) { snapshot in
                    if isSelecting {
                        Button {
                            toggleSelection(for: snapshot)
                        } label: {
                            EventSnapshotRow(
                                snapshot: snapshot,
                                isSelecting: true,
                                isSelected: selectedSnapshotIDs.contains(snapshot.id)
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            EventSnapshotDetailView(snapshot: snapshot)
                        } label: {
                            EventSnapshotRow(
                                snapshot: snapshot,
                                isSelecting: false,
                                isSelected: false
                            )
                        }
                    }
                }
                .onDelete(perform: deleteSnapshots)
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(selectionSummaryText)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)

            Spacer()

            Button(role: .destructive) {
                deleteSelectedItems()
            } label: {
                Label("Delete", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .disabled(activeSelectionCount == 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var activeItemsEmpty: Bool {
        selectedTab == .videos ? clips.isEmpty : snapshots.isEmpty
    }

    private var activeSelectionCount: Int {
        selectedTab == .videos ? selectedClipIDs.count : selectedSnapshotIDs.count
    }

    private var allActiveItemsSelected: Bool {
        switch selectedTab {
        case .videos:
            return !clips.isEmpty && selectedClipIDs.count == clips.count
        case .snapshots:
            return !snapshots.isEmpty && selectedSnapshotIDs.count == snapshots.count
        }
    }

    private var selectionSummaryText: String {
        let count = activeSelectionCount
        let noun = selectedTab == .videos ? "video" : "snapshot"
        if count == 0 { return "No \(noun)s selected" }
        if count == 1 { return "1 \(noun) selected" }
        return "\(count) \(noun)s selected"
    }

    private func loadGalleryItems() {
        clips = Self.loadEventClips()
        snapshots = Self.loadEventSnapshots()
        selectedClipIDs = selectedClipIDs.filter { id in clips.contains { $0.id == id } }
        selectedSnapshotIDs = selectedSnapshotIDs.filter { id in snapshots.contains { $0.id == id } }
        if activeItemsEmpty {
            isSelecting = false
        }
    }

    private func toggleSelection(for clip: EventVideoClip) {
        if selectedClipIDs.contains(clip.id) {
            selectedClipIDs.remove(clip.id)
        } else {
            selectedClipIDs.insert(clip.id)
        }
    }

    private func toggleSelection(for snapshot: EventSnapshotItem) {
        if selectedSnapshotIDs.contains(snapshot.id) {
            selectedSnapshotIDs.remove(snapshot.id)
        } else {
            selectedSnapshotIDs.insert(snapshot.id)
        }
    }

    private func toggleSelectAll() {
        switch selectedTab {
        case .videos:
            selectedClipIDs = selectedClipIDs.count == clips.count ? [] : Set(clips.map(\.id))
        case .snapshots:
            selectedSnapshotIDs = selectedSnapshotIDs.count == snapshots.count ? [] : Set(snapshots.map(\.id))
        }
    }

    private func clearActiveSelection() {
        if selectedTab == .videos {
            selectedClipIDs.removeAll()
        } else {
            selectedSnapshotIDs.removeAll()
        }
    }

    private func deleteClips(at offsets: IndexSet) {
        for clip in offsets.map({ clips[$0] }) {
            try? FileManager.default.removeItem(at: clip.url)
        }
        loadGalleryItems()
    }

    private func deleteSnapshots(at offsets: IndexSet) {
        for snapshot in offsets.map({ snapshots[$0] }) {
            try? FileManager.default.removeItem(at: snapshot.url)
        }
        loadGalleryItems()
    }

    private func deleteSelectedItems() {
        switch selectedTab {
        case .videos:
            for clip in clips where selectedClipIDs.contains(clip.id) {
                try? FileManager.default.removeItem(at: clip.url)
            }
            selectedClipIDs.removeAll()
        case .snapshots:
            for snapshot in snapshots where selectedSnapshotIDs.contains(snapshot.id) {
                try? FileManager.default.removeItem(at: snapshot.url)
            }
            selectedSnapshotIDs.removeAll()
        }
        isSelecting = false
        loadGalleryItems()
    }

    private static func loadEventClips() -> [EventVideoClip] {
        let directory = EventVideoRecorder.eventDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return urls
            .filter { $0.pathExtension.lowercased() == "mov" }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                let asset = AVURLAsset(url: url)
                return EventVideoClip(
                    url: url,
                    createdAt: values?.creationDate ?? Date.distantPast,
                    duration: max(0, CMTimeGetSeconds(asset.duration)),
                    fileSize: Int64(values?.fileSize ?? 0)
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private static func loadEventSnapshots() -> [EventSnapshotItem] {
        let directory = EventSnapshotStore.snapshotDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return urls
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                return EventSnapshotItem(
                    url: url,
                    createdAt: values?.creationDate ?? Date.distantPast,
                    fileSize: Int64(values?.fileSize ?? 0)
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }
}

private enum GalleryTab: String, CaseIterable, Identifiable {
    case videos = "Videos"
    case snapshots = "Snapshots"

    var id: String { rawValue }
}

struct EmptyGalleryRow: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
        .padding(.vertical, 12)
    }
}

struct EventVideoRow: View {
    let clip: EventVideoClip
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            SelectionIndicator(isSelecting: isSelecting, isSelected: isSelected)
            EventVideoThumbnail(clip: clip)

            VStack(alignment: .leading, spacing: 3) {
                Text(clip.shortDateText)
                    .font(.subheadline.weight(.semibold))
                Text("\(clip.durationText) • \(clip.fileSizeText)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct EventSnapshotRow: View {
    let snapshot: EventSnapshotItem
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            SelectionIndicator(isSelecting: isSelecting, isSelected: isSelected)
            EventSnapshotThumbnail(snapshot: snapshot)

            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.shortDateText)
                    .font(.subheadline.weight(.semibold))
                Text(snapshot.fileSizeText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

struct SelectionIndicator: View {
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        if isSelecting {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundColor(isSelected ? .red : .secondary)
                .frame(width: 26)
        }
    }
}

struct EventVideoThumbnail: View {
    let clip: EventVideoClip
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ThumbnailImage(image: image, systemImage: "video.fill")

            Text(clip.durationText)
                .font(.caption2.weight(.bold))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.72))
                .clipShape(Capsule())
                .padding(5)
        }
        .task(id: clip.id) {
            image = await Self.makeThumbnail(for: clip.url)
        }
    }

    private static func makeThumbnail(for url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 240, height: 160)

            do {
                let cgImage = try generator.copyCGImage(
                    at: CMTime(seconds: 0.25, preferredTimescale: 600),
                    actualTime: nil
                )
                return UIImage(cgImage: cgImage)
            } catch {
                return nil
            }
        }.value
    }
}

struct EventSnapshotThumbnail: View {
    let snapshot: EventSnapshotItem
    @State private var image: UIImage?

    var body: some View {
        ThumbnailImage(image: image, systemImage: "photo.fill")
            .task(id: snapshot.id) {
                image = await Self.loadImage(from: snapshot.url)
            }
    }

    static func loadImage(from url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) {
            UIImage(contentsOfFile: url.path)
        }.value
    }
}

struct ThumbnailImage: View {
    let image: UIImage?
    let systemImage: String

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.red.opacity(0.12))
            }
        }
        .frame(width: 82, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct EventVideoPlayerView: View {
    let clip: EventVideoClip

    var body: some View {
        VStack(spacing: 16) {
            VideoPlayer(player: AVPlayer(url: clip.url))
                .frame(minHeight: 280)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)

            VStack(spacing: 4) {
                Text(clip.detailDateText)
                    .font(.headline)
                Text(clip.url.lastPathComponent)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.top)
        .navigationTitle("Event Video")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct EventSnapshotDetailView: View {
    let snapshot: EventSnapshotItem
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 16) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, minHeight: 280)
            .background(Color.black.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal)

            VStack(spacing: 4) {
                Text(snapshot.detailDateText)
                    .font(.headline)
                Text(snapshot.url.lastPathComponent)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.top)
        .navigationTitle("Snapshot")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: snapshot.id) {
            image = await EventSnapshotThumbnail.loadImage(from: snapshot.url)
        }
    }
}

private extension EventVideoClip {
    var shortDateText: String { EventFormatters.shortDate.string(from: createdAt) }
    var detailDateText: String { EventFormatters.detailDate.string(from: createdAt) }

    var durationText: String {
        guard duration.isFinite else { return "0s" }
        let seconds = max(0, Int(duration.rounded()))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

private extension EventSnapshotItem {
    var shortDateText: String { EventFormatters.shortDate.string(from: createdAt) }
    var detailDateText: String { EventFormatters.detailDate.string(from: createdAt) }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}

private enum EventFormatters {
    static let shortDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    static let detailDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .medium
        return formatter
    }()
}
