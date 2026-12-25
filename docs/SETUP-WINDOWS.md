# Hướng dẫn cài đặt và build app iOS từ Windows (không cần Mac)

Tài liệu này viết cho người **chưa từng phát triển iOS**, sử dụng máy tính **Windows** và **iPhone 13 Pro**, theo luồng chính:

`Viết code trên Windows` → `Push lên GitHub` → `GitHub Actions (macOS) build IPA chưa ký` → `Tải IPA về Windows` → `Ký & cài lên iPhone bằng Sideloadly`

> **Nguyên tắc bảo mật:** Không bao giờ đưa Apple ID, mật khẩu Apple ID, mã 2FA hay file chứng chỉ cá nhân lên GitHub hoặc vào cấu hình CI. Việc ký app chỉ diễn ra cục bộ trên máy Windows của bạn thông qua Sideloadly.

---

## Phần 1. Chuẩn bị phần mềm trên Windows (chỉ làm 1 lần)

### 1.1. Cài trình điều khiển kết nối iPhone (bắt buộc cho Sideloadly)
Sideloadly cần trình điều khiển (driver) của Apple bản cài đặt truyền thống (**không** dùng bản Microsoft Store):

1. Cài **iTunes** bản Win64 trực tiếp từ Apple:
   - Tải tại: https://www.apple.com/itunes/download/win64
2. Cài **iCloud for Windows** bản không qua Store (nếu Sideloadly báo thiếu thành phần anisette/Apple Application Support):
   - Link tải thường có sẵn ngay trên trang chủ của Sideloadly.
3. Khởi động lại máy tính sau khi cài xong.

### 1.2. Cài Sideloadly trên Windows
1. Tải **Sideloadly (64-bit Windows)** từ trang chính thức: https://sideloadly.io/
2. Cài đặt như phần mềm Windows thông thường.
3. Cắm cáp USB từ iPhone 13 Pro vào máy Windows:
   - Mở khóa màn hình iPhone.
   - Khi iPhone hỏi **"Tin cậy máy tính này?" (Trust This Computer?)** → bấm **Tin cậy (Trust)** và nhập mật mã iPhone.
   - Mở **Sideloadly**, kiểm tra ô **iDevice** đã hiện tên iPhone 13 Pro của bạn.

### 1.3. Bật Chế độ nhà phát triển (Developer Mode) trên iPhone 13 Pro
(Yêu cầu bắt buộc từ iOS 16 trở lên để chạy app tự ký)
1. Mở **Cài đặt (Settings)** → **Quyền riêng tư & Bảo mật (Privacy & Security)**.
2. Kéo xuống gần cuối, chọn **Chế độ nhà phát triển (Developer Mode)**.
3. Gạt bật **Chế độ nhà phát triển** → iPhone sẽ yêu cầu **Khởi động lại (Restart)**.
4. Sau khi máy khởi động lại, xác nhận **Bật (Turn On)** và nhập mật mã máy.

*(Lưu ý: Nếu mục Developer Mode chưa xuất hiện trong Cài đặt, hãy thử cài app lần đầu bằng Sideloadly trước — sau khi Sideloadly đẩy app vào máy, mục này sẽ tự hiện ra).*

---

## Phần 2. Đẩy code và Build file `.ipa` trên GitHub Actions

