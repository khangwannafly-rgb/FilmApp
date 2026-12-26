(() => {
  const I18N = {
    vi: {
      subtitle: "Máy ảnh phim 35mm SLR & Point-and-Shoot vật lý trên Metal GPU",
      cta_ota_title: "Cài đặt trực tiếp trên iPhone (Safari OTA)",
      cta_ota_sub_ready: "itms-services:// • Bản Ad-Hoc đã ký sẵn sàng cài 1 chạm",
      cta_ota_sub_missing: "Chưa gắn link .ipa đã tự ký Ad-Hoc — dùng SideStore/AltStore bên dưới hoặc cập nhật config.json",
      cta_sidestore_sub: "Tự ký miễn phí không cần PC",
      cta_altstore_sub: "Thêm nguồn JSON chính chủ",
      cta_ipa_title: "Tải file .IPA",
      cta_ipa_sub: "Cài bằng Sideloadly trên Windows",
      cta_copy_source: "Sao chép link nguồn",
      stat_films: "Cuộn phim 35mm",
      stat_lenses: "Ống kính quang học",
      stat_filters: "Kính lọc 33 băng tần",
      stat_offline: "Offline & Riêng tư",
      endpoints_title: "Liên kết cài đặt trực tiếp",
      endpoints_desc: "Mở trang này bằng Safari trên iPhone 13 Pro hoặc sao chép nhanh đường dẫn chuẩn bên dưới.",
      copy: "Sao chép",
      open: "Mở",
      guide_title: "Hướng dẫn cài đặt trên iPhone 13 Pro",
      guide_1_title: "Cách 1: SideStore / AltStore (Apple ID miễn phí — khuyến nghị)",
      guide_2_title: "Cách 2: Sideloadly trên Windows (Apple ID miễn phí)",
      guide_3_title: "Cách 3: Cài 1 chạm trực tiếp từ Safari (OTA itms-services://)",
      footer_privacy: "100% xử lý offline trên thiết bị • Không gửi ảnh ra ngoài • Không lưu chứng chỉ ký trong repo",
      env_ios_safari: "Đang mở trên Safari iPhone — sẵn sàng cài OTA (nếu đã có .ipa ký Ad-Hoc) hoặc mở 1 chạm qua SideStore / AltStore.",
      env_ios_other: "Bạn đang mở trong trình duyệt phụ trên iOS. Hãy bấm Chia sẻ → Mở bằng Safari để dùng liên kết cài đặt trực tiếp.",
      env_desktop: "Bạn đang mở trên máy tính. Hãy mở URL trang này bằng Safari trên iPhone, hoặc tải .ipa về cài qua Sideloadly.",
      ota_ready_note: "Trạng thái OTA: Đã cấu hình link .ipa ký Ad-Hoc. Bấm nút màu hổ phách phía trên trong Safari iPhone để cài ngay.",
      ota_missing_note: "Trạng thái OTA: Repo hiện chỉ phát hành FilmApp-unsigned.ipa (an toàn, không chứa chứng chỉ). Để cài miễn phí bằng Apple ID của bạn, hãy dùng nút SideStore / AltStore hoặc tải .IPA cho Sideloadly. Khi có .ipa đã tự ký Ad-Hoc, chạy scripts/update_web_release.py --signed-url <URL> để kích hoạt cài 1 chạm Safari OTA.",
      copied: "Đã sao chép vào bộ nhớ tạm!",
      ota_not_configured_toast: "Chưa gắn link .ipa đã tự ký Ad-Hoc trong web/config.json — hãy dùng SideStore/AltStore hoặc Sideloadly."
    },
    en: {
      subtitle: "Physical 35mm SLR & Point-and-Shoot Film Simulator on Metal GPU",
      cta_ota_title: "Direct Install on iPhone (Safari OTA)",
      cta_ota_sub_ready: "itms-services:// • Ad-Hoc signed build ready for 1-tap install",
      cta_ota_sub_missing: "No Ad-Hoc signed .ipa URL set yet — use SideStore/AltStore below or update config.json",
      cta_sidestore_sub: "Free self-sign, no PC needed",
      cta_altstore_sub: "Add official JSON source",
      cta_ipa_title: "Download .IPA",
      cta_ipa_sub: "Install via Sideloadly on Windows",
      cta_copy_source: "Copy Source URL",
      stat_films: "35mm Film Stocks",
      stat_lenses: "Optical Lenses",
      stat_filters: "33-Band Filters",
      stat_offline: "Offline & Private",
      endpoints_title: "Direct Install Endpoints",
      endpoints_desc: "Open this page in iPhone Safari or copy the verified manifest / source URLs below.",
      copy: "Copy",
      open: "Open",
      guide_title: "iPhone 13 Pro Install Guide",
      guide_1_title: "Method 1: SideStore / AltStore (Free Apple ID — Recommended)",
      guide_2_title: "Method 2: Sideloadly on Windows (Free Apple ID)",
      guide_3_title: "Method 3: 1-Tap Safari OTA (itms-services:// with Ad-Hoc signed IPA)",
      footer_privacy: "100% offline on-device processing • Photos never leave your iPhone • Zero signing secrets in repo",
      env_ios_safari: "Running in iPhone Safari — ready for Safari OTA (with Ad-Hoc signed .ipa) or 1-tap SideStore / AltStore source install.",
      env_ios_other: "Opened inside a non-Safari iOS browser. Tap Share → Open in Safari to trigger direct iOS install links.",
      env_desktop: "Viewing on desktop. Open this URL in iPhone Safari, or download the .ipa to install locally with Sideloadly.",
      ota_ready_note: "OTA Status: Ad-Hoc signed .ipa URL is configured. Tap the amber install button in iPhone Safari to install directly.",
      ota_missing_note: "OTA Status: This repo intentionally builds FilmApp-unsigned.ipa (zero certificates stored). Use SideStore / AltStore or Sideloadly with your own free Apple ID, or run scripts/update_web_release.py --signed-url <URL> after signing your own Ad-Hoc build.",
      copied: "Copied to clipboard!",
      ota_not_configured_toast: "No Ad-Hoc signed .ipa URL configured yet — use SideStore/AltStore or Sideloadly."
    }
  };

  let lang = (navigator.language || "vi").toLowerCase().startsWith("en") ? "en" : "vi";
  let cfg = null;

  const $ = (id) => document.getElementById(id);

  function showToast(msg) {
    const t = $("toast");
    if (!t) return;
    t.textContent = msg;
    t.classList.add("show");
    clearTimeout(showToast._timer);
    showToast._timer = setTimeout(() => t.classList.remove("show"), 2600);
  }

  async function copyText(text) {
    try {
      await navigator.clipboard.writeText(text);
      showToast(I18N[lang].copied);
    } catch {
      const ta = document.createElement("textarea");
      ta.value = text;
      document.body.appendChild(ta);
      ta.select();
      document.execCommand("copy");
      ta.remove();
      showToast(I18N[lang].copied);
    }
  }

  function detectPlatform() {
    const ua = navigator.userAgent || "";
    const isIOS = /iPhone|iPad|iPod/i.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);
    const isSafari = isIOS && /Safari/i.test(ua) && !/CriOS|FxiOS|EdgiOS|OPiOS|FBAN|FBAV|Line/i.test(ua);
    return { isIOS, isSafari };
  }

  function formatBytes(bytes) {
    if (!bytes || bytes <= 0) return "";
    return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  }

  function resolveBaseUrl(config) {
    if (window.location.protocol === "https:" && window.location.host) {
      const dir = window.location.pathname.replace(/\/[^/]*$/, "");
      return `${window.location.origin}${dir}`.replace(/\/$/, "");
    }
    return (config.baseUrl || "https://khangwannafly-rgb.github.io/FilmApp").replace(/\/$/, "");
  }

  function applyUI() {
    if (!cfg) return;
    const dict = I18N[lang];
    document.documentElement.lang = lang;
    $("langToggle").textContent = lang === "vi" ? "EN" : "VI";

    document.querySelectorAll("[data-i18n]").forEach((el) => {
      const key = el.getAttribute("data-i18n");
      if (dict[key]) el.textContent = dict[key];
    });

    const baseUrl = resolveBaseUrl(cfg);
    const manifestUrl = `${baseUrl}/manifest.plist`;
    const sourceUrl = `${baseUrl}/source.json`;
    const hasSignedOta = Boolean(cfg.signedAdHocIpaUrl && cfg.signedAdHocIpaUrl.startsWith("https://"));

    $("appName").textContent = cfg.appName || "FilmApp";
    $("versionBadge").textContent = `v${cfg.version || "1.0.0"} (${cfg.build || "1"})`;
    $("bundleIdChip").textContent = cfg.bundleId || "com.khang.filmapp";
    $("iosChip").textContent = `iOS ${cfg.minOSVersion || "16.0"}+`;
    $("dateChip").textContent = cfg.releaseDate || "";
    $("repoLink").href = cfg.repoUrl || "https://github.com/khangwannafly-rgb/FilmApp";
    $("openActionsBtn").href = cfg.actionsUrl || "https://github.com/khangwannafly-rgb/FilmApp/actions/workflows/build-ios.yml";
    $("actionsUrlText").textContent = cfg.actionsUrl || "";
    $("manifestUrlText").textContent = manifestUrl;
    $("sourceUrlText").textContent = sourceUrl;

    if (cfg.highlights) {
      $("statFilms").textContent = String(cfg.highlights.films || 43);
      $("statLenses").textContent = String(cfg.highlights.lenses || 24);
      $("statFilters").textContent = String(cfg.highlights.filters || 8);
    }

    const otaBtn = $("otaInstallBtn");
    const otaSub = $("otaSublabel");
    const otaStatus = $("otaStatusNote");
    if (hasSignedOta) {
      otaBtn.href = `itms-services://?action=download-manifest&url=${encodeURIComponent(manifestUrl)}`;
      otaBtn.classList.remove("is-unconfigured");
      otaSub.textContent = dict.cta_ota_sub_ready;
      otaStatus.textContent = dict.ota_ready_note;
    } else {
      otaBtn.href = "#ota-setup";
      otaBtn.classList.add("is-unconfigured");
      otaSub.textContent = dict.cta_ota_sub_missing;
      otaStatus.textContent = dict.ota_missing_note;
    }

    $("sidestoreBtn").href = `sidestore://source?url=${encodeURIComponent(sourceUrl)}`;
    $("altstoreBtn").href = `altstore://source?url=${encodeURIComponent(sourceUrl)}`;

    const ipaLink = cfg.signedAdHocIpaUrl || cfg.unsignedIpaUrl || cfg.releasesUrl;
    $("ipaDownloadBtn").href = ipaLink;
    const sizeStr = formatBytes(cfg.ipaSizeBytes);
    $("ipaSizeLabel").textContent = sizeStr ? `${dict.cta_ipa_sub} • ${sizeStr}` : dict.cta_ipa_sub;

    const { isIOS, isSafari } = detectPlatform();
    const env = $("envBanner");
    env.classList.toggle("highlight", isIOS && !isSafari);
    if (isSafari) env.textContent = dict.env_ios_safari;
    else if (isIOS) env.textContent = dict.env_ios_other;
    else env.textContent = dict.env_desktop;
  }

  async function init() {
    try {
      const res = await fetch("./config.json", { cache: "no-store" });
      cfg = await res.json();
    } catch {
      cfg = {
        appName: "FilmApp",
        bundleId: "com.khang.filmapp",
        version: "1.0.0",
        build: "1",
        minOSVersion: "16.0",
        baseUrl: "https://khangwannafly-rgb.github.io/FilmApp",
        repoUrl: "https://github.com/khangwannafly-rgb/FilmApp",
        actionsUrl: "https://github.com/khangwannafly-rgb/FilmApp/actions/workflows/build-ios.yml",
        releasesUrl: "https://github.com/khangwannafly-rgb/FilmApp/releases",
        unsignedIpaUrl: "https://github.com/khangwannafly-rgb/FilmApp/releases/latest/download/FilmApp-unsigned.ipa",
        signedAdHocIpaUrl: ""
      };
    }

    applyUI();

    $("langToggle").addEventListener("click", () => {
      lang = lang === "vi" ? "en" : "vi";
      applyUI();
    });

    $("otaInstallBtn").addEventListener("click", (e) => {
      const hasSignedOta = Boolean(cfg.signedAdHocIpaUrl && cfg.signedAdHocIpaUrl.startsWith("https://"));
      if (!hasSignedOta) {
        e.preventDefault();
        showToast(I18N[lang].ota_not_configured_toast);
      }
    });

    $("copySourceBtn").addEventListener("click", () => copyText(`${resolveBaseUrl(cfg)}/source.json`));
    $("copySourceMiniBtn").addEventListener("click", () => copyText(`${resolveBaseUrl(cfg)}/source.json`));
    $("copyManifestBtn").addEventListener("click", () => copyText(`${resolveBaseUrl(cfg)}/manifest.plist`));
  }

  document.addEventListener("DOMContentLoaded", init);
})();
