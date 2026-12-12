import Foundation
import AppKit
import AVFoundation
import FlowZeroCore

enum QueueItemStatus: Equatable {
    case pending
    case processing(progress: Double)
    case cleaned(outputURL: URL, ncc: Float?)
    case skippedNoWatermark
    case failed(message: String)

    var isDone: Bool {
        switch self {
        case .cleaned, .skippedNoWatermark, .failed: return true
        default: return false
        }
    }
}

struct MediaQueueItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var metadata: MediaMetadata?
    var thumbnail: NSImage?
    var status: QueueItemStatus
    var watermarkBox: WatermarkBox?

    init(url: URL) {
        self.id = UUID()
        self.url = url
        self.status = .pending
    }
}

@MainActor
final class MediaQueueViewModel: ObservableObject {
    @Published var items: [MediaQueueItem] = []
    @Published var selectedItemID: UUID?
    @Published var isProcessing = false
    @Published var isScanning = false
    @Published var overallProgress: Double = 0
    @Published var statusMessage: String = "Kéo thả thư mục hoặc file ảnh/video vào đây"

    private var processingTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?

    var selectedItem: MediaQueueItem? {
        items.first { $0.id == selectedItemID }
    }

    var pendingCount: Int {
        items.filter {
            if case .pending = $0.status { return true }
            return false
        }.count
    }

    var cleanedCount: Int {
        items.filter {
            if case .cleaned = $0.status { return true }
            return false
        }.count
    }

    func openFolderPicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Chọn thư mục chứa ảnh hoặc video cần xoá watermark (bỏ qua thư mục con)"
        panel.prompt = "Chọn thư mục"

