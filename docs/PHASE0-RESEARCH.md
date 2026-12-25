# Báo cáo Nghiên cứu Giai đoạn 0: Datasheet Đợt 1, Đường Build & Rủi ro

Tài liệu này tổng hợp kết quả kiểm chứng thực tế trong Giai đoạn 0 (tuân thủ Luật cứng Mục 9 trong [AGENTS.md](../AGENTS.md) và [SPEC.md](SPEC.md)).

---

## 1. Kiểm kê Datasheet chính hãng cho Phim Đợt 1

Cả 3 file PDF kỹ thuật chính thức từ **Kodak Alaris** (bản cập nhật tháng 2/2016) đã được tìm thấy, tải về và kiểm tra trực tiếp từng trang/đồ thị. **Chưa có số liệu nào bị bịa hoặc suy diễn.**

### 1.1. Kodak Professional Portra 400 (`E-4050`, Revised Feb 2016 — 4 trang)
- **Nguồn chính hãng:** `https://business.kodakmoments.com/sites/default/files/files/resources/e4050_portra_400.pdf`
- **Thông số đã xác minh từ datasheet (`confidence: datasheet`):**
  - ISO thật: **400** (Daylight / Electronic Flash, không filter; trang 1). Mã cuộn 135: `5056`, nền acetate `0.13 mm` (trang 1).
  - Quy trình: **C-41** (KODAK FLEXICOLOR; trang 2). Cân bằng màu: **Daylight 5500K** (tungsten 3200K cần filter 80A, EI 100; trang 1).
  - **Gray Card 18% (Status M Red Filter / Wratten No. 92):** Density chuẩn **`0.77 – 0.87`** (trung điểm `0.82`; trang 3 — dùng làm mốc kiểm chuẩn cho tiêu chí nghiệm thu Mục 10).
  - **Độ hạt (Print Grain Index — PGI, khung 24×36mm / 135):** `37` (4×6 in, 4.4×), `59` (8×10 in, 8.8×), `89` (16×20 in, 17.8×) — trang 3. *(Datasheet nêu rõ PGI là thang cảm nhận, không quy đổi trực tiếp sang RMS granularity; JND = 4 đơn vị, ngưỡng thấy hạt = 25).*
  - **Reciprocity:** Không cần bù phơi sáng hay màu trong khoảng **`1/10,000 s` đến `1 s`** (trang 2).
  - **4 đồ thị vector đầy đủ ở trang 4 (sẵn sàng số hóa ở GĐ 1):**
    1. *Characteristic Curves* (`E4040C`, Daylight, Status M, `Log H Ref = -1.44`, 3 lớp `B, G, R`).
    2. *Spectral-Dye-Density Curves* (`400–700 nm`, có cả đường `Minimum Density` mặt nạ cam và `Midscale Neutral`).
    3. *Spectral-Sensitivity Curves* (`250–750 nm`, `1/50 s`, Status M, `0.2 > D-min`, 3 lớp Yellow-/Magenta-/Cyan-Forming).
    4. *Modulation Transfer Function (MTF)* (`E4040P`, `1–100+ cycles/mm`, 3 kênh `R, G, B` riêng, thể hiện rõ overshoot vùng tần số thấp do DIR couplers).
- **Tham số KHÔNG có số liệu định lượng trong `E-4050` (sẽ phải gắn nhãn `estimated` hoặc hiệu chỉnh thực nghiệm ở GĐ 1/GĐ 5):**
  - Reciprocity cho phơi sáng dài hơn `1 s` (datasheet chỉ khuyên tự test).
  - Ma trận tương tác DIR coupler định lượng giữa các lớp.
  - Đường cong phản ứng khi push/pull C-41.
  - Thông số hàm lan truyền halation (PSF bán kính & cường độ).

