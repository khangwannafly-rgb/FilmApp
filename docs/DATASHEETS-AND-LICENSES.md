# Tài liệu Nguồn Datasheet Chính Hãng & Giấy Phép Thư Viện (FilmApp)

Tài liệu này tuân thủ nghiêm ngặt **Mục 9 (Luật cứng)** trong [SPEC.md](SPEC.md), [AGENTS.md](../AGENTS.md) và [docs/spec/6-features.md](spec/6-features.md):
- Mọi tham số cuộn phim đều truy xuất từ datasheet chính hãng/lưu trữ chính hãng; mọi giá trị ước lượng đều gắn nhãn `"confidence": "estimated"`. **Không bịa số liệu phim.**
- Mọi ống kính đều ghi nguồn thông số quang học (`specs_source`); đặc tính render chưa có phép đo phòng thí nghiệm gắn nhãn `"confidence": "estimated"`.
- Báo cáo rõ giấy phép của toàn bộ thư viện, công cụ, profile và âm thanh. **0 dòng code GPL/LGPL.**

---

## 1. Danh mục 43 cuộn phim (37 Datasheet Chính Hãng + 6 Approximate Đã Duyệt)

### Đợt 1 (3 cuộn chuẩn hóa cốt lõi)
| Mã profile | Tên hiển thị | Hãng & Tài liệu | Quy trình | ISO thật / DX | Cân bằng màu | Độ tin cậy đường cong |
|---|---|---|---|---|---|---|
| `kodak_portra_400` | Kodak Portra 400 | Kodak Alaris `E-4050` (Rev. Feb 2016) | C-41 | 400 | 5500K | `datasheet` (vector PDF) |
| `kodak_gold_200` | Kodak Gold 200 | Kodak Alaris `E-7022` (Rev. Feb 2016) | C-41 | 200 | 5500K | `datasheet` (vector PDF) |
| `kodak_trix_400` | Kodak Tri-X 400 | Kodak Alaris `F-4017` (Rev. Feb 2016) | B&W | 400 | 5500K | `datasheet` (vector PDF) |

### Đợt 2 (13 cuộn mở rộng nền tảng)
| Mã profile | Tên hiển thị | Hãng & Tài liệu | Quy trình | ISO thật / DX | Cân bằng màu | Độ tin cậy đường cong |
|---|---|---|---|---|---|---|
| `kodak_portra_160` | Kodak Portra 160 | Kodak Alaris `E-4051` (Rev. Feb 2016) | C-41 | 160 | 5500K | `datasheet` (vector PDF) |
| `kodak_portra_800` | Kodak Portra 800 | Kodak Alaris `E-4040` (Rev. Feb 2016) | C-41 | 800 | 5500K | `datasheet` (vector PDF) |
| `kodak_ektar_100` | Kodak Ektar 100 | Kodak Alaris `E-4046` (Rev. Feb 2016) | C-41 | 100 | 5500K | `datasheet` (vector PDF) |
| `kodak_ultramax_400` | Kodak UltraMax 400 | Kodak Alaris `E-7023` (Rev. Feb 2016) | C-41 | 400 | 5500K | `datasheet` (vector PDF) |
| `fujifilm_400` | Fujifilm 400 (Superia X-TRA 400) | FUJIFILM `AF3-151E` | C-41 | 400 | 5500K | `datasheet` (số hóa lưới PDF) |
| `cinestill_800t` | CineStill 800T (Vision3 500T Base) | Eastman Kodak `H-1-5219` (Mar 2022, bỏ remjet) | C-41 | 500 / EI 800 | 3200K | `datasheet` (gốc 5219) + halation `estimated` |
| `kodak_ektachrome_e100` | Kodak Ektachrome E100 | Kodak Alaris `E-4000` (Rev. Aug 2018) | E-6 | 100 | 5500K | `datasheet` (vector PDF, Status A) |
| `fuji_velvia_50` | Fujichrome Velvia 50 | FUJIFILM `AF3-0221E2` (RVP50) | E-6 | 50 | 5500K | `datasheet` (số hóa lưới PDF, Status A) |
| `fuji_provia_100f` | Fujichrome Provia 100F | FUJIFILM `AF3-036E` (RDP III) | E-6 | 100 | 5500K | `datasheet` (số hóa lưới PDF, Status A) |
| `kodak_tmax_100` | Kodak T-Max 100 | Kodak Alaris `F-4016` (Rev. Oct 2007) | B&W | 100 | 5500K | `datasheet` (số hóa lưới PDF D-76) |
| `kodak_tmax_400` | Kodak T-Max 400 | Kodak Alaris `F-4043` (Rev. Feb 2016) | B&W | 400 | 5500K | `datasheet` (vector PDF D-76) |
| `ilford_hp5_plus` | Ilford HP5 Plus 400 | HARMAN / ILFORD `HP5-Plus` (Nov 2018) | B&W | 400 | 5500K | `datasheet` ($T_a = T_m^{1.31}$) |
| `ilford_delta_3200` | Ilford Delta 3200 Professional | HARMAN / ILFORD `Delta-3200` (Nov 2018) | B&W | 1000 / EI 3200 | 5500K | `datasheet` ($T_a = T_m^{1.33}$) |