### 2.1. Tiết kiệm phút build miễn phí trên GitHub Actions (cập nhật 2026)
- **Nếu kho chứa (repository) là Public:** Runner macOS tiêu chuẩn được **miễn phí không giới hạn**.
- **Nếu kho chứa là Private (GitHub Free):** Bạn có quỹ miễn phí tương đương **2.000 phút Linux/tháng** (tín dụng ~\$12/tháng), nhưng runner **macOS** tốn **gấp ~10 lần** (\$0.062/phút so với \$0.006/phút của Linux) → thực tế chỉ chạy được khoảng **194–200 phút macOS mỗi tháng**, và mỗi job bị làm tròn lên phút nguyên.
- Vì lý do này, workflow của dự án (`.github/workflows/build-ios.yml`):
  - **Chỉ chạy khi bạn bấm thủ công (`workflow_dispatch`)**, KHÔNG tự chạy mỗi khi `git push`.
  - Gộp toàn bộ bước sinh project, test và đóng gói IPA vào **1 job duy nhất** và có **cache** để giảm tối đa thời gian chạy.
  - Luôn chạy kiểm tra tĩnh trên Windows (`python scripts/verify_phase0.py`) và gom xong các thay đổi rồi mới bấm build.

### 2.2. Các bước chạy build và tải IPA
1. Đẩy commit mới nhất lên GitHub từ PowerShell:
   ```powershell
   git push origin main
   ```
2. Mở trình duyệt vào repo GitHub của bạn → bấm tab **Actions**.
3. Ở cột bên trái, chọn workflow **"Build iOS Unsigned IPA (Phase 0)"**.
4. Bấm nút **Run workflow** (góc phải):
   - Nhánh: `main`.
   - Tùy chọn `run_unit_tests`: chọn `true` (chạy nhanh XCTest trên Simulator trước khi build) hoặc `false` nếu muốn tiết kiệm tối đa phút build.
   - Bấm nút xanh **Run workflow**.
5. Chờ khoảng 3–6 phút cho đến khi dấu tích xanh xuất hiện.
6. Bấm vào lần chạy vừa xong, kéo xuống mục **Artifacts**, tải về file **`FilmApp-Phase0-unsigned-ipa.zip`**.
7. Giải nén file `.zip` trên Windows để lấy file **`FilmApp-Phase0-unsigned.ipa`**.

---

## Phần 3. Ký và cài đặt lên iPhone 13 Pro bằng Sideloadly

1. Kết nối iPhone 13 Pro với Windows bằng cáp USB (đã mở khóa màn hình).
2. Mở **Sideloadly**:
   - **iDevice:** xác nhận đúng iPhone 13 Pro.
   - **IPA:** kéo thả hoặc bấm chọn file `FilmApp-Phase0-unsigned.ipa`.
   - **Apple ID:** nhập địa chỉ email Apple ID miễn phí của bạn (khuyên dùng một Apple ID phụ nếu bạn muốn tách biệt, hoặc dùng Apple ID chính).
   - **Advanced Options:** **KHÔNG thay đổi Bundle ID** (mặc định đang cố định là `com.khang.filmapp` trong `project.yml`). Không bật "Change bundle ID".
3. Bấm nút **Start**.
4. Nhập mật khẩu Apple ID và mã xác thực 2 yếu tố (2FA) khi Sideloadly yêu cầu.
5. Chờ Sideloadly báo **Done**.

### Tin cậy nhà phát triển trên iPhone (chỉ làm lần đầu)
1. Mở **Cài đặt (Settings)** → **Cài đặt chung (General)** → **Quản lý VPN & Thiết bị (VPN & Device Management)**.
2. Dưới mục **Ứng dụng nhà phát triển (Developer App)**, chạm vào email Apple ID của bạn.
3. Bấm **Tin cậy "..." (Trust)** → xác nhận **Tin cậy**.
4. Quay ra màn hình chính và mở **FilmApp**.

---

## Phần 4. Hạn 7 ngày của Apple ID miễn phí & Bảo toàn dữ liệu

Khi dùng Apple ID miễn phí, chứng chỉ ký app có hiệu lực đúng **7 ngày**. Sau 7 ngày, bấm vào icon app sẽ bị văng ra ngay.

