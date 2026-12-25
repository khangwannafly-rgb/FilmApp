# FilmApp — Trạng thái dự án (STATE)

Cập nhật lần cuối: 2026-12-25 (Hoàn tất Bước 2 — Modern UI Mockup B)

---

## 1. Tài liệu đặc tả hiện hành

- [AGENTS.md](../AGENTS.md) — Luật cứng và nguyên tắc bắt buộc.
- [docs/SPEC.md](SPEC.md) — Đặc tả nền tảng (GĐ 0 → GĐ 5).
- [docs/spec/6-features.md](spec/6-features.md) — Bản cập nhật tính năng (ghi đè đặc tả cũ ở các điểm khác biệt).
- `docs/spec/2-film.md` — **Chưa có trong repo**; hiện áp dụng quy tắc số liệu phim của `docs/SPEC.md` + `AGENTS.md` + `docs/spec/6-features.md`.

---

## 2. Trạng thái nghiệm thu nền tảng & Đợt 1

| Hạng mục | Windows (Python / Static) | macOS CI (`macos-15`) | iPhone 13 Pro thật |
|---|---|---|---|
| GĐ 0–5 + tối ưu `de5c951` | PASS (`verify_phase0.py` + 15/15 unittest) | **Chưa chạy / chưa xác nhận** | **Chưa chạy / chưa xác nhận** |
| **Phim Đợt 1** (`Portra 400`, `Gold 200`, `Tri-X 400`) | **PASS** (gray card ±0.10, −3..+5 stop, hạt 36×24mm, ISO ×2 = −1 stop, WB cố định, golden 45 ca) | **Chưa nghiệm thu** | **Chưa nghiệm thu** |
| Metal GPU Self-Test (45 ca) | Golden vectors đã xuất (`tests/golden_reference_phase1.json`) | **Chưa chạy XCTest Simulator** | **Chưa chạy trên chip A15** |

---

## 3. Hiện trạng mã nguồn theo 4 mục của `docs/spec/6-features.md`

### Mục 1 — Modern UI
- **Trạng thái:** Đã hoàn tất code **Bước 2** theo **Mockup B (*Tactile Dual-Axis*)**, màu nhấn duy nhất `#F59E0B` (đã kiểm tra tĩnh & unit test trên Windows; **chưa kiểm chứng biên dịch Xcode/iPhone 13 Pro thật**).
- **Đã có:**
  - `ios/FilmApp/Views/ModernCameraComponents.swift`: hệ kính mờ `.modernGlass`, `SlimHorizontalGestureDial`, `SlimVerticalGestureDial` (detent ticks + âm thanh + CoreHaptics + lò xo 120Hz), `LensCarouselOverlay`, `FilmCarouselOverlay` (lọc Hãng/Loại/ISO + artwork hình học nguyên bản).
  - `ios/FilmApp/Camera/CameraPreviewView.swift`: thêm `videoGravity` hỗ trợ full-screen `.resizeAspectFill`.
  - `ios/FilmApp/Views/SLRCameraView.swift` & `PointAndShootView.swift`: khung ngắm toàn màn hình quang học tự nhiên (không phủ màu phim), thanh dial dọc Nét/Zoom cạnh phải, 2 thanh dial ngang Khẩu/Tốc ở đáy, carousel vuốt ngang ống kính & phim.

### Mục 2 — Data-driven Lenses (0/22 ống kính theo danh sách mới)
- **Trạng thái:** Chưa bắt đầu (chờ xong Modern UI).
- **Hiện có:** 5 ống SLR generic + 1 ống PnS 35mm + 4 bậc PnS zoom đang hard-code trong `FilmProfileLoader.swift` & `engine/optics.py`. Chưa có `lenses/*.json`, chưa có CA / flare trong Metal / bokeh theo lá khẩu / fisheye / toy / pinhole, chưa nối camera `<26mm` Ultra-Wide trong `AnalogCaptureController`, chưa cảnh báo `<3MP`, chưa có animation + âm thanh tháo/lắp ống kính.

### Mục 3 — Free Zoom
- **Trạng thái:** Chưa bắt đầu.
- **Hiện có:** SLR chưa hỗ trợ ống zoom biến thiên khẩu (`EF 28-135 f/3.5-5.6`); PnS đang dùng zoom nhảy 4 bậc (`38/50/80/90mm`); đổi camera vật lý Wide ↔ Tele tại mốc `77mm` hiện còn khựng ~200–350ms.

### Mục 4 — Films (16 cuộn hiện có trong `films/`, thiếu 26 cuộn theo danh sách mới)
- **Trạng thái:** Chưa bắt đầu đợt mở rộng mới (Đợt 1 chưa nghiệm thu trên phần cứng iPhone 13 Pro).
- **Hiện có (16 cuộn):**
  - Đợt 1 (3): `kodak_portra_400`, `kodak_gold_200`, `kodak_trix_400`
  - Đã có khớp danh sách mới (12): `kodak_portra_160`, `kodak_portra_800`, `kodak_ektar_100`, `kodak_ultramax_400`, `kodak_ektachrome_e100`, `kodak_tmax_100`, `kodak_tmax_400`, `cinestill_800t`, `fuji_velvia_50`, `fuji_provia_100f`, `ilford_hp5_plus`, `ilford_delta_3200`
  - Khác danh sách mới (1): `fujifilm_400`
- **Còn thiếu (26 cuộn + quy trình mới):** `ECN-2`, `K-14`, tách `film_type` cho `XP2 Super` (B&W trong C-41), đảo phổ `LomoChrome Purple`, siêu dữ liệu thẻ phim (`brand`, `film_type`, `short_description`, `approximate`, original box art), bộ lọc `brand + type + ISO`, và công cụ render so sánh 4 cuộn/đợt trên cùng 1 ảnh mẫu.

---

## 4. Lộ trình thực hiện từng bước (1 bước / lượt duyệt)

- [x] **Bước 1:** Khởi tạo `docs/STATE.md` + Trình bày **2 bản Mockup cho Mục 1 (Modern UI)** → Người dùng đã chọn **Mockup B (*Tactile Dual-Axis*)**.
- [x] **Bước 2:** Code **Modern UI theo Mockup B** (full-screen viewfinder, translucent panels, 1 màu nhấn `#F59E0B`, slim gesture dials dọc/ngang 120Hz có detent + sound + haptics, swipeable card carousels cho lens & film, giữ tuyệt đối không phủ màu phim lên viewfinder) + checklist test. *(Đã kiểm tra tĩnh trên Windows; chờ test trên macOS CI & iPhone 13 Pro thật.)*
- [ ] **Bước 3:** Kiến trúc **Data-driven Lenses (`lenses/*.json`)** + nâng cấp quang học (CA, flare, bokeh, fisheye/toy/pinhole, camera `<26 / 26–76 / 77+`, cảnh báo `<3MP`, animation + âm thanh tháo/lắp ống) + **Đợt ống kính 1 (5 ống khác hãng)**.
- [ ] **Bước 4–7:** Các đợt ống kính tiếp theo (5 ống/đợt) + **Mục 3 Free Zoom** (SLR `EF 28-135` & PnS `38–90mm` liên tục, chuyển Wide ↔ Tele mốc 77mm mượt không nhảy khung hình).
- [ ] **Bước 8+:** Nâng cấp engine quy trình `ECN-2`, `K-14`, `B&W C-41 (XP2)` + schema thẻ phim & bộ lọc + **Đợt phim 4 cuộn/lần** kèm ảnh render so sánh trên cùng 1 ảnh mẫu.