### Đợt 3 — Mở rộng Feature Update v6 (21 cuộn mới số hóa từ datasheet PDF chính hãng / lưu trữ)
| Mã profile | Tên hiển thị | Hãng & Tài liệu | Quy trình | ISO thật / DX | Cân bằng màu | Độ tin cậy đường cong |
|---|---|---|---|---|---|---|
| `kodak_vision3_500t` | Kodak Vision3 500T | Eastman Kodak `H-1-5219` (Mar 2022) | **ECN-2** | 500 | 3200K | `datasheet` (số hóa PDF, remjet active) |
| `kodak_vision3_50d` | Kodak Vision3 50D | Eastman Kodak `H-1-5203` / `TI-2657` (Mar 2022) | **ECN-2** | 50 | 5500K | `datasheet` (số hóa PDF, RMS ~4.5) |
| `kodak_vision3_250d` | Kodak Vision3 250D | Eastman Kodak `5207/7207` (`K-1166`, 2025) | **ECN-2** | 250 | 5500K | `datasheet` (số hóa PDF, 10s +1 stop) |
| `kodak_vision3_200t` | Kodak Vision3 200T | Eastman Kodak `H-1-5213` (Mar 2022) | **ECN-2** | 200 | 3200K | `datasheet` (số hóa PDF) |
| `cinestill_50d` | CineStill 50D | Dựa trên Kodak `H-1-5203` (bỏ remjet, C-41) | C-41 | 50 | 5500K | `datasheet` (gốc 5203) + halation `estimated` |
| `kodak_kodachrome_64` | Kodak Kodachrome 64 | Eastman Kodak `E-88` (Jun 2009, lưu trữ) | **K-14** | 64 | 5500K | `datasheet` (**vector PDF**, RMS 10) |
| `kodak_tmax_p3200` | Kodak T-Max P3200 | Kodak Alaris `F-4001` (Rev. Mar 2018) | B&W | 800 / EI 3200 | 5500K | `datasheet` (**vector PDF**, RMS 18) |
| `kodak_pro_image_100` | Kodak Pro Image 100 | Eastman Kodak `E-4L` (Jul 1997, lưu trữ) | C-41 | 100 | 5500K | `datasheet` (**vector PDF**, Gray Card R 1.03–1.23) |
| `fuji_c200` | Fujicolor C200 | FUJIFILM `AF3-0249E` (`17.05-BX`) | C-41 | 200 | 5500K | `datasheet` (số hóa PDF, RMS 4) |
| `fuji_superia_xtra_400` | Fujifilm Superia X-Tra 400 | FUJIFILM `AF3-151E` | C-41 | 400 | 5500K | `datasheet` (số hóa PDF, 4th color layer) |
| `fuji_pro_400h` | Fujicolor Pro 400H | FUJIFILM `AF3-176E` (lưu trữ) | C-41 | 400 | 5500K | `datasheet` (số hóa PDF, RMS 4, 4th cyan layer) |
| `fuji_velvia_100` | Fujichrome Velvia 100 | FUJIFILM `AF3-202E` (RVP100) | E-6 | 100 | 5500K | `datasheet` (số hóa PDF, RMS 8) |
| `fuji_astia_100f` | Fujichrome Astia 100F | FUJIFILM `AF3-149E` (RAP100F, lưu trữ) | E-6 | 100 | 5500K | `datasheet` (số hóa PDF, RMS 7) |
| `fuji_acros_100_ii` | Fujifilm Neopan 100 Acros II | FUJIFILM `AF3-0258E` (`20.02-BX`) | B&W | 100 | 5400K | `datasheet` (số hóa PDF, RMS 7, <120s 0 reciprocity) |
| `ilford_xp2_super` | Ilford XP2 Super 400 | HARMAN / ILFORD `XP2 SUPER` (Nov 2018) | **B&W C-41** | 400 | 5500K | `datasheet` ($T_a = T_m^{1.31}$) |
| `ilford_pan_f_plus_50` | Ilford Pan F Plus 50 | HARMAN / ILFORD `PAN F PLUS` (Dec 2018) | B&W | 50 | 5500K | `datasheet` ($T_a = T_m^{1.33}$) |
| `ilford_fp4_plus` | Ilford FP4 Plus 125 | HARMAN / ILFORD `FP4 PLUS` (Nov 2018) | B&W | 125 | 5500K | `datasheet` ($T_a = T_m^{1.26}$) |
| `ilford_delta_100` | Ilford Delta 100 | HARMAN / ILFORD `DELTA 100` (Nov 2018) | B&W | 100 | 5500K | `datasheet` ($T_a = T_m^{1.26}$) |
| `ilford_delta_400` | Ilford Delta 400 | HARMAN / ILFORD `DELTA 400` (Nov 2018) | B&W | 400 | 5500K | `datasheet` ($T_a = T_m^{1.41}$) |
| `foma_fomapan_100` | Fomapan 100 Classic | FOMA BOHEMIA `FOMAPAN 100` (05/22) | B&W | 100 | 5500K | `datasheet` (RMS 13.5, Schwarzschild 1/10/100s) |
| `foma_fomapan_400` | Fomapan 400 Action | FOMA BOHEMIA `FOMAPAN 400` (04/23) | B&W | 400 | 5500K | `datasheet` (RMS 17.5, Schwarzschild 1/10/100s) |