### Cách gia hạn KHÔNG mất ảnh / cuộn phim:
1. **TUYỆT ĐỐI KHÔNG XÓA APP** trên iPhone.
2. Cắm iPhone vào Windows, mở Sideloadly, chọn lại file `.ipa` (cũ hoặc bản cập nhật mới) với **cùng Apple ID** và **cùng Bundle ID (`com.khang.filmapp`)**, rồi bấm **Start** để cài đè.
3. Toàn bộ ảnh DNG, cuộn phim và nhật ký trong thư mục `Documents` của app sẽ được giữ nguyên.
4. *(Tùy chọn)* Có thể bật tính năng **Wi-Fi Refresh** trong Sideloadly để tự gia hạn khi iPhone và máy Windows chung mạng Wi-Fi.

### Sao lưu an toàn trước khi cài lại:
- Trong app, vào tab **Kho chụp (Captures)** → bấm **Xuất sao lưu (Export Backup)** để lưu gói sao lưu vào app **Tệp (Files)** (hoặc chuyển ra máy Windows).
- Nếu buộc phải gỡ app và cài mới, chỉ cần mở app mới → bấm **Nhập sao lưu (Import Backup)** để khôi phục lại dữ liệu.

---

## Phần 5. Lấy file DNG và Log từ iPhone sang Windows

App đã bật chia sẻ thư mục chuẩn của iOS (`UIFileSharingEnabled` & `LSSupportsOpeningDocumentsInPlace`), nên mọi dữ liệu đều hiện trực tiếp trên điện thoại và có thể lấy bằng **2 cách**:

### Cách 1: Dùng app Tệp (Files) ngay trên iPhone
1. Mở app **Tệp (Files)** → **Duyệt (Browse)** → **Trên iPhone của tôi (On My iPhone)** → **FilmApp**.
2. Bên trong có hai thư mục:
   - `Captures/` — mỗi lần chụp là một thư mục con chứa file `.dng`, `metadata.json`, và file depth (`.depth.bin`, `.depth.png`) nếu có.
   - `Logs/` — file log văn bản (`filmapp.log`) và `device_capabilities.json`.
3. Bạn có thể xem, chia sẻ hoặc nén thư mục gửi sang máy tính.

### Cách 2: Chép thẳng qua cáp USB sang Windows (nhanh nhất cho file DNG lớn)
1. Cắm iPhone vào Windows, mở **iTunes** (hoặc **Apple Devices**).
2. Chọn biểu tượng chiếc iPhone → mục **Chia sẻ tệp (File Sharing)** ở cột trái → chọn **FilmApp**.
3. Chọn thư mục `Captures` hoặc `Logs` → bấm **Lưu (Save...)** để chép thẳng vào máy Windows (ví dụ vào thư mục `d:\FilmApp\captures\`).

---

## Phần 6. Khắc phục lỗi thường gặp

| Triệu chứng | Nguyên nhân & Cách xử lý |
| :--- | :--- |
| Sideloadly báo `Guru Meditation` / `Anisette failed` | Thiếu iTunes/iCloud bản cài trực tiếp (không phải bản Microsoft Store). Gỡ bản Store, cài bản tải từ apple.com rồi khởi động lại Windows |
| Sideloadly báo `Maximum number of apps for free development profiles` | Apple ID miễn phí chỉ cho phép tối đa **3 app** tự ký cùng lúc (và 10 App ID mỗi 7 ngày). Xóa bớt app sideload khác không dùng |
| Mở app trên iPhone báo *"Developer Mode Required"* | Làm lại bước **1.3** để bật Chế độ nhà phát triển và khởi động lại iPhone |
| App mở lên nhưng đen màn hình camera | Vào **Cài đặt → FilmApp → Camera** kiểm tra đã cấp quyền chưa; vào tab **Chẩn đoán (Diagnostics)** xuất file log gửi lại |
| GitHub Actions build lỗi | Bấm vào job bị đỏ trên tab Actions, tải Artifact build log (nếu có) hoặc chép đoạn lỗi màu đỏ trong bước `Build unsigned iOS app` gửi lại để sửa một lượt rồi mới chạy build tiếp |
