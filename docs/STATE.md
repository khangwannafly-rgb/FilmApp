# FilmApp — Trạng thái dự án (STATE)

Cập nhật lần cuối: 2026-12-26 (Hoàn tất Nâng cấp v7: 8 Kính lọc quang học 33 băng tần, Công cụ khung ngắm SLR chuyên sâu, Đồng bộ Modern Dark UI 3 tab + Lab & Lightbox 2.0, Quản lý Kho phim & Sổ tay nâng cao)

---

## 1. Tài liệu đặc tả hiện hành

- [AGENTS.md](../AGENTS.md) — Luật cứng và nguyên tắc bắt buộc.
- [docs/SPEC.md](SPEC.md) — Đặc tả nền tảng (GĐ 0 → GĐ 5).
- [docs/spec/6-features.md](spec/6-features.md) — Bản cập nhật tính năng v6 (ghi đè đặc tả cũ ở các điểm khác biệt).
- [docs/DATASHEETS-AND-LICENSES.md](DATASHEETS-AND-LICENSES.md) — Toàn bộ nguồn datasheet phim, nguồn thông số 22+2 ống kính, 8 kính lọc quang học và giấy phép thư viện/âm thanh.
- `docs/spec/2-film.md` — **Chưa có trong repo**; áp dụng nguyên tắc số liệu phim từ `docs/SPEC.md` + `AGENTS.md` + `docs/spec/6-features.md`.

---

## 2. Trạng thái kiểm chứng trung thực (Windows vs macOS CI vs iPhone 13 Pro)

| Hạng mục | Windows (Python / Static) | macOS CI (`macos-15`) | iPhone 13 Pro thật |
|---|---|---|---|
| Kiểm tra tĩnh (`scripts/verify_phase0.py`) | **PASS** (43 phim JSON + Swift Codable, 24 ống kính JSON, 8 kính lọc JSON 33 băng tần, 30 trường Metal↔Swift, 204/204 khóa `vi == en`, 0 TODO/stub/GPL/virtual cam) | **PASS** (Run `51905727362`, `de4f21c`) | — |
| Unit tests Python (`unittest discover`) | **PASS 26/26** (`test_engine_phase1`, `test_batch2_films`, `test_features_v6`, `test_v7_optical_filters`) | — | — |
| **Phim Đợt 1** (`Portra 400`, `Gold 200`, `Tri-X 400`) | **PASS** (gray card ±0.10, −3..+5 stop, hạt 36×24mm, ISO ×2 = −1 stop, WB cố định, golden 45 ca) | **PASS** (XCTest Simulator Run `51905727362`) | **Chưa nghiệm thu trên máy thật** |
| Biên dịch Swift/Metal + XCTest + `.ipa` | Không có Xcode trên Windows | **PASS** (Run `51905727362`: XCTest xanh + xuất `FilmApp-unsigned.ipa`) | **Chưa cài thử trên iPhone 13 Pro** |

---

## 3. Hiện trạng mã nguồn theo các bản nâng cấp

### Feature Update v6 — Nền tảng Modern UI, 24 Ống kính, Free Zoom & 43 Cuộn phim
- **Modern UI (Mockup B — Tactile Dual-Axis):** Full-screen viewfinder quang học (`.resizeAspectFill`, tuyệt đối không phủ màu phim), kính mờ `.modernGlass`, chữ số lớn `monospacedDigit`, 1 màu nhấn duy nhất `#F59E0B`, lò xo mượt 120Hz, dial cử chỉ mỏng (Khẩu/Tốc/Nét/Zoom), carousel vuốt ngang cho Ống kính & Phim.
- **24 Ống kính Data-driven (`lenses/*.json`):** 22 SLR (9 hãng) + 2 PnS; quang học đồng bộ Python/Metal (méo fisheye/k1+k2, CA, flare, bokeh xoáy, soft-focus, nhựa, pinhole); tháo/lắp ngàm bayonet không ảnh hưởng phim; định tuyến camera RAW vật lý `<26 / 26–76 / 77+` & cảnh báo `<3MP`.
- **Free Zoom:** SLR `Canon EF 28–135mm` & PnS `38–90mm` liên tục bằng dial/pinch, chuyển Wide↔Tele `77mm` không giật FOV.
- **43 Cuộn phim (`films/*.json`):** 37 datasheet PDF chính hãng/lưu trữ + 6 cuộn `approximate` đã được người dùng duyệt (`Kodak ColorPlus 200`, `CineStill 400D`, `Agfa Vista 200`, `Harman Phoenix 200`, `Lomography CN 400`, `LomoChrome Purple`); hỗ trợ đầy đủ `C-41`, `ECN-2`, `E-6`, `K-14`, `B&W`, `B&W C-41`.

### Feature & UI Upgrade v7 (Mới hoàn tất trên Windows, chờ build CI macOS & test iPhone 13 Pro)
1. **Bộ 8 Kính lọc quang học vật lý 33 băng tần (`filters/*.json` + Python + Swift/Metal):**
   - Data-driven (1 JSON / kính lọc, đóng gói sẵn trong `project.yml` & CI): `ND 0.9` (3 stop trung tính, `official`), `85B` (Daylight→Tungsten cho Vision3 500T/200T/CineStill 800T), `80A` (Tungsten→Daylight), `81A` (Warming), `#8 Yellow`, `#21 Orange`, `#25 Red`, `#11 Green` (`estimated` theo Kodak Publication B-3).
   - Tích hợp thuần vật lý vào ma trận phổ 33 bước sóng `S_c(λ)·T(λ)·I(λ)·b_p(λ)` đồng bộ Python + Metal, suy hao quang thông trước Stage 5 Halation, tự bù đo sáng TTL trên SLR, **không phủ màu giả lên khung ngắm**; carousel chọn kính lọc + âm thanh vặn ren `.filterThreadScrew`.
   - Ảnh đối chiếu vật lý: `captures/comparisons/v7_optical_filters.jpg`.
