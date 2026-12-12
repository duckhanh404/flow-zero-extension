import SwiftUI
import AppKit
import FlowZeroCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApp.applicationIconImage = FlowZeroLogo.renderNSImage(size: 512)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct FlowZeroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var vm = MediaQueueViewModel()

    var body: some Scene {
        WindowGroup("FlowZero — Watermark Remover") {
            ContentView(vm: vm)
                .frame(minWidth: 920, minHeight: 580)
        }
        .windowStyle(.titleBar)
    }
}

struct ContentView: View {
    @ObservedObject var vm: MediaQueueViewModel
    @State private var isLeftDropTargeted = false
    @State private var isListDropTargeted = false
    @State private var isRightDropTargeted = false

    private var isDropTargeted: Bool {
        isLeftDropTargeted || isListDropTargeted || isRightDropTargeted
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbarView
            Divider()

            HSplitView {
                leftPane
                    .frame(minWidth: 380, idealWidth: 440)

                rightPane
                    .frame(minWidth: 420)
            }

            Divider()
            footerBar
        }
    }

    private var toolbarView: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                FlowZeroLogoView(size: 24)
                Text("FlowZero")
                    .font(.headline)
            }
            .padding(.trailing, 6)

            Divider()
                .frame(height: 18)

            Button {
                vm.openFolderPicker()
            } label: {
                Label("Chọn Thư mục…", systemImage: "folder.badge.plus")
            }
            .disabled(vm.isProcessing || vm.isScanning)

            Button {
                vm.openFilePicker()
            } label: {
                Label("Chọn File…", systemImage: "photo.on.rectangle.angled")
            }
            .disabled(vm.isProcessing || vm.isScanning)

            Button {
                vm.clearAll()
            } label: {
                Label("Xoá hết", systemImage: "trash")
            }
            .disabled(vm.isProcessing || vm.isScanning || vm.items.isEmpty)

            Spacer()

            if vm.isProcessing {
                Button(role: .destructive) {
                    vm.cancelProcessing()
                } label: {
                    Label("Dừng", systemImage: "stop.fill")
                }
            } else {
                Button {
                    vm.startProcessing()
                } label: {
                    Label("Xoá Watermark (\(vm.pendingCount))", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.pendingCount == 0 || vm.isScanning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var leftPane: some View {
        VStack(spacing: 0) {
            dropZoneBanner
                .padding(12)

            if vm.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("Chưa có file nào được chọn")
                        .font(.subheadline.weight(.medium))
                    Text("Kéo thả thư mục hoặc file ảnh/video (PNG, JPG, WebP, HEIC, MP4, MOV).\nTự động bỏ qua thư mục con và file *_clean.*")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
                .contentShape(Rectangle())
            } else {
                List(selection: $vm.selectedItemID) {
                    ForEach(vm.items) { item in
                        MediaRowView(item: item, isProcessing: vm.isProcessing) {
                            vm.removeItem(item.id)
                        }
                        .tag(item.id)
                    }
                }
                .listStyle(.inset)
                .dropDestination(for: URL.self) { urls, _ in
                    handleDroppedURLs(urls)
                } isTargeted: { targeted in
                    isListDropTargeted = targeted
                }
            }
        }
        .overlay {
            if isLeftDropTargeted || isListDropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.05)))
                    .padding(4)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            isLeftDropTargeted = targeted
        }
    }

    private var dropZoneBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: isDropTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down")
                .font(.title2)
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Kéo thả thư mục hoặc file ảnh / video vào đây")
                    .font(.subheadline.weight(.medium))
                Text("Lưu kết quả cùng thư mục gốc với hậu tố _clean")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(isDropTargeted ? Color.accentColor.opacity(0.08) : Color.secondary.opacity(0.05))
                )
        )
    }

    private var rightPane: some View {
        ZStack {
            if let selected = vm.selectedItem {
                BeforeAfterPreviewView(item: selected)
            } else {
                VStack(spacing: 12) {
                    FlowZeroLogoView(size: 48)
                    Text("Chọn một file trong danh sách để xem trước")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if isRightDropTargeted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.08)))
                    .overlay {
                        Label("Thả file / thư mục vào đây", systemImage: "tray.and.arrow.down.fill")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            handleDroppedURLs(urls)
        } isTargeted: { targeted in
            isRightDropTargeted = targeted
        }
    }

    private var footerBar: some View {
        HStack(spacing: 12) {
            if vm.isScanning {
                ProgressView()
                    .controlSize(.small)
            }
            Text(vm.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            if vm.isProcessing {
                ProgressView(value: vm.overallProgress)
                    .frame(width: 160)
                Text("\(Int((vm.overallProgress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func handleDroppedURLs(_ urls: [URL]) -> Bool {
        let fileURLs = urls.filter(\.isFileURL)
        guard !fileURLs.isEmpty else { return false }
        vm.addDroppedURLs(fileURLs)
        return true
    }
}

struct MediaRowView: View {
    let item: MediaQueueItem
    let isProcessing: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumb = item.thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .scaledToFill()
                } else {
                    ZStack {
                        Color.secondary.opacity(0.15)
                        Image(systemName: "photo")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 3) {
                Text(item.url.lastPathComponent)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let meta = item.metadata {
                        Text(meta.dimensionsLabel)
                        Text("·")
                        Text(meta.aspectRatioLabel)
                        Text("·")
                        Text(meta.kind == .video ? "Video" : "Ảnh")
                    } else {
                        Text("Đang đọc thông số…")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                statusBadge
            }

            Spacer()

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Xoá khỏi danh sách")
            .disabled(isProcessing && !item.status.isDone)
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch item.status {
        case .pending:
            Text("Chờ xử lý")
                .font(.caption2)
                .foregroundStyle(.secondary)
        case .processing(let progress):
            HStack(spacing: 6) {
                ProgressView(value: progress > 0 ? progress : nil)
                    .controlSize(.small)
                    .frame(width: 80)
                if progress > 0 {
                    Text("\(Int((progress * 100).rounded()))%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        case .cleaned(let outURL, _):
            Label(outURL.lastPathComponent, systemImage: "checkmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(.green)
                .lineLimit(1)
        case .skippedNoWatermark:
            Label("Không thấy watermark", systemImage: "shield.checkmark")
                .font(.caption2)
                .foregroundStyle(.blue)
        case .failed(let msg):
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(1)
        }
    }
}
