# AGENTS.md — Quy tắc bắt buộc cho dự án FilmApp

Tài liệu này áp dụng cho mọi agent và lập trình viên tham gia dự án. Mọi thay đổi đều phải đối chiếu với [docs/SPEC.md](docs/SPEC.md) sau mỗi giai đoạn.

## Luật cứng (chép nguyên văn từ Mục 9 của SPEC)

- KHÔNG bịa số liệu phim. Không tìm hoặc không đọc được datasheet thì dừng lại hỏi tôi. Giá trị ước lượng phải gắn nhãn `estimated`.
- KHÔNG dùng LUT chỉnh bằng mắt rồi gọi là mô phỏng phim.
- KHÔNG chép code GPL (ví dụ spektrafilm, GPLv3) nếu tôi chưa đồng ý mở mã nguồn app. Trước khi dùng bất kỳ thư viện, profile, âm thanh nào, báo cho tôi giấy phép của nó.
- KHÔNG để nút giả, stub hay TODO mà báo là xong. KHÔNG nói "chạy được" khi chưa chạy.
- Âm thanh phải tự thu hoặc có giấy phép dùng được. Thiết kế thân máy phải là bản gốc, không sao chép logo hay kiểu dáng hãng.
- Không gửi ảnh ra khỏi điện thoại.

## Nguyên tắc làm việc bổ sung từ SPEC

1. Trả lời và viết tài liệu bằng **tiếng Việt**.
2. Không đưa Apple ID, mật khẩu, Team ID hay chứng chỉ ký vào repo hoặc GitHub Actions CI.
3. Khai báo project iOS bằng XcodeGen (`project.yml`), không bước nào được yêu cầu mở Xcode bằng tay.
4. Làm từng giai đoạn theo đúng lộ trình (Mục 11 trong `docs/SPEC.md`). Hết mỗi giai đoạn: chạy test, commit, viết Walkthrough nêu rõ cái gì đã test trên máy thật, cái gì chưa, kèm checklist test ngắn trên iPhone 13 Pro thật, rồi dừng chờ duyệt.
