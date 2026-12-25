# FilmApp — Trạng thái dự án (STATE)

Cập nhật lần cuối: 2026-12-25 (Hoàn tất đủ 4 mục Feature Update v6: Modern UI Mockup B, 22+2 Ống kính Data-driven, Free Zoom, và đủ 43 cuộn phim gồm 37 datasheet PDF chính hãng + 6 cuộn `approximate` đã duyệt)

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
| Kiểm tra tĩnh (`scripts/verify_phase0.py`) | **PASS** (43 phim JSON + Swift Codable, 24 ống kính JSON, 30 trường Metal↔Swift, 161/161 khóa `vi == en`, 0 TODO/stub/GPL/virtual cam) | Đang kích hoạt CI | — |
| Unit tests Python (`unittest discover`) | **PASS 21/21** (`test_engine_phase1`, `test_batch2_films`, `test_features_v6`) | Đang kích hoạt CI | — |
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

### Mục 4 — Films (Hoàn tất đủ 43/43 cuộn: 37 datasheet PDF chính hãng + 6 cuộn `approximate` đã duyệt)
- Đã bổ sung đầy đủ quy trình hóa học mới đồng bộ Python + Metal:
  - **`ECN-2`** (đường cong in 2383 cinema & DI scan, remjet giữ halation cực thấp).
  - **`K-14`** (Kodachrome 64 slide quy đổi Status A → E.N.D. trung tính + độ tương phản chiếu K-14).
  - **`B&W C-41` (`bw_c41`)** cho `Ilford XP2 Super 400`.
- Đã cập nhật bộ lọc Film Picker theo **Hãng / Loại (`C-41`, `ECN-2`, `E-6`, `K-14`, `B&W`, `B&W C-41`) / ISO**, thẻ có ISO, loại, 24/36 kiểu, mô tả ngắn song ngữ, box art hình học nguyên bản và huy hiệu **`APPROX`** trên 6 cuộn ước lượng.
- **37 cuộn có datasheet PDF chính hãng/lưu trữ (`approximate: false`):** 16 cuộn nền tảng + 21 cuộn mới số hóa (Đợt 1–5, 6 ảnh so sánh tại `captures/comparisons/round1..round5b`).
- **6 cuộn không có datasheet D-log E chính thức — đã được người dùng duyệt gắn nhãn `"approximate": true` (`confidence: "estimated"`):**
  - Đợt 6a (`captures/comparisons/round6_approx_color.jpg`): `Kodak ColorPlus 200`, `CineStill 400D`, `Agfa Vista 200`, `Lomography Color Negative 400`.
  - Đợt 6b (`captures/comparisons/round6b_approx_creative.jpg`): `Harman Phoenix 200` (không mặt nạ cam, tương phản gắt, halation đỏ mạnh), `LomoChrome Purple` (đảo phổ 33 bước sóng thuần vật lý biến tán lá xanh thành tím mộng mơ mà không dùng LUT giả hay sửa code).