### 1.2. Kodak Gold 200 (`E-7022`, Revised Feb 2016 — 5 trang, trang 5 trắng)
- **Nguồn chính hãng:** `https://business.kodakmoments.com/sites/default/files/files/resources/E7022_Gold_200.pdf`
- **Thông số đã xác minh từ datasheet (`confidence: datasheet`):**
  - ISO thật: **200** (Daylight / Electronic Flash; trang 1). Cân bằng màu: **Daylight 5500K** (3200K với 80A cho EI 50; trang 1). Latitude nêu rõ: `-2` đến `+3` stop (trang 1).
  - Quy trình: **C-41** (KODAK FLEXICOLOR; trang 2).
  - **Gray Card 18% (Status M Red Filter / Wratten No. 92):** Density chuẩn **`0.85 – 1.05`** (trung điểm `0.95`; trang 2).
  - **Độ hạt (Print Grain Index — PGI, khung 24×36mm / 135):** **`44`** (4×6 in, 4.4×; trang 3).
  - **Reciprocity:** Không cần bù từ **`1/10,000 s` đến `1 s`** (trang 2).
  - **3 đồ thị vector đầy đủ ở trang 4:**
    1. *Characteristic Curves* (`E7022B`, Daylight, Status M, `Log H Ref = -1.14`, 3 lớp `B, G, R`).
    2. *Spectral-Dye-Density Curves* (`400–700 nm`, có `Minimum Density` mặt nạ cam và `Midscale Neutral`).
    3. *Spectral-Sensitivity Curves* (`E7022C`, `250–750 nm`, `1/50 s`, Status M, `0.2 > D-min`, 3 lớp).
- **LƯU Ý QUAN TRỌNG — Tham số KHÔNG có trong `E-7022` (bản 2/2016):**
  - **Thiếu đồ thị MTF** (trang 4 chỉ có 3 đồ thị, bỏ trống góc dưới phải). Trước GĐ 1 sẽ hỏi ý kiến bạn xem có muốn cung cấp thêm tài liệu MTF bản cũ hơn (nếu có) hay gắn nhãn `estimated` (tham chiếu dòng consumer Kodak C-41) cho MTF của Gold 200.
  - Thiếu bảng reciprocity `> 1 s`, ma trận DIR định lượng, đường cong push/pull, halation PSF (`estimated`).

### 1.3. Kodak Professional Tri-X 400 (`F-4017`, Revised Feb 2016 — 9 trang)
- **Nguồn chính hãng:** `https://business.kodakmoments.com/sites/default/files/files/resources/f4017_TriX.pdf`
- **Thông số đã xác minh từ datasheet (`confidence: datasheet`):**
  - Phim đen trắng panchromatic, mã `400TX`, ISO thật **400** (trang 1). Quy trình: **B&W** (D-76, T-MAX, XTOL, HC-110; trang 3–5). Contrast Index mục tiêu chuẩn: **`0.56`** (trang 2).
  - **Reciprocity (CÓ BẢNG ĐẦY ĐỦ — trang 2):**
    - `1/100,000 s`: `+1 stop`, dev `+20%`
    - `1/10,000 s`: `+1/2 stop`, dev `+15%`
    - `1/1,000 s`: `0 stop`, dev `+10%`
    - `1/100 s` – `1/10 s`: `0 stop`
    - `1 s`: `+1 stop` (hoặc điều chỉnh thời gian thành `2 s`), dev `-10%`
    - `10 s`: `+2 stops` (hoặc `50 s`), dev `-20%`
    - `100 s`: `+3 stops` (hoặc `1200 s`), dev `-30%`
  - **Độ hạt (Diffuse rms Granularity):** **`17` (fine)** đo ở net diffuse density `1.0`, khẩu độ đo `48 µm`, phóng đại `12×`, tráng HC-110 Dilution B ở `20°C` (trang 6). *(Lưu ý: thang RMS không quy đổi trực tiếp sang PGI của Portra/Gold).*
  - **Push processing:** Có đầy đủ bảng thời gian tráng EI 1600 (+2 stop) và EI 3200 (+3 stop) (trang 4–5).
  - **Các đồ thị vector đầy đủ ở trang 7–8:**
    1. *MTF* (`1–600 cycles/mm`, D-76 Large Tank, Diffuse Visual; trang 7).
    2. *Spectral Sensitivity Curves* (`250–750 nm`, `0.5 s`, Diffuse Visual, `D=0.3>Gross Fog` và `D=1.0>Gross Fog`; trang 7).
    3. *Characteristic Curves* cho `400TX 35mm`: **T-MAX Developer** ở `6, 7, 9, 11 phút` (trang 7) và **D-76 Developer** ở `6, 8, 10, 12 phút` (trang 8) — cho phép dựng đường cong tráng chuẩn và push/pull trực tiếp từ số liệu hãng.
    4. *Contrast Index Curves* theo thời gian tráng cho 7 loại thuốc tráng (trang 8).
