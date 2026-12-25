# PROMPT: App giả lập máy ảnh film SLR và Point-and-Shoot

## 0. Cấu hình
- NỀN TẢNG: iOS native (Swift, SwiftUI, AVFoundation, Metal). Không dùng framework đa nền tảng.
- THIẾT BỊ: iPhone 13 Pro, 6GB RAM, màn hình 120Hz. Ba camera 12MP: siêu rộng 13mm f/1.8, chính 26mm f/1.5, tele 77mm f/2.8. Có LiDAR và ProRAW.
- MÁY PHÁT TRIỂN: Windows. Tôi KHÔNG có Mac.
- Ngôn ngữ app: tiếng Việt và tiếng Anh. Chạy hoàn toàn offline, không tài khoản, không quảng cáo.

## 1. Vai trò và mục tiêu
Bạn là kỹ sư camera và xử lý ảnh cấp cao. Hãy xây một app mang lại trải nghiệm dùng máy film 35mm thật: thao tác cơ khí, giới hạn, sai lầm và cách phim phản ứng với ánh sáng. Đây không phải app filter.

Trả lời và viết tài liệu cho tôi bằng tiếng Việt.

## 2. Cách làm việc
1. Dùng Planning mode. Trước khi viết code, đưa ra Implementation Plan và Task List, hỏi tôi những gì còn thiếu, rồi chờ tôi duyệt.
2. Tạo `AGENTS.md` ở gốc project, chép nguyên mục 9 (Luật cứng) vào đó.
3. Lưu prompt này thành `docs/SPEC.md` và đối chiếu với nó sau mỗi giai đoạn.
4. Làm từng giai đoạn theo mục 11. Hết mỗi giai đoạn: chạy test, commit, viết Walkthrough, nêu rõ cái gì đã test trên máy thật, cái gì chưa. Rồi dừng chờ tôi.
5. Tôi test trên iPhone 13 Pro thật. Mỗi giai đoạn đưa tôi một checklist test ngắn.

## 2A. Build và cài đặt từ Windows
- Đường chính: viết code trên Windows → push GitHub → GitHub Actions (macOS runner) build IPA chưa ký → tôi tải về → ký và cài bằng Sideloadly.
- Khai báo project bằng XcodeGen (`project.yml`). Không bước nào được yêu cầu mở Xcode bằng tay.
- Không đưa Apple ID hay mật khẩu vào repo hoặc CI.
- Tiết kiệm phút build: workflow chỉ chạy khi tôi bấm (`workflow_dispatch`), có cache. Gom sửa lỗi rồi mới build. Kiểm tra lại hạn mức miễn phí hiện tại và báo tôi.
- Không có debugger của Xcode: app phải có màn hình log, nút xuất log, thông báo lỗi rõ ràng.
- Dùng Apple ID miễn phí thì app hết hạn sau 7 ngày. Giữ nguyên bundle ID để cài đè không mất cuộn phim, và làm chức năng xuất, nhập bản sao lưu.
- Tùy chọn: thử xtool trên WSL để build tại máy. Chỉ chuyển sang nếu build được cả shader Metal và cài chạy được.
- Viết `docs/SETUP-WINDOWS.md` hướng dẫn tôi từng bước, cho người chưa làm iOS bao giờ.

## 3. Nguyên tắc "giống thật"
- Khung ngắm KHÔNG hiển thị màu phim. Người chụp thấy cảnh tự nhiên như nhìn qua kính.
- Chụp xong KHÔNG xem lại được. Ảnh chỉ xuất hiện sau khi tráng.
- Chưa lên phim thì không chụp được. Hết cuộn thì không chụp được.
- Đã lắp cuộn nào thì chụp đến hết hoặc tua về. Mở nắp lưng khi chưa tua sẽ làm cháy các kiểu trên đoạn phim đang lộ.
- Thiếu sáng, dư sáng, mất nét, rung tay, quên mở nắp ống kính (SLR), lắp phim trượt: giữ nguyên hậu quả, không tự sửa ảnh.
- Trạng thái cuộn phim được lưu bền. Tắt app, sập app hay khởi động lại máy đều không mất và không chụp lại được kiểu cũ.

