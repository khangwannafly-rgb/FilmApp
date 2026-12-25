# Tài liệu Nguồn Datasheet Chính Hãng & Giấy Phép Thư Viện (FilmApp)

Tài liệu này tuân thủ nghiêm ngặt **Mục 9 (Luật cứng)** trong [SPEC.md](SPEC.md) và [AGENTS.md](../AGENTS.md):
- Mọi tham số cuộn phim đều truy xuất từ datasheet chính hãng; mọi giá trị ước lượng đều gắn nhãn `"confidence": "estimated"`.
- Báo cáo rõ giấy phép của toàn bộ thư viện, công cụ, profile và âm thanh. **0 dòng code GPL/LGPL**.

---

## 1. Danh mục 16 cuộn phim & Nguồn Datasheet Chính Hãng

### Đợt 1 (3 cuộn chuẩn hóa cốt lõi)
| Mã profile | Tên hiển thị | Hãng & Tài liệu | Quy trình | ISO thật / DX | Cân bằng màu | Độ tin cậy đường cong |
|---|---|---|---|---|---|---|
| `kodak_portra_400` | Kodak Portra 400 | Kodak Alaris `E-4050` (Rev. Feb 2016) | C-41 | 400 | 5500K | `datasheet` (vector PDF) |
| `kodak_gold_200` | Kodak Gold 200 | Kodak Alaris `E-7022` (Rev. Feb 2016) | C-41 | 200 | 5500K | `datasheet` (vector PDF) |
| `kodak_trix_400` | Kodak Tri-X 400 | Kodak Alaris `F-4017` (Rev. Feb 2016) | B&W | 400 | 5500K | `datasheet` (vector PDF) |

### Đợt 2 (13 cuộn mở rộng sau khi Đợt 1 qua nghiệm thu)
| Mã profile | Tên hiển thị | Hãng & Tài liệu | Quy trình | ISO thật / DX | Cân bằng màu | Độ tin cậy đường cong |
|---|---|---|---|---|---|---|
| `kodak_portra_160` | Kodak Portra 160 | Kodak Alaris `E-4051` (Rev. Feb 2016) | C-41 | 160 | 5500K | `datasheet` (vector PDF) |
| `kodak_portra_800` | Kodak Portra 800 | Kodak Alaris `E-4040` (Rev. Feb 2016) | C-41 | 800 | 5500K | `datasheet` (vector PDF, có cả Push 1/2) |
| `kodak_ektar_100` | Kodak Ektar 100 | Kodak Alaris `E-4046` (Rev. Feb 2016) | C-41 | 100 | 5500K | `datasheet` (vector PDF) |
| `kodak_ultramax_400` | Kodak UltraMax 400 | Kodak Alaris `E-7023` (Rev. Feb 2016) | C-41 | 400 | 5500K | `datasheet` (vector PDF) |
| `fujifilm_400` | Fujifilm 400 (Superia X-TRA 400) | FUJIFILM `AF3-151E` (Superia X-TRA 400 [CH]) | C-41 | 400 | 5500K | `datasheet` (số hóa lưới PDF) |
| `cinestill_800t` | CineStill 800T (Vision3 500T Base) | Eastman Kodak `H-1-5219` (Mar 2022, bỏ remjet) | C-41 | 500 / EI 800 | 3200K | `datasheet` (gốc 5219) + halation `estimated` |
| `kodak_ektachrome_e100` | Kodak Ektachrome E100 | Kodak Alaris `E-4000` (Rev. Aug 2018) | E-6 | 100 | 5500K | `datasheet` (vector PDF, Status A) |
| `fuji_velvia_50` | Fujichrome Velvia 50 | FUJIFILM `AF3-0221E2` (RVP50) | E-6 | 50 | 5500K | `datasheet` (số hóa lưới PDF, Status A) |
| `fuji_provia_100f` | Fujichrome Provia 100F | FUJIFILM `AF3-036E` (RDP III) | E-6 | 100 | 5500K | `datasheet` (số hóa lưới PDF, Status A) |
| `kodak_tmax_100` | Kodak T-Max 100 | Kodak Alaris `F-4016` (Rev. Oct 2007) | B&W | 100 | 5500K | `datasheet` (số hóa lưới PDF D-76) |
| `kodak_tmax_400` | Kodak T-Max 400 | Kodak Alaris `F-4043` (Rev. Feb 2016) | B&W | 400 | 5500K | `datasheet` (vector PDF D-76) |
| `ilford_hp5_plus` | Ilford HP5 Plus 400 | HARMAN / ILFORD `HP5-Plus_201811.pdf` (Nov 2018) | B&W | 400 | 5500K | `datasheet` ($T_a = T_m^{1.31}$) |
| `ilford_delta_3200` | Ilford Delta 3200 Professional | HARMAN / ILFORD `Delta-3200_201811.pdf` (Nov 2018) | B&W | 1000 / EI 3200 | 5500K | `datasheet` ($T_a = T_m^{1.33}$, 4 đường DD-X) |

