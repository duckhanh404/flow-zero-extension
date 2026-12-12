import SwiftUI
import AppKit
import FlowZeroCore

struct BeforeAfterPreviewView: View {
    let item: MediaQueueItem
    @State private var splitRatio: Double = 0.5
    @State private var zoomCorner: Bool = true
    @State private var beforeImage: NSImage?
    @State private var afterImage: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.url.lastPathComponent)
                        .font(.headline)
                        .lineLimit(1)
                    if let meta = item.metadata {
                        Text("\(meta.dimensionsLabel) · Tỷ lệ \(meta.aspectRatioLabel) · \(meta.kind == .image ? "Ảnh" : "Video")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Toggle("Zoom góc watermark", isOn: $zoomCorner)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if item.metadata?.kind == .video {
                VideoBeforeAfterPreviewView(
                    beforeURL: item.url,
                    afterURL: cleanedOutputURL,
                    metadata: item.metadata,
                    splitRatio: $splitRatio,
                    zoomCorner: $zoomCorner
                )
                statusFooter
            } else if let before = beforeImage {
                GeometryReader { geo in
                    let size = geo.size
                    ZStack(alignment: .leading) {
                        displayImage(before, in: size)
                            .overlay(alignment: .topLeading) {
                                labelPill("Trước")
                            }

                        if let after = afterImage {
                            displayImage(after, in: size)
                                .mask(
                                    HStack(spacing: 0) {
                                        Color.clear.frame(width: size.width * splitRatio)
                                        Color.black
                                    }
                                )
                                .overlay(alignment: .topTrailing) {
                                    labelPill("Sau (_clean)")
                                }

                            Rectangle()
                                .fill(Color.white.opacity(0.9))
                                .frame(width: 2)
                                .shadow(radius: 2)
                                .offset(x: size.width * splitRatio - 1)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .background(Color.black.opacity(0.25))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                splitRatio = min(1, max(0, value.location.x / max(1, size.width)))
                            }
                    )
                }
                if afterImage != nil {
                    HStack {
                        Text("Kéo thanh trượt để so sánh Trước / Sau")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Slider(value: $splitRatio, in: 0...1)
                            .frame(width: 160)
                    }
                }
                statusFooter
            } else {
                ProgressView("Đang tải xem trước...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .task(id: item.id) {
            await loadImages()
        }
        .onChange(of: item.status) { _, _ in
            Task { await loadImages() }
        }
    }

    @ViewBuilder
    private func displayImage(_ nsImage: NSImage, in container: CGSize) -> some View {
        let cropped = zoomCorner ? cropBottomRightCorner(nsImage) : nsImage
        Image(nsImage: cropped)
            .resizable()
            .scaledToFit()
            .frame(width: container.width, height: container.height)
    }

    private func cropBottomRightCorner(_ image: NSImage) -> NSImage {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
        let cropW = max(120, min(cg.width, Int(Double(min(cg.width, cg.height)) * 0.35)))
        let cropH = cropW
        let rect = CGRect(x: cg.width - cropW, y: cg.height - cropH, width: cropW, height: cropH)
        guard let sub = cg.cropping(to: rect) else { return image }
        return NSImage(cgImage: sub, size: NSSize(width: sub.width, height: sub.height))
    }

    private func labelPill(_ text: String) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(8)
    }

    @ViewBuilder
    private var statusFooter: some View {
        switch item.status {
        case .cleaned(let outputURL, let ncc):
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Đã lưu: \(outputURL.lastPathComponent)")
                    .font(.caption)
                if let ncc {
                    Text(String(format: "(NCC %.2f)", ncc))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Hiện trong Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([outputURL])
                }
                .controlSize(.small)
            }
        case .skippedNoWatermark:
            HStack {
                Image(systemName: "shield.checkmark").foregroundStyle(.blue)
                Text("Không thấy watermark — giữ nguyên bản gốc")
                    .font(.caption)
                Spacer()
            }
        case .failed(let msg):
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(msg).font(.caption).foregroundStyle(.red)
                Spacer()
            }
        default:
            EmptyView()
        }
    }

    private var cleanedOutputURL: URL? {
        if case .cleaned(let outURL, _) = item.status {
            return outURL
        }
        return nil
    }

    private func loadImages() async {
        beforeImage = NSImage(contentsOf: item.url)
        switch item.status {
        case .cleaned(let outURL, _):
            afterImage = NSImage(contentsOf: outURL)
        default:
            afterImage = nil
        }
    }
}
