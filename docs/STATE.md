# FilmApp — Trạng thái dự án (STATE)

Cập nhật lần cuối: 2026-12-25 (Hoàn tất Mục 1 Modern UI, Mục 2 22+2 Ống kính Data-driven, Mục 3 Free Zoom, và Mục 4 37 cuộn phim có datasheet PDF chính hãng + quy trình ECN-2 / K-14 / B&W C-41)

---

## 1. Tài liệu đặc tả hiện hành

- [AGENTS.md](../AGENTS.md) — Luật cứng và nguyên tắc bắt buộc.
- [docs/SPEC.md](SPEC.md) — Đặc tả nền tảng (GĐ 0 → GĐ 5).
- [docs/spec/6-features.md](spec/6-features.md) — Bản cập nhật tính năng (ghi đè đặc tả cũ ở các điểm khác biệt).
- [docs/DATASHEETS-AND-LICENSES.md](DATASHEETS-AND-LICENSES.md) — Toàn bộ nguồn datasheet phim, nguồn thông số 22+2 ống kính và giấy phép thư viện/âm thanh.
- `docs/spec/2-film.md` — **Chưa có trong repo**; áp dụng nguyên tắc số liệu phim từ `docs/SPEC.md` + `AGENTS.md` + `docs/spec/6-features.md`.

---

## 2. Trạng thái kiểm chứng trung thực (Windows vs macOS CI vs iPhone 13 Pro)

| Hạng mục | Windows (Python / Static) | macOS CI (`macos-15`) | iPhone 13 Pro thật |
|---|---|---|---|
| Kiểm tra tĩnh (`scripts/verify_phase0.py`) | **PASS** (37 phim JSON + Swift Codable, 24 ống kính JSON, 30 trường Metal↔Swift, 161/161 khóa `vi == en`, 0 TODO/stub/GPL/virtual cam) | **Chưa chạy lần cập nhật này** | — |
| Unit tests Python (`unittest discover`) | **PASS 20/20** (`test_engine_phase1`, `test_batch2_films`, `test_features_v6`) | **Chưa chạy lần cập nhật này** | — |
| **Phim Đợt 1** (`Portra 400`, `Gold 200`, `Tri-X 400`) | **PASS** (gray card ±0.10, −3..+5 stop, hạt 36×24mm, ISO ×2 = −1 stop, WB cố định, golden 45 ca) | **Chưa nghiệm thu trên iOS** | **Chưa nghiệm thu trên máy thật** |
| Biên dịch Swift/Metal + XCTest + `.ipa` | Không có Xcode trên Windows | **Chưa chạy sau commit mới** | **Chưa cài thử trên iPhone 13 Pro** |

---

## 3. Hiện trạng mã nguồn theo 4 mục của `docs/spec/6-features.md`

### Mục 1 — Modern UI (Hoàn tất code theo Mockup B)
- Full-screen viewfinder quang học tự nhiên (`.resizeAspectFill`), **tuyệt đối không phủ màu phim lên khung ngắm**.
- Kính mờ `.modernGlass`, chữ số lớn rõ (`monospacedDigit`), 1 màu nhấn duy nhất (`#F59E0B`), lò xo mượt 120Hz.
- Thanh dial cử chỉ mỏng (`SlimHorizontalGestureDial`, `SlimVerticalGestureDial`) cho Khẩu, Tốc, Nét, Zoom có vạch detent, âm thanh cơ khí tự tổng hợp & CoreHaptics.
- Carousel thẻ vuốt ngang cho chọn ống kính & chọn phim.

### Mục 2 — Data-driven Lenses (Hoàn tất 22/22 SLR + 2 PnS = 24 file `lenses/*.json`)
- Kiến trúc hoàn toàn data-driven: 1 file JSON / ống kính trong `lenses/`, thêm ống mới không cần sửa code; `project.yml` đã đóng gói thư mục `lenses/`.
- Toàn bộ 22 ống SLR trải 9 hãng (`Nikon` 4, `Canon` 3, `Zeiss` 5, `Leica R` 2, `Pentax` 1, `Minolta` 1, `Olympus` 1, `Soviet` 2, `Toys` 3) + `pns_fixed_35.json` + `pns_zoom_38_90.json`. Tên hiển thị chỉ dạng chữ nằm trong JSON (0 logo/artwork sao chép), có trích dẫn `specs_source` và gắn nhãn `"confidence": "estimated"` cho đặc tính quang học chưa có đo lab.
- Quang học nâng cấp đồng bộ giữa Python (`engine/optics.py`) và Metal (`FilmPipelineShaders.metal`, 30 trường SIMD4): méo fisheye/k1+k2, quang sai màu ngang (CA), flare/veiling glare vùng sáng gắt, bokeh xoáy (Helios/Jupiter), soft-focus glow, viền mềm ống nhựa, nhiễu xạ + suy giảm $\cos^4\theta$ lỗ kim pinhole.
- Đổi ống kính có nút mở ngàm bayonet → xoay tháo → khóa lắp (animation + âm thanh `.lensReleaseClick` / `.lensTwistMount`), nhóm theo hãng, **tuyệt đối không ảnh hưởng cuộn phim đang lắp**.
- Chọn camera vật lý theo tiêu cự: `<26mm` Ultra-Wide 13mm, `26–76mm` Wide 26mm, `77mm+` Tele 77mm (chỉ RAW từ camera vật lý, cấm virtual multi-cam); cảnh báo `<3MP` tự động khi crop vượt ngưỡng.