### Đợt 4 — 6 cuộn gắn nhãn `"approximate": true` (đã được người dùng xác nhận đồng ý)
Các hãng không công bố datasheet đường cong D-log E chính thức cho 6 cuộn sau; toàn bộ đường cong nhạy sáng / phổ / hạt đều gắn rõ `"confidence": "estimated"` và `"approximate": true` (hiện huy hiệu `APPROX` trong app):

| Mã profile | Tên hiển thị | Ghi chú nguồn thực tế & cơ sở ước lượng | Quy trình | ISO thật / DX | Cân bằng màu | Nhãn thẻ |
|---|---|---|---|---|---|---|
| `kodak_colorplus_200` | Kodak ColorPlus 200 | Hộp chính hãng ISO 200 C-41; đường cong ước lượng ấm kiểu Kodacolor | C-41 | 200 | 5500K | `APPROX` (`estimated`) |
| `cinestill_400d` | CineStill 400D | Hộp chính hãng EI 400 C-41 bỏ remjet; đường cong ước lượng hệ cinema daylight + halation đỏ | C-41 | 250 / EI 400 | 5500K | `APPROX` (`estimated`) |
| `agfa_vista_200` | Agfa Vista 200 | Sản phẩm đã ngừng bán ISO 200 C-41; đường cong ước lượng sắc đỏ rực | C-41 | 200 | 5500K | `APPROX` (`estimated`) |
| `harman_phoenix_200` | Harman Phoenix 200 | Dựa theo hướng dẫn HARMAN (đế trong không mặt nạ cam, tương phản gắt, halation mạnh) | C-41 | 125 / EI 200 | 5500K | `APPROX` (`estimated`) |
| `lomography_cn_400` | Lomography Color Negative 400 | Hộp chính hãng ISO 400 C-41; đường cong ước lượng bão hòa rực | C-41 | 400 | 5500K | `APPROX` (`estimated`) |
| `lomochrome_purple` | LomoChrome Purple | Hộp chính hãng XR 100–400 C-41; đảo phổ 33 bước sóng ước lượng biến lá xanh thành tím | C-41 | 400 | 5500K | `APPROX` (`estimated`) |

