# AGENTS.md — FlowZero macOS Native

## Mục đích dự án (Project Purpose)
**FlowZero** là ứng dụng **macOS Native** (viết bằng Swift + SwiftUI + CoreGraphics/AVFoundation) chuyên dùng để **xoá watermark của Google Flow / Gemini** trên ảnh và video hoàn toàn cục bộ (offline, 100% private).

Ứng dụng được chuyển đổi từ Chrome Extension (`flow-zero-extension`) sang desktop app độc lập để tối ưu thao tác hàng loạt trên macOS, tận dụng phần cứng Apple Silicon và loại bỏ toàn bộ mã nguồn liên quan đến trình duyệt/extension.

## Phạm vi & Nguyên tắc cốt lõi
- **Chỉ tập trung vào xoá watermark Google Flow / Gemini** trong ảnh và video cục bộ. Không thêm các tính năng trình duyệt, web scraping, download interception hay gọi API bên ngoài.
- **Tự động nhận diện tỷ lệ & kích thước media**: Tự động đọc kích thước thực (`width × height`, tính cả EXIF orientation của ảnh và `preferredTransform` của video) và tỷ lệ khung hình để khớp bảng profile cố định hoặc tự động định vị theo tỷ lệ (`locateProportionalAnchor`, `locateRobust`, `LocalFlowWatermarkRemover` cho 9:16).
- **Quy tắc thư mục & đầu ra**:
  - Kéo thả hoặc chọn thư mục chỉ quét media ở cấp thư mục hiện tại (bỏ qua thư mục con).
  - Chỉ nhận các định dạng media hợp lệ (Ảnh: `png`, `jpg`, `jpeg`, `webp`, `heic`; Video: `mp4`, `mov`, `m4v`).
  - Tự động bỏ qua các file đã được xử lý trước đó (tên file có hậu tố `_clean` trước phần mở rộng).
  - File kết quả được lưu **cùng thư mục với file gốc** với hậu tố `_clean` (ví dụ: `image.png` → `image_clean.png`, `clip.mp4` → `clip_clean.mp4`).
- **An toàn với ảnh sạch**: Nếu không phát hiện watermark đạt ngưỡng tin cậy, giữ nguyên ảnh/video gốc (không làm mờ nhầm).

## Cấu trúc thư mục
- `Package.swift` — Khai báo Swift Package (`FlowZeroCore`, `FlowZeroApp`, `FlowZeroCoreTests`), target macOS 15+.
- `Sources/FlowZeroCore/` — Thư viện xử lý watermark cốt lõi:
  - `AlphaMask.swift`: Alpha map 48×48 nhúng sẵn và bilinear resize.
  - `WatermarkProfiles.swift`: Bảng profile kích thước chuẩn cho ảnh & video, hằng số ngưỡng NCC.
  - `ImageWatermarkRemover.swift`: Bộ nhận diện V8 (strict anchor, bounded recovery, proportional anchor, robust corner scan) + phục hồi V7 (exact alpha unblend, small-star inpaint, scaled rim repair, grain match, dark bilateral denoise) + fallback 9:16.
  - `VideoWatermarkRemover.swift`: Pipeline video native dùng `AVAssetReader` + `AVAssetWriter` (VideoToolbox hardware encode, audio passthrough, auto-align anchor).
  - `MediaInspector.swift`: Đọc thông số media (kích thước, tỷ lệ khung hình chuẩn hoá, loại media) và lọc file hợp lệ.
- `Sources/FlowZeroApp/` — Giao diện SwiftUI macOS:
  - Kéo thả file media / thư mục, chọn thư mục nguồn.
  - Danh sách file đã chọn (kèm badge kích thước & tỷ lệ tự nhận diện, nút `×` để xoá từng file).
  - Xem trước Before/After vùng watermark và theo dõi tiến trình xử lý hàng loạt.
- `Tests/FlowZeroCoreTests/` — Bộ kiểm thử đơn vị và hồi quy (bao gồm fixture `real-flow-512x382.rgba`).
- `scripts/build-app.sh` — Script build bản release và đóng gói `FlowZero.app`.

## Lệnh Build & Test
- Chạy unit tests:
  ```bash
  swift test
  ```
- Build ứng dụng:
  ```bash
  swift build
  ```
- Đóng gói `FlowZero.app` (Universal `arm64` + `x86_64`):
  ```bash
  ./scripts/build-app.sh
  ```
- Đóng gói bộ cài `.dmg` (kèm shortcut `Applications` để kéo thả):
  ```bash
  ./scripts/build-dmg.sh
  ```