> [!NOTE]
> Các tham số không công bố dạng số trong datasheet (như cường độ halation, ma trận ức chế chéo DIR couplers, kích thước cụm hạt `grain_clump_um` quy đổi sang không gian mật độ 36×24mm, MTF của Gold 200 / UltraMax 400 / HP5 Plus / Delta 3200) đều ghi rõ `"confidence": "estimated"` cùng lý do trong từng file JSON tại thư mục `films/`.

---

## 2. Giấy phép Thư viện, Công cụ & Tài nguyên Âm thanh

### Ứng dụng iOS (`ios/FilmApp/`)
- **100% khung Apple SDK gốc (Apple SDK License):** `SwiftUI`, `UIKit`, `AVFoundation`, `CoreImage`, `Metal`, `CoreMotion`, `CoreHaptics`, `Photos`, `UserNotifications`, `UniformTypeIdentifiers`, `simd`. **Không phụ thuộc bất kỳ gói CocoaPods hay Swift Package bên thứ ba nào.**
- **Âm thanh cơ khí (`Core/MechanicalAudioHaptics.swift`):** **100% tự tổng hợp PCM bằng toán học** (procedural synthesis ngay trên iPhone, không sao chép hay tải file âm thanh bản quyền của bất kỳ hãng máy ảnh nào). Toàn quyền sở hữu bởi dự án FilmApp.
- **Lưu trữ & ZIP (`Core/StorageManager.swift`):** Tự viết hoàn toàn bằng Swift (PKZIP Store mode + IEEE 802.3 CRC-32), 0 thư viện ngoài.
- **TIFF 16-bit (`Engine/MetalFilmEngine.swift`):** Tự viết bộ mã hóa TIFF 16-bit RGB không nén theo chuẩn TIFF 6.0, 0 thư viện ngoài.
- **CIEDE2000 (`Engine/ColorCheckerCalibrator.swift`):** Tự cài đặt theo công thức chuẩn học thuật Sharma, Wu & Dalal (2005), 0 thư viện ngoài.

### Engine Tham Chiếu Python & Build CI (chỉ dùng trên Windows / GitHub Actions)
- **XcodeGen** (MIT License) — chỉ dùng lúc sinh `.xcodeproj` trên GitHub Actions, không nhúng vào binary iOS.
- **NumPy** (BSD-3-Clause License) — toán học ma trận trên Windows.
- **SciPy** (BSD-3-Clause License) — nội suy PCHIP, lọc Gaussian và tối ưu least-squares trên Windows.
- **Pillow** (MIT-CMU / HPND License) — đọc/ghi JPEG kiểm thử trên Windows.
- **rawpy** (MIT License, wrap LibRaw CDDL-1.0/LGPL-2.1) — chỉ dùng chạy script thử nghiệm offline trên máy tính Windows của bạn, **KHÔNG liên kết vào ứng dụng iOS** (iOS dùng `CIRAWFilter` gốc của Apple).
- **Xác nhận tuân thủ Luật cứng #3:** Dự án **KHÔNG chứa hay sao chép bất kỳ mã nguồn GPL/GPLv3 nào** (không dùng `spektrafilm` hay bất kỳ repo GPL nào).
