// 記帳本的 Service Worker：讓 App 在第一次載入後可以離線使用。
// 策略：
//   - 頁面（index.html）：先嘗試網路，失敗才用快取，確保部署新版後能拿到新頁面
//   - 自己網站的其他檔案：先用快取（快），同時在背景更新
//   - Google 字型：只要下載過就一直用快取
// 注意：記帳資料存在瀏覽器的資料庫裡，跟這裡的快取無關；清快取不會刪掉帳。

const CACHE = "ledger-cache-v4";
const FONT_HOST = "fonts.gstatic.com";

self.addEventListener("install", (event) => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(
        keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))
      );
      await self.clients.claim();
    })()
  );
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;

  const url = new URL(req.url);
  const sameOrigin = url.origin === self.location.origin;
  if (!sameOrigin && url.hostname !== FONT_HOST) return;

  if (req.mode === "navigate") {
    event.respondWith(networkFirst(req));
  } else if (!sameOrigin) {
    event.respondWith(cacheFirst(req));
  } else {
    event.respondWith(staleWhileRevalidate(event, req));
  }
});

async function networkFirst(req) {
  const cache = await caches.open(CACHE);
  try {
    const res = await fetch(req);
    if (res.ok) cache.put(req, res.clone());
    return res;
  } catch (e) {
    const cached = (await cache.match(req)) || (await cache.match("./"));
    if (cached) return cached;
    throw e;
  }
}

async function cacheFirst(req) {
  const cache = await caches.open(CACHE);
  const cached = await cache.match(req);
  if (cached) return cached;
  const res = await fetch(req);
  if (res.ok) cache.put(req, res.clone());
  return res;
}

async function staleWhileRevalidate(event, req) {
  const cache = await caches.open(CACHE);
  const cached = await cache.match(req);
  const update = fetch(req)
    .then((res) => {
      if (res.ok) cache.put(req, res.clone());
      return res;
    })
    .catch(() => undefined);
  if (cached) {
    event.waitUntil(update);
    return cached;
  }
  const res = await update;
  if (res) return res;
  return new Response("離線中，而且這個檔案還沒有快取", { status: 503 });
}
