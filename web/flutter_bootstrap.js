// 自訂 Flutter 啟動程式（flutter build web 會把下面兩個 {{ }} 換成實際內容）
{{flutter_js}}
{{flutter_build_config}}

_flutter.loader.load({
  config: {
    // CanvasKit 從自己的網站載入，不使用外部 CDN（配合 CSP，也減少第三方依賴）
    canvasKitBaseUrl: "canvaskit/",
  },
  // 不使用 Flutter 內建的 service worker，改用下面自己的 ledger_sw.js
});

// 離線支援：第一次開啟後，之後沒有網路也能使用
if ("serviceWorker" in navigator) {
  window.addEventListener("load", function () {
    navigator.serviceWorker.register("ledger_sw.js").catch(function (e) {
      console.warn("Service worker 註冊失敗：", e);
    });
  });
}
