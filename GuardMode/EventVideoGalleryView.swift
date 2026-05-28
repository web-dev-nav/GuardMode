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

struct EventVideoGalleryView: View {
    @Environment(\.presentationMode) private var presentationMode
    @State private var clips: [EventVideoClip] = []
    @State private var isSelecting = false
    @State private var selectedClipIDs = Set<String>()

    var body: some View {
        List {
            if clips.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("No event videos yet", systemImage: "video.slash")
                        .font(.headline)
                    Text("Motion clips will appear here after GuardMode records an alarm event.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 12)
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
        .navigationTitle("Event Gallery")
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
                if clips.isEmpty {
                    EmptyView()
                } else if isSelecting {
                    Button(selectedClipIDs.count == clips.count ? "Clear" : "Select All") {
                        toggleSelectAll()
                    }

                    Button("Cancel") {
                        isSelecting = false
                        selectedClipIDs.removeAll()
                    }
                } else {
                    Button("Select") {
                        isSelecting = true
                    }
                }
            }
        }
        .onAppear(perform: loadClips)
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text(selectionSummaryText)
                .font(.footnote.weight(.semibold))
                .foregroundColor(.secondary)

            Spacer()

            Button(role: .destructive) {
                deleteSelectedClips()
            } label: {
                Label("Delete", systemImage: "trash")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedClipIDs.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var selectionSummaryText: String {
        let count = selectedClipIDs.count
        if count == 0 { return "No videos selected" }
        if count == 1 { return "1 video selected" }
        return "\(count) videos selected"
    }

    private func loadClips() {
        clips = Self.loadEventClips()
        selectedClipIDs = selectedClipIDs.filter { id in
            clips.contains { $0.id == id }
        }
        if clips.isEmpty {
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

    private func toggleSelectAll() {
        if selectedClipIDs.count == clips.count {
            selectedClipIDs.removeAll()
        } else {
            selectedClipIDs = Set(clips.map(\.id))
        }
    }

    private func deleteClips(at offsets: IndexSet) {
        let selected = offsets.map { clips[$0] }
        for clip in selected {
            try? FileManager.default.removeItem(at: clip.url)
        }
        loadClips()
    }

    private func deleteSelectedClips() {
        let selected = clips.filter { selectedClipIDs.contains($0.id) }
        for clip in selected {
            try? FileManager.default.removeItem(at: clip.url)
        }
        selectedClipIDs.removeAll()
        isSelecting = false
        loadClips()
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
}

struct EventVideoRow: View {
    let clip: EventVideoClip
    let isSelecting: Bool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? .red : .secondary)
                    .frame(width: 26)
            }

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

struct EventVideoThumbnail: View {
    let clip: EventVideoClip
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "video.fill")
                        .font(.title3)
                        .foregroundColor(.red)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.red.opacity(0.12))
                }
            }
            .frame(width: 82, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 10))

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

private extension EventVideoClip {
    var shortDateText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: createdAt)
    }

    var detailDateText: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .medium
        return formatter.string(from: createdAt)
    }

    var durationText: String {
        guard duration.isFinite else { return "0s" }
        let seconds = max(0, Int(duration.rounded()))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    var fileSizeText: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }
}