## 4. Máy SLR 35mm (chỉnh tay)
**Khung ngắm:** kính mờ, vòng lấy nét split-image và microprism, độ phủ khoảng 95%, kim hoặc đèn đo sáng, tối đen chớp nhoáng khi gương lật.

**Điều khiển** (mỗi cái có khấc, âm thanh và haptic riêng):
- Vòng khẩu trên ống kính: f/1.4 đến f/22 (tùy ống)
- Núm tốc độ: B, 1s đến 1/1000s, đánh dấu tốc độ ăn đèn 1/60s
- Núm ISO/ASA và núm bù sáng ±2 EV, bước 1/3
- Vòng lấy nét tay, có thang khoảng cách và thang vùng nét
- Cần lên phim (vuốt đủ hành trình mới được), bộ đếm kiểu
- Nút chụp hai nấc, khóa nút chụp, hẹn giờ 10s, dây bấm mềm cho chế độ B
- Nút xem trước vùng nét (DOF preview): khung ngắm tối đi và vùng nét sâu thêm theo khẩu
- Lẫy chụp chồng (multiple exposure)
- Nút nhả phim, tay quay tua về (cử chỉ xoay tròn), chốt nắp lưng
- Đèn flash gắn hot shoe có guide number, thời gian hồi đèn

**Chế độ:** M và A (ưu tiên khẩu).

**Ống kính thay được:** 28mm f/2.8, 35mm f/2, 50mm f/1.4, 85mm f/1.8, 135mm f/2.8. Mỗi ống có góc nhìn, méo hình, tối góc, hình bokeh theo số lá khẩu và flare riêng. 28, 35, 50mm crop từ camera chính (35mm còn khoảng 6MP, 50mm khoảng 3MP, nên gộp nhiều frame); 85mm (khoảng 9MP) và 135mm (khoảng 3,5MP) crop từ camera tele. Dùng đúng camera vật lý, không để iOS tự chuyển.

## 5. Máy Point-and-Shoot
Hai thân máy: (a) 35mm f/2.8 cố định, (b) zoom khẩu nhỏ theo nấc 38, 50, 80, 90mm (38 và 50 từ camera chính, 80 và 90 từ tele; tránh đoạn 60–76mm chỉ còn 1–2MP).
- Khung ngắm quang học có khung sáng, bị lệch thị sai (parallax) khi chụp gần
- Trượt nắp ống kính để bật máy
- Nút chụp hai nấc: nấc 1 khóa AF và AE, đèn xanh báo nét, đèn cam báo flash đang nạp
- AF theo vùng, có thể bắt nhầm nền; gần hơn khoảng lấy nét tối thiểu thì ảnh mờ
- Đo sáng tự động theo program line, có giới hạn khẩu và tốc độ như máy thật
- Đọc mã DX tự chỉnh ISO
- Flash: Auto, chống mắt đỏ, luôn bật, tắt, chụp đêm (slow sync); flash yếu dần theo khoảng cách
- Motor tự nạp phim, tự lên phim, tự tua về khi hết cuộn
- Date back in ngày màu cam kiểu 7 đoạn lên phim, chọn định dạng hoặc tắt
- Hẹn giờ, chế độ panorama che khung

## 6. Cuộn phim
**Đợt 1 (làm thật kỹ):** Kodak Portra 400, Kodak Gold 200, Kodak Tri-X 400.
**Đợt 2 (chỉ sau khi đợt 1 qua nghiệm thu):** Portra 160, Portra 800, Ektar 100, UltraMax 400, Fujifilm 400, CineStill 800T (dựa trên dữ liệu Vision3 500T, không có lớp chống halation), Ektachrome E100, Velvia 50, Provia 100F, T-Max 100, T-Max 400, Ilford HP5 Plus, Delta 3200 (ISO thật khoảng 1000, thiết kế để đẩy lên 3200).

