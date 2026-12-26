# InkReader cho iPhone 18 Pro Max (iOS 17–27+)

Phiên bản iOS thuần **Swift / SwiftUI / TextKit / PDFKit** kế thừa gọn nhẹ từ InkReader & FoldReader, tối ưu cho màn hình **OLED 6.9" 120Hz ProMotion** và độ sáng tối thiểu **1-nit** ban đêm trên iPhone 18 Pro Max.

## Tính năng chính
- **Đọc trực tiếp EPUB / PDF / AZW3 (MOBI không DRM)** bằng engine thuần Apple (**0 `WKWebView`**, 0 SDK bên thứ ba):
  - **EPUB / AZW3**: `ZipArchiveExtractor` (`Compression`), `Azw3Parser` (`PalmDOC` + `HUFF/CDIC 17480`), `TextKit` `NSLayoutManager` phân trang 120Hz (1 cột dọc hoặc 2 cột đối xứng khi xoay ngang) & cuộn dọc.
  - **PDF**: Apple `PDFKit` tích hợp cắt viền trắng tự động (`PdfMarginCropper`) và **Đảo màu đêm OLED 1-nit**.
- **Google Drive tích hợp sâu**:
  - Dán link thư mục hoặc link tệp Drive công khai -> duyệt & tải hàng loạt **không cần đăng nhập**.
  - Kết nối Drive cá nhân qua **OAuth 2.0 PKCE (`ASWebAuthenticationSession`)**, **Access Token**, hoặc **API Key**.
  - Giải phóng bộ nhớ máy (`Tải trên Drive`) mà vẫn giữ nguyên tiến độ, dấu trang và ghi chú để tải lại 1 chạm.
- **Tương thích sao lưu JSON (v1–v4)** với FoldReader & InkReader (Android) qua Files hoặc thư mục `InkReader Backup` trên Google Drive.

## Cách cài lên iPhone 18 Pro Max

### Cách 1: Cài trực tiếp qua Mac + Xcode (khuyến nghị)
1. Giải nén mã nguồn và mở `InkReader.xcodeproj` bằng Xcode (Xcode 16 trở lên).
2. Chọn target **InkReader** -> tab **Signing & Capabilities** -> chọn Apple ID của bạn ở mục **Team** (miễn phí, không cần tài khoản Developer trả phí).
3. Cắm iPhone 18 Pro Max vào Mac, chọn thiết bị trên thanh Xcode và nhấn **Cmd + R** (`Product > Run`).

### Cách 2: Không có Mac — Build `.ipa` tự động bằng GitHub Actions & cài qua AltStore / SideStore
1. Đẩy thư mục `InkReader-iOS` này lên một repo GitHub (Public hoặc Private).
2. Mở tab **Actions** trên GitHub -> chạy workflow **Build InkReader iOS IPA** (`macos-latest`).
3. Tải file **InkReader-0.1.0-iOS-unsigned.ipa** trong mục Artifacts.
4. Cài file `.ipa` vào iPhone 18 Pro Max thông qua **SideStore**, **AltStore**, hoặc **Sideloadly** bằng Apple ID thường.