2. **Công cụ quang học & cầm máy SLR (`SLRCameraView`, `AnalogCaptureController`, `HardwareVolumeShutter`):**
   - **Thước thủy cân bằng điện tử** (`CoreMotion` gravity 24Hz chỉ chạy khi bật, khóa sáng `#F59E0B` + rung `.horizonLevelSnap` tại `±1.2°`).
   - **Lưới bố cục kính mờ (Focusing Screen Grid):** chu kỳ `OFF` / `3×3` / `CROSS` / `PHI` (tỷ lệ vàng).
   - **Thước DOF & Khoảng siêu nét (`OpticalDOFMath`):** tính từ công thức quang học 35mm ($c = 0.030\text{ mm}$, $H = f^2 / (N\cdot c) + f$) kèm nút chạm nhanh **`HYP`** đưa vòng nét tới điểm siêu nét.
   - **Đo sáng đa chế độ:** Trung bình ưu tiên tâm (`CW`) / Đo sáng điểm (`SPOT`) / Khóa phơi sáng cứng **`AE-L`**.
   - **Bấm chụp bằng nút tăng/giảm âm lượng iPhone** (`HardwareVolumeShutterListener` dùng `AVAudioSession.outputVolume` KVO + `MPVolumeView` ẩn, tự giải phóng khi rời màn hình chụp; dùng chung cho cả SLR và PnS, bật/tắt được trong Cài đặt).
   - **Trợ lý bù Reciprocity Failure cho Bulb / phơi sáng lâu:** giải ngược chính xác từ thông số `reciprocity` trong JSON từng cuộn phim (`FilmProfile.reciprocityCorrectedSeconds`), hiện gợi ý thời gian bù trực tiếp + tiếng bíp báo đạt thời gian khi bấm Bulb.
3. **Đồng bộ Modern Dark UI toàn app (3 tab) + Lab & Lightbox 2.0 (`FilmApp.swift`, `LabAndVaultView.swift`, `CalibrationAndSelfTestView.swift`, `DiagnosticsView.swift`):**
   - Rút gọn thanh TabBar chính xuống **3 tab tối kính mờ** (`SLR` | `Point & Shoot` | `Lab & Kho phim`); đưa `Self-Test & Hiệu chuẩn` và `Cài đặt & Chẩn đoán` vào 2 nút gọn trên thanh tiêu đề của Lab.
   - Đồng bộ nền obsidian `#08080A`, thẻ `.modernGlass`, màu nhấn `#F59E0B` xuyên suốt Lab, Lab Order, Re-Develop, Self-Test & Chẩn đoán.
   - **Lightbox 2.0:** vuốt ngang mượt 120Hz giữa các ảnh (`TabView` trang), phóng to 1×–5× + kéo pan mượt (tự tắt drag khi 1× để không cướp cử chỉ vuốt trang), chuyển tức thời **Dương bản ↔ Âm bản (`POS / NEG`)**, **Kính lúp soi hạt 5× (`LoupeInspectableImageView`)** trên cả Lightbox và Bàn sáng âm bản 35mm.
4. **Quản lý Kho phim & Sổ tay nâng cao (`FilmRollStore`, `LabProcessor`, `LabAndVaultView`):**
   - Đặt tên tùy chỉnh & ghi chú cho từng cuộn phim (`customTitle`, `rollNotes`), ghi chú riêng từng kiểu ảnh (`frameNote`), lưu vết kính lọc (`opticalFilterID`) & chế độ đo sáng (`meteringMode`) trong EXIF HUD và Sổ chụp (tương thích ngược 100% với `vault_state.json` cũ).
   - Đánh dấu ★ chọn ảnh đẹp trên Lưới ảnh, Contact Sheet, Sổ chụp và Lightbox; lọc kho phim theo từ khóa / `Màu` / `Slide` / `Đen trắng` / `★ Chọn lọc`; xuất hàng loạt toàn bộ ảnh ★ của cuộn vào thư viện Photos chỉ với 1 chạm; hỗ trợ xóa cuộn phim có xác nhận.
5. **Sửa lỗi XCTest exit code 65 & Trang Web Tải Trực Tiếp (`web/` + GitHub Pages):**
   - Sửa công thức khoảng nét xa trong `OpticalDOFMath.dofRangeM` ($D_{\text{far}} = s(H-f)/(H-s)$, $D_{\text{near}} = s(H-f)/(H+s-2f)$) khiến `testOpticalDOFHyperfocalAndReciprocityInversion` fail với mã thoát 65 trên macOS Simulator CI; cho `HardwareVolumeShutterCoordinator` bỏ qua khởi chạy `AVAudioSession` dưới `XCTestConfigurationFilePath` và in trực tiếp dòng lỗi XCTest ra console CI.
   - Bổ sung trang web cài đặt trực tiếp tối kính mờ trong `web/` (`index.html`, `styles.css`, `app.js`, `manifest.plist` OTA `itms-services://`, `source.json` cho AltStore/SideStore, `config.json`, `icon-512.png`, `icon-57.png`), script đồng bộ `scripts/update_web_release.py`, workflow `.github/workflows/deploy-pages.yml` và tài liệu `docs/INSTALL-WEB.md` (0 chứng chỉ ký hay mật khẩu trong repo).