Mỗi cuộn là một file profile JSON, gồm:
- ISO thật, cân bằng màu (daylight 5500K hoặc tungsten 3200K), quy trình (C-41, E-6, B&W), số kiểu 24 hoặc 36
- Đường cong đặc trưng (characteristic curve) từng lớp
- Độ nhạy phổ, mật độ phổ thuốc nhuộm, màu nền phim (mặt nạ cam)
- Độ hạt (RMS granularity hoặc Print Grain Index, hai thang này không quy đổi trực tiếp), MTF
- Reciprocity failure, halation, phản ứng khi push/pull
- Với MỖI tham số: `source` (link datasheet chính hãng, trang, hình) và `confidence` (`datasheet`, `measured`, `estimated`)

Số hóa đường cong từ datasheet chính hãng. Tên hiển thị tách khỏi mã profile để đổi tên được.

## 7. Pipeline ảnh
**Thu ảnh:** ưu tiên Bayer RAW từ từng camera vật lý, tránh ảnh đã qua computational photography (HDR, làm nét, khử nhiễu). Thu tối hơn số đo một chút để giữ highlight; cảnh tương phản cao thì chụp bracket và gộp. Flash dùng đèn thật của điện thoại, hiệu chỉnh màu cho giống flash xenon. Không dùng ProRAW làm mặc định vì đã qua xử lý; GĐ 0 so sánh ProRAW với bracket Bayer RAW ở cảnh tương phản cao rồi báo tôi. Dùng khoảng cách LiDAR để mô phỏng vòng split-image và AF của máy PnS.

**Phơi sáng ảo (bắt buộc đúng):**
```
EV100_canh = log2(N_dt² / t_dt) − log2(ISO_dt / 100)
delta_stop = EV100_canh + log2(ISO_phim / 100) − log2(N² / t)
```
`N_dt, t_dt, ISO_dt` là thông số mà máy đo của điện thoại cho là đúng sáng (nếu thu thấp hơn số đo k stop để giữ highlight thì nhân giá trị RAW với 2^k trước); `N, t` là khẩu và tốc trên máy ảo. `delta_stop > 0` là dư sáng. `ISO_phim` là độ nhạy thật của cuộn đang lắp. Núm ISO trên máy CHỈ ảnh hưởng máy đo sáng, đúng như máy thật.

**Thứ tự xử lý** (linear, float 16-bit trở lên, bằng Metal/GPU; xử lý theo tile để không tràn RAM):
1. Giải mosaic, đưa về linear scene-referred
2. Cân bằng trắng cố định theo phim. KHÔNG auto white balance
3. Quang học: méo, tối góc, bloom, flare, độ sâu trường ảnh (dùng LiDAR cho cảnh gần nếu GĐ 0 cho thấy lấy được; ngoài tầm LiDAR hoặc camera tele thì ước lượng bằng model Core ML, ví dụ Depth Anything V2 Small, kiểm tra giấy phép), nhòe chuyển động (nhiều frame + gyroscope khi tốc chậm)
4. Áp `delta_stop` và reciprocity; chụp chồng thì cộng các lần phơi ở bước này
5. Phản xạ halation trong miền phơi sáng
6. Spectral upsampling, phơi từng lớp nhũ tương, đường cong đặc trưng, tương tác giữa các lớp (DIR couplers)
7. Hạt film trong miền density, phụ thuộc density và từng lớp. Kích thước hạt tính theo khung 36×24mm, không theo pixel
8. Đầu ra: in giấy (đường cong giấy) hoặc scan (2 cấu hình scanner: ấm và lạnh). Phim slide không qua bước in. B&W chọn được độ tương phản giấy