---

## 2. Danh mục 24 Ống kính Data-Driven (`lenses/*.json`) & Nguồn Thông Số

- Toàn bộ 22 ống kính SLR (`Nikon` 4, `Canon` 3, `Zeiss` 5, `Leica R` 2, `Pentax` 1, `Minolta` 1, `Olympus` 1, `Soviet` 2, `Toys` 3) và 2 ống kính Point-and-Shoot (`pns_fixed_35.json`, `pns_zoom_38_90.json`) được định nghĩa hoàn toàn trong `lenses/*.json`.
- **Nguồn thông số cơ học** (tiêu cự, dải khẩu, khoảng lấy nét gần nhất, số lá khẩu): trích dẫn công khai từ tài liệu chính hãng/lưu trữ ống kính (`Nikon Imaging / MIR`, `Canon Camera Museum`, `Zeiss Contax C/Y datasheets`, `Leica R lens datasheets`, `Pentax Forums / Asahi Optical`, `Minolta SR / Rokkor files`, `Olympus OM Zuiko`, `KMZ Zenit / LZOS`, `Holga/Lomo/pinhole optical geometry`) trong trường `specs_source` của từng file JSON.
- **Đặc tính quang học mô phỏng** (`distortion_k1/k2`, `vignette_strength`, `chromatic_aberration`, `flare_strength`, `bokeh_swirl/softness`, `edge_softness`): gắn rõ `"confidence": "estimated"` trong từng file JSON.
- **Tên hiển thị**: chỉ dùng chữ thuần trong JSON (`display_name`) để người dùng tự đổi tên nếu muốn; **0 logo hay hình vẽ sao chép từ hãng**.

---

## 2b. Danh mục 8 Kính lọc Quang học Data-Driven (`filters/*.json`) & Nguồn Đường cong Truyền qua Phổ