- **Tham số KHÔNG có trong `F-4017` (`estimated` ở GĐ 1 nếu chưa bổ sung thêm datasheet giấy in):**
  - Thông số halation PSF định lượng.
  - Đường cong đặc trưng giấy in đen trắng nhiều cấp độ tương phản (ở GĐ 1 sẽ tìm thêm datasheet chính hãng giấy Ilford Multigrade RC hoặc Kodak Polymax).

---

## 2. Đánh giá Đường Build từ Windows & Hạn mức GitHub Actions

### 2.1. GitHub Actions (đường build chính — ĐÃ CHỌN)
- **Hạn mức miễn phí (kiểm tra 2026):**
  - Kho chứa **Public:** Miễn phí không giới hạn cho runner tiêu chuẩn (`macos-15`, `ubuntu-latest`, `windows-latest`).
  - Kho chứa **Private (GitHub Free):** Tương đương **2.000 phút Linux/tháng** (hạn mức tín dụng ~\$12/tháng). Runner `macos` tiêu chuẩn tính khoảng \$0.062/phút (gấp **~10×** so với Linux \$0.006/phút) → tương đương **~194–200 phút macOS thực tế/tháng**, và mỗi job làm tròn lên phút nguyên.
- **Tối ưu áp dụng trong `.github/workflows/build-ios.yml`:**
  - Chỉ kích hoạt thủ công bằng `workflow_dispatch`.
  - Gộp toàn bộ vào **1 job duy nhất** để không bị làm tròn phút nhiều lần.
  - Chạy `scripts/verify_phase0.py` đầu tiên để phát hiện sớm lỗi cấu trúc trong vài giây.
  - Bật cache cho XcodeGen / Homebrew và DerivedData.

### 2.2. Đánh giá tùy chọn `xtool` trên WSL
- **Khả năng:** `xtool` có thể biên dịch mã Swift và đóng gói/ký IPA từ WSL trên Windows (yêu cầu cài WSL2 + `usbipd-win` + Swift Linux toolchain + giải nén `Xcode.xip`).
- **Lý do CHƯA chuyển sang `xtool`:** Ứng dụng sử dụng pipeline xử lý ảnh bằng **Metal shaders** (`.metal` → `.metallib`) từ GĐ 2 trở đi. Trình biên dịch `metal` / `metallib` của Apple không có bản native chạy trên Linux/WSL. Theo yêu cầu Mục 2A (*"Chỉ chuyển sang nếu build được cả shader Metal và cài chạy được"*), dự án giữ **GitHub Actions (macOS) + XcodeGen + Sideloadly** làm đường build chính thức.

---

## 3. Khai báo Giấy phép Thư viện & Thành phần (Tuân thủ Luật cứng Mục 9)

| Giai đoạn | Thành phần | Giấy phép | Mục đích & Ghi chú |
| :--- | :--- | :--- | :--- |
| GĐ 0 (App iOS) | Apple SDK (`SwiftUI`, `AVFoundation`, `CoreImage`, `UIKit`, `UniformTypeIdentifiers`, `OSLog`) | Apple SDK License | 100% framework hệ thống, **0 thư viện bên thứ ba** trong app |
| GĐ 0 (CI Build) | `XcodeGen` | **MIT** | Công cụ sinh `.xcodeproj` trên GitHub Actions, không nhúng vào app |
| GĐ 0 (Script kiểm tra) | Python Standard Library | PSF License | Chỉ dùng thư viện chuẩn Python 3 trên Windows |
| GĐ 1 (Dự kiến — chưa cài) | `numpy`, `scipy`, `tifffile`, `colour-science` | **BSD-3-Clause** | Engine tham chiếu Python chạy trên Windows |
| GĐ 1 (Dự kiến — chưa cài) | `rawpy` (bọc LibRaw), `Pillow`, `pytest` | **MIT** (LibRaw: **LGPL-2.1 / CDDL**) | Đọc DNG Bayer RAW & kiểm thử trên Windows (không đóng gói vào app iOS) |
| GĐ 2+ (Dự kiến — chưa cài) | Apple `coreml-depth-anything-v2-small` | **Apache 2.0** | Ước lượng độ sâu cho tele / ngoài tầm LiDAR (5m). Lưu ý: **chỉ dùng bản Small** (Apache 2.0); **cấm** bản Base/Large/Giant vì giấy phép CC-BY-NC |
| Cấm sử dụng | `spektrafilm` và mọi mã nguồn GPL | **GPLv3** | Tuyệt đối không sao chép theo Luật cứng Mục 9 |