### Mục 3 — Free Zoom (Hoàn tất SLR `EF 28–135mm` & PnS `38–90mm`)
- SLR: `Canon EF 28-135mm f/3.5-5.6` zoom liên tục bằng dial dọc (nút chuyển `NÉT ↔ ZOOM`) hoặc chụm 2 ngón (pinch), khẩu tối đa nội suy liên tục `f/3.5–5.6`.
- Point-and-Shoot: thay zoom nhảy 4 bậc bằng zoom liên tục `38–90mm` (`f/3.8–8.0`), điều khiển bằng dial dọc hoặc chụm 2 ngón.
- Chuyển camera vật lý Wide (`<77mm`) ↔ Tele (`≥77mm`) kèm bù zoom FOV và hiệu ứng làm mờ ngắn che điểm chuyển để tránh giật hình trên khung ngắm (cần kiểm chứng thực tế trên iPhone 13 Pro).

### Mục 4 — Films (37/43 cuộn đã số hóa từ datasheet PDF chính hãng; 6 cuộn chờ duyệt `"approximate"`)
- Đã bổ sung đầy đủ quy trình hóa học mới đồng bộ Python + Metal:
  - **`ECN-2`** (đường cong in 2383 cinema & DI scan, remjet giữ halation cực thấp).
  - **`K-14`** (Kodachrome 64 slide quy đổi Status A → E.N.D. trung tính + độ tương phản chiếu K-14).
  - **`B&W C-41` (`bw_c41`)** cho `Ilford XP2 Super 400`.
- Đã cập nhật bộ lọc Film Picker theo **Hãng / Loại (`C-41`, `ECN-2`, `E-6`, `K-14`, `B&W`, `B&W C-41`) / ISO**, thẻ có ISO, loại, 24/36 kiểu, mô tả ngắn song ngữ, box art hình học nguyên bản và nhãn `APPROX` sẵn sàng.
- **37 cuộn phim đã có trong `films/` (100% số hóa từ PDF datasheet chính hãng/lưu trữ, 0 bịa số liệu):**
  - 16 cuộn nền tảng (Đợt 1 & Đợt 2): `Portra 400`, `Gold 200`, `Tri-X 400`, `Portra 160`, `Portra 800`, `Ektar 100`, `UltraMax 400`, `Fujifilm 400`, `CineStill 800T`, `Ektachrome E100`, `Velvia 50`, `Provia 100F`, `T-Max 100`, `T-Max 400`, `HP5 Plus`, `Delta 3200`.
  - **21 cuộn mới số hóa (5 đợt, đã xuất 6 ảnh lưới so sánh 4 cuộn trên cùng 1 ảnh mẫu tại `captures/comparisons/`):**
    - Đợt 1 (`round1_processes_contrast.jpg`): `Kodak Vision3 500T` (`H-1-5219`), `Kodak Kodachrome 64` (`E-88` vector PDF), `Ilford XP2 Super 400` (`Nov 2018`), `Fujicolor Pro 400H` (`AF3-176E`).
    - Đợt 2 (`round2_extremes.jpg`): `Kodak Vision3 50D` (`H-1-5203`), `Kodak T-Max P3200` (`F-4001` vector PDF), `Fujichrome Velvia 100` (`AF3-202E`), `Fomapan 100 Classic` (`FOMA 05/22`).
    - Đợt 3 (`round3_daylight_portraits.jpg`): `Kodak Vision3 250D` (`5207/7207`), `Fujichrome Astia 100F` (`AF3-149E`), `Ilford Pan F Plus 50` (`Dec 2018`), `Fujifilm Superia X-Tra 400` (`AF3-151E`).
    - Đợt 4 (`round4_tungsten_halation_bw.jpg`): `Kodak Vision3 200T` (`H-1-5213`), `CineStill 50D` (`H-1-5203` bỏ remjet), `Ilford FP4 Plus 125` (`Nov 2018`), `Fomapan 400 Action` (`FOMA 04/23`).
    - Đợt 5 (`round5_finegrain_classics.jpg` & `round5b_ilford_family.jpg`): `Kodak Pro Image 100` (`E-4L` vector PDF), `Fujicolor C200` (`AF3-0249E`), `Fujifilm Neopan 100 Acros II` (`AF3-0258E`), `Ilford Delta 100` (`Nov 2018`), `Ilford Delta 400` (`Nov 2018`).
- **6 cuộn CHƯA TẠO do hãng KHÔNG công bố datasheet đường cong D-log E chính thức (dừng lại chờ người dùng duyệt gắn nhãn `"approximate"` theo Luật cứng #1):**
  1. `Kodak ColorPlus 200`
  2. `CineStill 400D`
  3. `Agfa Vista 200`
  4. `Harman Phoenix 200`
  5. `Lomography Color Negative 400`
  6. `LomoChrome Purple`