| ID | Mã | Công dụng | Hệ số lọc TTL | Confidence | Nguồn tham chiếu |
|---|---|---|---|---|---|
| `nd_09_3stop` | `ND8` | Giảm sáng trung tính 3 stop ($D = 0.90$) | −3.0 EV | `official` | Định luật Beer-Lambert chính xác $T(\lambda) = 10^{-0.90} = 0.12589$ (380–700nm) |
| `wratten_85b` | `85B` | Chuyển Daylight 5500K → Tungsten 3200K (+131 mired) | −0.67 EV | `estimated` | Kodak Publication B-3 (Wratten 85B, factor 2/3 stop) + tỷ số bức xạ Planck $B(3200\text{K})/B(5500\text{K})$ |
| `wratten_80a` | `80A` | Chuyển Tungsten 3200K → Daylight 5500K (−131 mired) | −2.0 EV | `estimated` | Kodak Publication B-3 (Wratten 80A, factor 2 stop) + tỷ số bức xạ Planck $B(5500\text{K})/B(3200\text{K})$ |
| `wratten_81a` | `81A` | Làm ấm nhẹ (+18 mired) | −0.33 EV | `estimated` | Kodak Publication B-3 (Wratten 81A, factor 1/3 stop) + tỷ số Planck $B(5000\text{K})/B(5500\text{K})$ |
| `wratten_8_yellow` | `#8 Y` | Lọc tương phản B&W vàng (K2, cắt ~488nm) | −1.0 EV | `estimated` | Kodak Publication B-3 (Wratten #8 / K2, hệ số ánh sáng ngày 2×) |
| `wratten_21_orange` | `#21 O` | Lọc tương phản B&W cam (cắt ~556nm) | −2.0 EV | `estimated` | Kodak Publication B-3 (Wratten #21, hệ số ánh sáng ngày 4×) |
| `wratten_25_red` | `#25 R` | Lọc tương phản B&W đỏ kịch tính (A, cắt ~600nm) | −3.0 EV | `estimated` | Kodak Publication B-3 (Wratten #25 / A, hệ số ánh sáng ngày 8×) |
| `wratten_11_green` | `#11 G` | Lọc B&W xanh lá X1 (đỉnh ~525nm) | −2.0 EV | `estimated` | Kodak Publication B-3 (Wratten #11 / X1, hệ số ánh sáng ngày 4×) |

- **Nguyên tắc vật lý (Luật cứng #2):** Không dùng LUT giả; đường cong $T(\lambda)$ 33 băng tần được nhân trực tiếp vào tích phân độ nhạy phổ phim $S_c(\lambda)\cdot T(\lambda)\cdot I(\lambda)\cdot b_p(\lambda)$ đồng bộ Python + Swift/Metal, đồng thời suy hao quang thông bước Stage 4 trước halation và bù đo sáng TTL thật.

---

## 3. Giấy phép Thư viện, Công cụ & Tài nguyên Âm thanh

### Ứng dụng iOS (`ios/FilmApp/`)
- **100% khung Apple SDK gốc (Apple SDK License):** `SwiftUI`, `UIKit`, `AVFoundation`, `MediaPlayer`, `QuartzCore`, `CoreImage`, `Metal`, `CoreMotion`, `CoreHaptics`, `Photos`, `UserNotifications`, `UniformTypeIdentifiers`, `simd`. **Không phụ thuộc bất kỳ gói CocoaPods hay Swift Package bên thứ ba nào.**
- **Âm thanh cơ khí (`Core/MechanicalAudioHaptics.swift`):** **100% tự tổng hợp PCM bằng toán học** (gồm màn trập, gương lật, cần lên phim, vòng khẩu/tốc/nét, tiếng khóa ngàm bayonet tháo/lắp ống kính `.lensReleaseClick` / `.lensTwistMount`, tiếng vặn ren kính lọc `.filterThreadScrew` và nhịp cân bằng thước thủy `.horizonLevelSnap`), không sao chép âm thanh bản quyền hãng.
- **Box art thẻ phim (`Views/ModernCameraComponents.swift`):** 100% đồ họa hình học SwiftUI nguyên bản, không dùng hình/logo hộp phim có bản quyền.
- **Lưu trữ & ZIP (`Core/StorageManager.swift`):** Tự viết hoàn toàn bằng Swift (PKZIP Store mode + IEEE 802.3 CRC-32), 0 thư viện ngoài.
- **TIFF 16-bit (`Engine/MetalFilmEngine.swift`):** Tự viết bộ mã hóa TIFF 16-bit RGB không nén chuẩn TIFF 6.0.
- **CIEDE2000 (`Engine/ColorCheckerCalibrator.swift`):** Tự cài đặt theo Sharma, Wu & Dalal (2005).

### Engine Tham Chiếu Python & Build CI (chỉ chạy trên Windows / GitHub Actions)
- **XcodeGen** (MIT License) — sinh `.xcodeproj` tự động trên GitHub Actions, không nhúng vào binary iOS.
- **NumPy** (BSD-3-Clause), **SciPy** (BSD-3-Clause), **Pillow** (MIT-CMU / HPND), **rawpy** (MIT wrapper cho LibRaw, chỉ chạy offline trên Windows, KHÔNG liên kết vào iOS).
- **Xác nhận tuân thủ Luật cứng #3:** Dự án **KHÔNG chứa hay sao chép bất kỳ mã nguồn GPL/GPLv3 nào**.
