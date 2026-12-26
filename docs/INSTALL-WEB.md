# Hướng dẫn Trang Web Tải & Cài Đặt Trực Tiếp (GitHub Pages)

Thư mục `web/` cung cấp trang web cài đặt trực tiếp cho **FilmApp** qua HTTPS miễn phí trên GitHub Pages (`https://khangwannafly-rgb.github.io/FilmApp/`), bao gồm đầy đủ:

1. **Safari OTA (`manifest.plist` + `itms-services://`)** — dành cho bản `.ipa` đã tự ký bằng chứng chỉ **Apple Developer Ad-Hoc** chính chủ của bạn (có đăng ký UDID iPhone 13 Pro).
2. **Nguồn JSON chính thức cho SideStore / AltStore (`source.json`)** — cho phép cài đặt và tự ký bằng **Apple ID miễn phí cá nhân** (SideStore tự gia hạn trực tiếp trên iPhone qua Wi-Fi không cần máy tính).
3. **Liên kết tải `.ipa` trực tiếp** — cho Sideloadly trên Windows.

> **Tuân thủ `AGENTS.md`:** Toàn bộ thư mục `web/` và workflow `deploy-pages.yml` **không chứa bất kỳ Apple ID, mật khẩu, Team ID hay chứng chỉ ký (`.p12` / `.mobileprovision`) nào**.

---

## Bước 1: Bật GitHub Pages (chỉ làm 1 lần)

1. Mở repo trên GitHub → **Settings** → **Pages**.
2. Ở mục **Build and deployment → Source**, chọn **GitHub Actions**.
3. Chạy workflow **Deploy Direct Install Web Page (GitHub Pages)** (hoặc tự động chạy mỗi khi bạn sửa `web/`).
4. Sau khoảng 30 giây, trang web sẽ hoạt động tại:
   `https://khangwannafly-rgb.github.io/FilmApp/`

## Bước 2: Gắn bản `.ipa` phát hành vào trang web

### Trường hợp A — Dùng Apple ID miễn phí (SideStore / AltStore / Sideloadly)
1. Chạy workflow **Build iOS Unsigned IPA (FilmApp)** để nhận `FilmApp-unsigned.ipa`.
2. Trên GitHub → **Releases → Create a new release** (ví dụ tag `v1.0.0`) và tải lên file `FilmApp-unsigned.ipa`.
3. Cập nhật đường dẫn & kích thước thực tế (tùy chọn nếu dùng URL khác `releases/latest/download/FilmApp-unsigned.ipa`):
   ```powershell
   python scripts/update_web_release.py --version 1.0.0 --build 1 --unsigned-url "https://github.com/khangwannafly-rgb/FilmApp/releases/download/v1.0.0/FilmApp-unsigned.ipa" --size 14250112
   ```
4. Mở `https://khangwannafly-rgb.github.io/FilmApp/` trên **Safari iPhone** → bấm **SideStore** hoặc **AltStore** để thêm nguồn `source.json` và cài app.

### Trường hợp B — Cài 1 chạm trực tiếp trên Safari iPhone (`itms-services://`)
1. Ký file `FilmApp-unsigned.ipa` **cục bộ trên máy của bạn** bằng chứng chỉ **Apple Developer Ad-Hoc** chính chủ đã đăng ký UDID iPhone.
2. Tải file `.ipa` đã ký (ví dụ `FilmApp-adhoc-signed.ipa`) lên GitHub Release hoặc máy chủ HTTPS của riêng bạn.
3. Cập nhật đồng bộ `web/config.json` và `web/manifest.plist`:
   ```powershell
   python scripts/update_web_release.py --signed-url "https://github.com/khangwannafly-rgb/FilmApp/releases/download/v1.0.0/FilmApp-adhoc-signed.ipa"
   ```
4. Commit & push → GitHub Pages tự cập nhật → mở trang web trên **Safari iPhone** và bấm nút **Cài đặt trực tiếp trên iPhone (Safari OTA)**.