        if panel.runModal() == .OK {
            addDroppedURLs(panel.urls)
        }
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.png, .jpeg, .webP, .heic, .mpeg4Movie, .quickTimeMovie]
        panel.message = "Chọn các file ảnh hoặc video cần xoá watermark"
        panel.prompt = "Thêm file"

        if panel.runModal() == .OK {
            addDroppedURLs(panel.urls)
        }
    }

    func addDroppedURLs(_ urls: [URL]) {
        let collected = MediaInspector.collectMediaURLs(from: urls)
        guard !collected.isEmpty else {
            statusMessage = "Không tìm thấy file media hợp lệ chưa xử lý"
            return
        }

        let existingPaths = Set(items.map { $0.url.standardizedFileURL })
        let newCandidates = collected.filter { !existingPaths.contains($0.standardizedFileURL) }
        guard !newCandidates.isEmpty else {
            statusMessage = "Tất cả file đã có trong danh sách"
            return
        }

        scanTask?.cancel()
        isScanning = true
        let total = newCandidates.count
        statusMessage = "Đang kiểm tra watermark (0/\(total))..."

        scanTask = Task {
            var addedCount = 0
            var filteredOutCount = 0

            for (index, fileURL) in newCandidates.enumerated() {
                if Task.isCancelled { break }
                statusMessage = "Đang kiểm tra watermark (\(index + 1)/\(total)): \(fileURL.lastPathComponent)"

                let meta = await MediaInspector.inspect(fileURL)
                let kind = meta?.kind ?? (MediaInspector.videoExtensions.contains(fileURL.pathExtension.lowercased()) ? .video : .image)

                let hasWatermark: Bool
                if kind == .image {
                    hasWatermark = await Task.detached(priority: .userInitiated) {
                        ImageWatermarkRemover.hasWatermark(at: fileURL)
                    }.value
                } else {
                    hasWatermark = await VideoWatermarkRemover.hasWatermark(at: fileURL)
                }

                if Task.isCancelled { break }

                if hasWatermark {
                    var item = MediaQueueItem(url: fileURL)
                    item.metadata = meta
                    items.append(item)
                    if selectedItemID == nil {
                        selectedItemID = item.id
                    }
                    addedCount += 1
                    loadThumbnailOnly(for: item.id, url: fileURL, kind: kind)
                } else {
                    filteredOutCount += 1
                }
            }

            isScanning = false
            if Task.isCancelled {
                statusMessage = "Đã huỷ kiểm tra"
            } else if addedCount == 0 {
                statusMessage = "Không tìm thấy file nào có watermark (đã loại \(filteredOutCount) file)"
            } else if filteredOutCount > 0 {
                statusMessage = "Đã thêm \(addedCount) file có watermark (đã loại \(filteredOutCount) file không có watermark)"
            } else {
                statusMessage = "Đã thêm \(addedCount) file có watermark"
            }
        }
    }

    func removeItem(_ id: UUID) {
        items.removeAll { $0.id == id }
        if selectedItemID == id {
            selectedItemID = items.first?.id
        }
    }

    func clearAll() {
        guard !isProcessing else { return }
        scanTask?.cancel()
        isScanning = false
        items.removeAll()
        selectedItemID = nil
        overallProgress = 0
        statusMessage = "Đã xoá danh sách"
    }

    func startProcessing() {
        guard !isProcessing, !isScanning, !items.isEmpty else { return }
        isProcessing = true
        overallProgress = 0

        // Reset failed/pending items to pending if user re-runs
        for idx in items.indices {
            if case .failed = items[idx].status {
                items[idx].status = .pending
            }
        }

        let targetIDs = items.compactMap { item -> UUID? in
            if case .pending = item.status { return item.id }
            return nil
        }

        guard !targetIDs.isEmpty else {
            isProcessing = false
            statusMessage = "Tất cả file trong danh sách đã được xử lý"
            return
        }

        processingTask = Task {
            let total = Double(targetIDs.count)
            for (index, itemID) in targetIDs.enumerated() {
                if Task.isCancelled { break }
                guard let currentIndex = items.firstIndex(where: { $0.id == itemID }) else { continue }
                let itemURL = items[currentIndex].url
                let metadata = items[currentIndex].metadata

                items[currentIndex].status = .processing(progress: 0)
                statusMessage = "Đang xử lý (\(index + 1)/\(targetIDs.count)): \(itemURL.lastPathComponent)"

                do {
                    let kind = metadata?.kind ?? (MediaInspector.videoExtensions.contains(itemURL.pathExtension.lowercased()) ? .video : .image)
                    if kind == .image {
                        let (outURL, result) = try await Task.detached(priority: .userInitiated) {
                            try ImageWatermarkRemover.processFile(at: itemURL)
                        }.value

                        if let idx = items.firstIndex(where: { $0.id == itemID }) {
                            if result.applied {
                                items[idx].status = .cleaned(outputURL: outURL, ncc: result.ncc)
                                items[idx].watermarkBox = result.pos
                            } else {
                                items[idx].status = .skippedNoWatermark
                            }
                        }
                    } else {
                        let outResult = try await VideoWatermarkRemover.processFile(at: itemURL) { prog in
                            Task { @MainActor [weak self] in
                                guard let self, let idx = self.items.firstIndex(where: { $0.id == itemID }) else { return }
                                self.items[idx].status = .processing(progress: prog.percent / 100.0)
                                self.overallProgress = (Double(index) + prog.percent / 100.0) / total
                            }
                        }
                        if let idx = items.firstIndex(where: { $0.id == itemID }) {
                            items[idx].status = .cleaned(outputURL: outResult.outputURL, ncc: nil)
                        }
                    }
                } catch {
                    if let idx = items.firstIndex(where: { $0.id == itemID }) {
                        items[idx].status = .failed(message: error.localizedDescription)
                    }
                }

                overallProgress = Double(index + 1) / total
            }

            isProcessing = false
            if Task.isCancelled {
                statusMessage = "Đã dừng xử lý"
            } else {
                statusMessage = "Hoàn tất: \(cleanedCount)/\(items.count) file đã lưu hậu tố _clean"
            }
        }
    }

    func cancelProcessing() {
        processingTask?.cancel()
        processingTask = nil
    }

    private func loadThumbnailOnly(for id: UUID, url: URL, kind: MediaKind) {
        Task {
            let thumb = await generateThumbnail(for: url, kind: kind)
            guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
            items[idx].thumbnail = thumb
        }
    }

    private func generateThumbnail(for url: URL, kind: MediaKind) async -> NSImage? {
        await Task.detached(priority: .utility) {
            if kind == .image {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 160,
                    kCGImageSourceCreateThumbnailWithTransform: true
                ]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            } else {
                let asset = AVURLAsset(url: url)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 160, height: 160)
                guard let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }.value
    }
}
