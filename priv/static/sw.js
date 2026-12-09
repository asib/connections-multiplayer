// The service worker for Connections Multiplayer, registered by app.js.
//
// The worker handles only page loads, and leaves every other request, such
// as the LiveView websocket, voice chat, form posts and static files, to the
// browser. Pages always come from the network, and the worker stores
// nothing, because each page carries a fresh CSRF token and LiveView
// session. When the server can't be reached, or Fly's proxy answers because
// the app is down, the worker shows a "Can't connect" page instead.
//
// Static files don't need the worker: Plug.Static serves their digested
// URLs, which end in "?vsn=d", with a cache-control header that lets the
// browser's HTTP cache keep them for a year.
//
// Browsers check for a new version of this file on each visit, and a new
// version takes over straight away.

self.addEventListener("install", () => self.skipWaiting());

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      // Lets the browser start fetching a page while the worker starts up.
      await self.registration.navigationPreload?.enable();
      await self.clients.claim();
    })(),
  );
});

self.addEventListener("fetch", (event) => {
  if (event.request.mode === "navigate" && event.request.method === "GET") {
    event.respondWith(page(event));
  }
});

// Fly's proxy answers with these when the app is down, restarting or still
// starting. Phoenix never sends them, so the app's own error pages still
// pass through.
const PROXY_ERRORS = new Set([502, 503, 504]);

async function page(event) {
  try {
    const response = (await event.preloadResponse) ?? (await fetch(event.request));
    if (!PROXY_ERRORS.has(response.status)) return response;
  } catch {
    // The network can't reach the server.
  }
  return new Response(OFFLINE_PAGE, { headers: { "content-type": "text/html; charset=utf-8" } });
}

const OFFLINE_PAGE = `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#ffffff">
  <title>Can't connect · Connections · Multiplayer</title>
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
    <h1>Can't connect</h1>
    <p>Connections Multiplayer can't reach its server. Check your internet connection, or wait a moment if the server is restarting. This page will reload as soon as the server answers.</p>
    <button type="button" onclick="location.reload()">Try again</button>
  </main>
  <script>
    // Reloads once the server answers. The "online" event alone isn't
    // enough: a device on weak signal or without working DNS already counts
    // as online, so the event never fires.
    async function retry() {
      try {
        const response = await fetch("/", { method: "HEAD", cache: "no-store" });
        if (response.ok) location.reload();
      } catch {}
    }
    setInterval(retry, 5000);
    addEventListener("online", retry);
  </script>
</body>
</html>`;
