# Hướng dẫn build & cài FilmApp lên iPhone 13 Pro từ Windows (không cần Mac)

Hướng dẫn từng bước cho người mới làm iOS: đẩy code lên GitHub -> dùng GitHub Actions (máy Mac đám mây) build file `.ipa` chưa ký -> dùng **Sideloadly** trên Windows ký bằng Apple ID miễn phí và cài lên iPhone 13 Pro.

---

## 1. Hạn mức phút macOS miễn phí trên GitHub Actions

- **Repo Private (GitHub Free):** Có gói dùng thử miễn phí **\$12/tháng** (tương đương 2.000 phút Linux chuẩn giá \$0.006/phút). Runner **macOS chuẩn** có giá **\$0.062/phút** (~10,3x Linux), tức khoảng **~193 phút macOS miễn phí/tháng** (mỗi lần chạy làm tròn lên theo phút nguyên).
- **Repo Public:** Runner chuẩn (gồm cả `macos-15`) được **miễn phí** (không trừ vào gói \$12).
- **Lưu ý tiết kiệm phút:** Workflow chỉ chạy thủ công (`workflow_dispatch`), không tự chạy mỗi lần `git push`. Hãy gom nhiều sửa đổi rồi mới bấm chạy 1 lần.
- **Bảo mật:** Không đưa Apple ID, mật khẩu hay file cấu hình nhạy cảm vào repo.

---

## 2. Tạo repo GitHub và đẩy code từ Windows

1. Tạo tài khoản/đăng nhập tại https://github.com -> bấm **New repository** (đặt tên ví dụ `FilmApp`, chọn Private hoặc Public).
2. Mở **PowerShell** tại thư mục `d:\FilmApp` và gắn remote (thay `<USER>` bằng tên GitHub của bạn):
   ```powershell
   git remote add origin https://github.com/<USER>/FilmApp.git
   git branch -M main
   git push -u origin main
   ```
3. Đăng nhập GitHub khi cửa sổ Git Credential Manager hiện ra.

---

## 3. Build file `.ipa` chưa ký trên GitHub Actions

1. Mở repo trên trình duyệt -> chọn tab **Actions**.
2. Ở cột trái, chọn **Build Unsigned iOS IPA**.
3. Bấm nút **Run workflow** -> giữ `configuration = Release` -> bấm **Run workflow**.
4. Chờ khoảng 2–4 phút cho lần chạy đầu tiên (lần sau nhanh hơn nhờ cache).
5. Khi chạy xong:
   - Nếu **thành công (dấu tích xanh)**: kéo xuống mục **Artifacts**, tải **FilmApp-Phase0-unsigned-ipa** rồi giải nén lấy file `FilmApp-Phase0-unsigned.ipa`.
   - Nếu **lỗi (dấu X đỏ)**: mở mục **Summary** trên trang chạy đó (hoặc tải artifact **error-summary**) để copy phần lỗi ngắn gửi lại cho trợ lý; không cần tải log đầy đủ.

---

## 4. Chuẩn bị máy tính Windows (chỉ làm 1 lần)

Sideloadly cần trình điều khiển Apple bản **cài trực tiếp từ Apple**, KHÔNG dùng bản tải từ Microsoft Store:

1. Nếu máy đã cài **iTunes** hoặc **iCloud** từ Microsoft Store, gỡ bỏ trước.
2. Tải và cài **iTunes (bản web 64-bit)** và **iCloud (bản web)** từ link hướng dẫn trên trang chủ Sideloadly (https://sideloadly.io).
3. Tải và cài **Sideloadly (64-bit)** từ https://sideloadly.io.
4. Cắm iPhone 13 Pro vào máy tính bằng cáp Lightning -> mở khóa iPhone -> bấm **Tin cậy (Trust)** máy tính này. Mở iTunes kiểm tra xem máy tính đã nhận iPhone chưa (sau đó có thể đóng iTunes).

---

## 5. Cài `.ipa` lên iPhone 13 Pro bằng Sideloadly

1. Mở **Sideloadly**.
2. Mục **iDevice**: kiểm tra đã hiện iPhone 13 Pro của bạn.
3. Mục **IPA**: kéo thả hoặc chọn file `FilmApp-Phase0-unsigned.ipa` vừa tải.
4. Mục **Apple ID**: nhập Apple ID miễn phí của bạn (khuyến nghị dùng một Apple ID phụ nếu muốn tách riêng, nhưng phải dùng **cùng một Apple ID** cho các lần cài lại sau này để không mất dữ liệu app).
5. **Giữ nguyên Bundle ID:** Không đổi `com.filmapp.camera` (đã cố định sẵn trong `project.yml`) để các lần cài đè sau 7 ngày vẫn giữ nguyên ảnh/dữ liệu trong app.
6. Bấm **Start** -> nhập mật khẩu Apple ID và mã xác thực 2 bước (2FA) nếu được hỏi -> chờ đến khi hiện **Done**.

---

## 6. Bật Chế độ nhà phát triển (Developer Mode) & Tin cậy chứng chỉ trên iPhone

Lần đầu cài app sideload trên iOS 16+:

1. **Tin cậy chứng chỉ:** Mở **Cài đặt (Settings) > Cài đặt chung (General) > Quản lý VPN & Thiết bị (VPN & Device Management)** -> chạm vào email Apple ID của bạn -> bấm **Tin cậy (Trust)**.
2. **Bật Developer Mode:** Mở **Cài đặt > Quyền riêng tư & Bảo mật (Privacy & Security) > Chế độ nhà phát triển (Developer Mode)** -> gạt bật -> khởi động lại iPhone -> xác nhận bật lại khi máy lên nguồn.
3. Quay ra màn hình chính và mở **FilmApp**, cấp quyền **Camera** khi được hỏi.

---

## 7. Gia hạn sau 7 ngày (giới hạn Apple ID miễn phí)

- Chứng chỉ từ Apple ID miễn phí hết hạn sau **7 ngày** (khi hết hạn, mở app sẽ bị văng ngay).
- **Cách gia hạn không mất dữ liệu:** Không xóa app trên iPhone. Cắm cáp (hoặc dùng Wi-Fi refresh của Sideloadly), mở Sideloadly và cài đè file `.ipa` bằng **cùng Apple ID** và **cùng Bundle ID**. Mọi ảnh DNG và dữ liệu trong `Documents` vẫn giữ nguyên.

---

## 8. Lấy ảnh DNG, JSON & Log từ iPhone về Windows

Mọi file app lưu đều bật `UIFileSharingEnabled`:

- **Cách 1 (trực tiếp trên iPhone):** Mở ứng dụng **Tệp (Files) > Trên iPhone của tôi (On My iPhone) > FilmApp**.
  - `Captures/` chứa từng thư mục ảnh (`.dng`, `metadata.json`, file LiDAR `.bin` nếu có) và file `device_capabilities_*.json` từ nút **Probe All**.
  - `Logs/` chứa file log `.log.txt`.
  - Bạn cũng có thể bấm nút **Lưu vào Tệp / Files** hoặc **Chia sẻ / Share** ngay trong tab **Tệp / Files** và tab **Logs** của app.
- **Cách 2 (copy nhanh qua cáp USB sang Windows):** Mở **iTunes** -> biểu tượng iPhone -> **Chia sẻ tệp (File Sharing)** -> chọn **FilmApp** -> chọn thư mục `Captures` hoặc `Logs` -> bấm **Lưu (Save...)** về `d:\FilmApp\captures\` để dùng cho Phase 1 trên Windows.