---

## 4. Danh sách Rủi ro Kỹ thuật & Phương án Dự phòng

1. **LiDAR + Bayer RAW đồng thời trên iPhone 13 Pro:**
   - *Rủi ro:* Thiết bị ảo `.builtInLiDARDepthCamera` thường hỗ trợ depth nhưng có thể không trả về format Bayer RAW (hoặc từ chối `isDepthDataDeliveryEnabled = true` với RAW-only `AVCapturePhotoSettings`).
   - *Kiểm chứng GĐ 0:* App thử GĐ 0 cài đặt cả **Phương án A (trực tiếp trên `builtInLiDARDepthCamera`)** lẫn **Phương án B (bắt frame LiDAR depth `Float32` ngay trước khi chuyển nhanh sang `.builtInWideAngleCamera` chụp Bayer RAW + đo độ trễ ms)**, đồng thời quét khả năng `AVCaptureMultiCamSession` trong Hardware Probe.
2. **Bracket Bayer RAW (`AVCapturePhotoBracketSettings`):**
   - *Rủi ro:* Giới hạn `maxBracketedCapturePhotoCount` hoặc lỗi runtime khi kết hợp manual exposure bracket với Bayer RAW trên từng ống kính vật lý.
   - *Kiểm chứng GĐ 0:* Kiểm tra `maxBracketedCapturePhotoCount`, bọc bắt `NSException` qua Objective-C (`ObjCExceptionCatcher`), và có đường dự phòng chụp chuỗi 3 tấm manual exposure tuần tự khi hardware bracket bị từ chối.
3. **So sánh Apple ProRAW vs Bracket Bayer RAW (cảnh tương phản cao):**
   - *Rủi ro:* ProRAW đã qua quá trình demosaic/Smart HDR/sharpening của Apple (vi phạm tinh thần ảnh thô), trong khi đơn tấm Bayer RAW có thể thiếu dynamic range ở cảnh tương phản mạnh.
   - *Kiểm chứng GĐ 0:* App thử có chế độ **HDR Compare** chụp cùng cảnh cả 1 tấm ProRAW và 3 tấm Bracket Bayer RAW (`-2, 0, +2 EV`) để phân tích định lượng ngay khi bạn gửi file DNG thật về máy Windows.
4. **Hạn 7 ngày Apple ID miễn phí & thiếu Xcode Debugger:**
   - *Giảm thiểu:* Cố định Bundle ID `com.khang.filmapp`; tích hợp sẵn màn hình Log bền, nút Xuất Log, Hardware Probe, và chức năng Xuất/Nhập sao lưu `.zip` chuẩn (viết thuần Swift không cần thư viện ngoài) ngay từ GĐ 0.
5. **Độ phân giải thấp khi crop ống kính 50mm (~3MP) và 135mm (~3.5MP) + giới hạn 6GB RAM:**
   - *Giảm thiểu:* GĐ 0 thu DNG gốc từ cả 3 camera vật lý để đánh giá noise/chi tiết thực tế; GĐ 2 dùng gộp nhiều frame (burst merge) và pipeline Metal chia tile (linear FP16+).
6. **Bản `E-7022` (Gold 200) thiếu đồ thị MTF và tất cả phim C-41 thiếu số liệu reciprocity > 1s / DIR / halation:**
   - *Giảm thiểu:* Ghi rõ `confidence: estimated` cho các tham số thiếu, giữ nguyên độ chính xác của tất cả đường cong có trong datasheet, và hoàn thiện hiệu chỉnh thực nghiệm bằng ColorChecker ở GĐ 5.