Không làm hạt, light leak hay bụi xước bằng ảnh overlay. Light leak và bụi xước mặc định tắt, chỉ xuất hiện khi có nguyên nhân (mở nắp lưng) hoặc tôi bật.

## 8. Lab và kho ảnh
- Tua về xong mới gửi lab được. Chọn: tráng chuẩn, push +1/+2, pull −1, cross-process
- Thời gian chờ chỉnh được: "như thật" (vài giờ, có thông báo) hoặc "nhanh" (1 phút)
- Nhận về: dải âm bản, contact sheet, ảnh scan JPEG và TIFF 16-bit, xuất sang thư viện ảnh
- Kho cuộn phim kèm sổ ghi: ống kính, khẩu, tốc, giờ chụp từng kiểu (xem được sau khi tráng)
- Giữ file RAW gốc trong app để tráng lại khi engine được cải thiện

## 9. Luật cứng (chép vào AGENTS.md)
- KHÔNG bịa số liệu phim. Không tìm hoặc không đọc được datasheet thì dừng lại hỏi tôi. Giá trị ước lượng phải gắn nhãn `estimated`.
- KHÔNG dùng LUT chỉnh bằng mắt rồi gọi là mô phỏng phim.
- KHÔNG chép code GPL (ví dụ spektrafilm, GPLv3) nếu tôi chưa đồng ý mở mã nguồn app. Trước khi dùng bất kỳ thư viện, profile, âm thanh nào, báo cho tôi giấy phép của nó.
- KHÔNG để nút giả, stub hay TODO mà báo là xong. KHÔNG nói "chạy được" khi chưa chạy.
- Âm thanh phải tự thu hoặc có giấy phép dùng được. Thiết kế thân máy phải là bản gốc, không sao chép logo hay kiểu dáng hãng.
- Không gửi ảnh ra khỏi điện thoại.

## 10. Nghiệm thu
- Gray card 18% phơi đúng cho density khớp datasheet trong ±0.1
- Quét phơi sáng từ −3 đến +5 stop: negative giữ highlight tốt, slide cháy sớm, đúng theo đường cong của từng phim
- Ảnh chụp ống 28mm và 50mm (số pixel khác nhau) có hạt cùng kích thước so với khung phim
- Engine Metal cho kết quả khớp bản chuẩn Python, kiểm tra bằng màn hình self-test trên iPhone
- Đẩy núm ISO lên gấp đôi rồi chụp theo máy đo thì ảnh thiếu đúng 1 stop
- Chế độ hiệu chỉnh: tôi nạp ảnh RAW điện thoại và bản scan phim thật chụp cùng cảnh có ColorChecker; app fit tham số và báo ΔE2000 trước và sau
- Một cuộn 36 kiểu đi trọn quy trình: lắp, chụp, tua, tráng, xuất; tắt app giữa chừng không mất dữ liệu
- Khung ngắm mượt 60fps; ghi rõ thời gian tráng mỗi kiểu đo trên máy thật

## 11. Lộ trình
- **GĐ 0:** chứng minh đường build. Một app thử chạy được trên iPhone 13 Pro của tôi, chụp Bayer RAW từ cả ba camera và xuất file DNG ra app Tệp. Thử xem có lấy được depth LiDAR cùng lúc với RAW không. Đồng thời tìm datasheet cho đợt 1, lập kế hoạch, liệt kê rủi ro
- **GĐ 1:** viết engine phim bản chuẩn bằng Python, chạy ngay trên Windows với các file DNG từ GĐ 0, kèm test. Chưa làm giao diện
- **GĐ 2:** chuyển engine sang Metal, so với bản chuẩn; thu ảnh + máy SLR
- **GĐ 3:** máy Point-and-Shoot
- **GĐ 4:** lab, kho ảnh
- **GĐ 5:** phim đợt 2, chế độ hiệu chỉnh, hoàn thiện âm thanh và haptic

**Bắt đầu:** chỉ làm GĐ 0. Ngoài app thử, chưa viết code app.
