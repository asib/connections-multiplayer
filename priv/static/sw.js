// The service worker for Connections Multiplayer, registered by app.js.
//
// It handles two kinds of request, and leaves every other one, such as the
// LiveView websocket, voice chat and form posts, to the browser:
//
// - Pages always come from the network, and the worker never stores them,
//   because each one carries its own CSRF token and LiveView session. When
//   the network can't be reached, the worker shows an offline page instead
//   of the browser's own error.
// - Digested static files, whose URLs end in "?vsn=d", never change: a new
//   version gets a new name. So the worker keeps each one it fetches and
//   serves it from the cache afterwards, keeping only the newest version.
//
// Browsers check for a new version of this file on each visit, and a new
// version takes over straight away.

const CACHE = "static-v1";

self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      const names = await caches.keys();
      await Promise.all(names.filter((name) => name !== CACHE).map((name) => caches.delete(name)));
      // Lets the browser start fetching a page while the worker starts up.
      await self.registration.navigationPreload?.enable();
      await self.clients.claim();
    })(),
  );
});

self.addEventListener("fetch", (event) => {
  const { request } = event;
  if (request.method !== "GET") return;

  if (request.mode === "navigate") {
    event.respondWith(page(event));
  } else if (isDigested(new URL(request.url))) {
    event.respondWith(digested(event));
  }
});

async function page(event) {
  try {
    return (await event.preloadResponse) ?? (await fetch(event.request));
  } catch {
    return new Response(OFFLINE_PAGE, { headers: { "content-type": "text/html; charset=utf-8" } });
  }
}

function isDigested(url) {
  return url.origin === self.location.origin && url.searchParams.get("vsn") === "d";
}

async function digested(event) {
  const { request } = event;
  // Some browsers refuse the cache, for example in private windows.
  const cache = await caches.open(CACHE).catch(() => null);
  const cached = await cache?.match(request).catch(() => undefined);
  if (cached) return cached;

  const response = await fetch(request);
  // A digested name that Plug.Static doesn't serve reaches the router, which
  // can answer with a page. That isn't the file, and pages are never stored.
  const page = response.headers.get("content-type")?.startsWith("text/html");
  if (cache && response.status === 200 && !page) {
    event.waitUntil(keep(cache, request, response.clone()).catch(() => {}));
  }
  return response;
}

// Stores a digested file, dropping the versions of it from earlier deploys.
async function keep(cache, request, response) {
  const name = undigested(request.url);
  const older = (await cache.keys()).filter((key) => undigested(key.url) === name);
  await Promise.all(older.map((key) => cache.delete(key)));
  await cache.put(request, response);
}

// Phoenix names a digested file "<name>-<32 hex digits>.<extension>".
function undigested(url) {
  return new URL(url).pathname.replace(/-[0-9a-f]{32}(\.[^/]*)$/, "$1");
}

const OFFLINE_PAGE = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#ffffff">
  <title>Offline · Connections · Multiplayer</title>
  <style>
    body {
      margin: 0;
      min-height: 100vh;
      display: grid;
      place-items: center;
      background: #ffffff;
      color: #18181b;
      font-family: system-ui, sans-serif;
      text-align: center;
    }
    main { padding: 1rem; max-width: 24rem; }
    h1 { font-family: Charter, Georgia, serif; font-size: 1.875rem; margin: 1rem 0 0.5rem; }
    p { line-height: 1.5; margin: 0 0 1.5rem; }
    button {
      font: inherit;
      font-weight: 600;
      color: #ffffff;
      background: #18181b;
      border: 0;
      border-radius: 9999px;
      padding: 0.75rem 1.5rem;
      cursor: pointer;
    }
  </style>
</head>
<body>
  <main>
    <!-- images/logo.svg -->
    <svg aria-hidden="true" width="64" height="64" viewBox="0 0 20 20">
      <path fill="#BC70C4" d="M17.7,3.6v2h-3.2V2.3h1.9C17.2,2.3,17.7,2.9,17.7,3.6z"/>
      <rect x="2.3" y="10.4" fill="#BC70C4" width="3.2" height="3.5"/>
      <rect x="10.4" y="10.4" fill="#BC70C4" width="7.3" height="3.4"/>
      <path d="M16.4,1.4H3.5c-1.2,0-2.2,1-2.2,2.2v12.9c0,1.2,1,2.1,2.2,2.1h12.9c1.2,0,2.1-1,2.1-2.1V3.5C18.6,2.4,17.6,1.4,16.4,1.4z M10.4,2.3h3.2v3.2h-3.2C10.4,5.5,10.4,2.3,10.4,2.3z M2.3,3.5c0-0.7,0.6-1.3,1.3-1.3h6v3.2H2.3C2.3,5.5,2.3,3.5,2.3,3.5z M2.3,6.3 h11.4v3.2H2.3V6.3z M9.6,10.4v3.2H6.3v-3.2C6.3,10.4,9.6,10.4,9.6,10.4z M5.5,17.7H3.5c-0.7,0-1.3-0.6-1.3-1.3v-1.9h3.2V17.7z M5.5,13.7H2.3v-3.2h3.2V13.7z M17.7,16.4c0,0.7-0.6,1.3-1.3,1.3H6.3v-3.2h11.4V16.4z M17.7,13.7h-7.3v-3.2h7.3V13.7z M17.7,9.6 h-3.2V6.3h3.2V9.6z M17.7,5.5h-3.2V2.3h1.9c0.7,0,1.3,0.6,1.3,1.3V5.5z"/>
      <path fill="#FFFFFF" d="M5.5,14.5v3.2H3.5c-0.7,0-1.3-0.6-1.3-1.3v-1.9H5.5z"/>
      <rect x="6.3" y="10.4" fill="#FFFFFF" width="3.2" height="3.2"/>
      <rect x="14.5" y="6.3" fill="#FFFFFF" width="3.2" height="3.2"/>
      <rect x="10.4" y="2.3" fill="#FFFFFF" width="3.2" height="3.2"/>
      <path fill="#BC70C4" d="M17.7,14.5v1.9c0,0.7-0.6,1.3-1.3,1.3H6.3v-3.2H17.7z"/>
      <rect x="2.3" y="6.3" fill="#BC70C4" width="11.4" height="3.2"/>
      <path fill="#BC70C4" d="M9.6,2.3v3.2H2.3V3.5c0-0.7,0.6-1.3,1.3-1.3H9.6z"/>
    </svg>
    <h1>You're offline</h1>
    <p>Connections Multiplayer needs an internet connection. This page will reload when you're back online.</p>
    <button type="button" onclick="location.reload()">Try again</button>
  </main>
  <script>addEventListener("online", () => location.reload());</script>
</body>
</html>`;
