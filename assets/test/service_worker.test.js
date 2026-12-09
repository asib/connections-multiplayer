// Tests for the service worker in priv/static/sw.js, run with
// `npm test --prefix assets`.
//
// The worker runs in a VM context that stands in for a service worker's
// global scope, with a fake fetch. The context has no cache storage, so a
// worker that tried to store anything would fail these tests.

import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("../../priv/static/sw.js", import.meta.url), "utf8");
const ORIGIN = "https://connections.test";

function startWorker({ fetch = async () => new Response("from the network") } = {}) {
  const listeners = {};
  const fetchMock = mock.fn(fetch);
  const self = {
    registration: { navigationPreload: { enable: async () => {} } },
    clients: { claim: async () => {} },
    skipWaiting: async () => {},
    addEventListener: (type, listener) => (listeners[type] = listener),
  };
  vm.runInNewContext(source, { self, fetch: fetchMock, Response });

  return {
    fetch: fetchMock,

    // Dispatches a fetch event, and resolves to the worker's response, or to
    // undefined when the worker leaves the request to the browser.
    async handle(request, { preloadResponse } = {}) {
      let response;
      listeners.fetch({ request, preloadResponse, respondWith: (promise) => (response = promise) });
      return await response;
    },
  };
}

const get = (path, init = {}) => ({ url: ORIGIN + path, method: "GET", mode: "cors", ...init });
const page = (path) => get(path, { mode: "navigate" });

const offline = () => Promise.reject(new TypeError("Failed to fetch"));

test("shows an offline page when a page can't load, whether or not the browser preloaded it", async () => {
  const worker = startWorker({ fetch: offline });

  for (const preloadResponse of [undefined, offline()]) {
    const response = await worker.handle(page("/a-game"), { preloadResponse });

    assert.match(response.headers.get("content-type"), /^text\/html/);
    assert.match(await response.text(), /<h1>Can't connect<\/h1>/);
  }
});

test("shows the offline page when Fly's proxy answers in place of the app, but passes the app's own errors through", async () => {
  for (const status of [502, 503, 504]) {
    const worker = startWorker({ fetch: async () => new Response("", { status }) });
    const response = await worker.handle(page("/a-game"));

    assert.match(await response.text(), /<h1>Can't connect<\/h1>/, `for a ${status}`);
  }

  const preloaded = await startWorker().handle(page("/a-game"), {
    preloadResponse: Promise.resolve(new Response("", { status: 503 })),
  });
  assert.match(await preloaded.text(), /<h1>Can't connect<\/h1>/);

  const appError = new Response("Internal Server Error", { status: 500 });
  assert.equal(await startWorker({ fetch: async () => appError }).handle(page("/a-game")), appError);
});

test("the offline page reloads once the server answers, and not before", async () => {
  const html = await (await startWorker({ fetch: offline }).handle(page("/a-game"))).text();
  const script = html.match(/<script>([\s\S]*)<\/script>/)[1];

  const answers = [
    offline,
    // What Fly's proxy sends while the app is down.
    async () => new Response(null, { status: 502 }),
    async () => new Response(null, { status: 200 }),
  ];
  const listeners = {};
  const reload = mock.fn();
  let tick;
  vm.runInNewContext(script, {
    fetch: () => answers.shift()(),
    location: { reload },
    setInterval: (callback) => (tick = callback),
    addEventListener: (type, listener) => (listeners[type] = listener),
  });

  await tick();
  await tick();
  assert.equal(reload.mock.callCount(), 0);

  await listeners.online();
  assert.equal(reload.mock.callCount(), 1);
});

test("passes pages through from the network", async () => {
  const lobby = new Response("the lobby");
  const worker = startWorker({ fetch: async () => lobby });

  assert.equal(await worker.handle(page("/")), lobby);
});

test("uses the page the browser preloaded, instead of fetching it again", async () => {
  const preloaded = new Response("the lobby");
  const worker = startWorker();

  assert.equal(await worker.handle(page("/"), { preloadResponse: Promise.resolve(preloaded) }), preloaded);
  assert.equal(worker.fetch.mock.callCount(), 0);
});

test("leaves every other request to the browser", async () => {
  const worker = startWorker();
  const others = [
    get("/", { method: "POST", mode: "navigate" }),
    get("/live/longpoll?vsn=2.0.0"),
    get(`/assets/app-${"a".repeat(32)}.js?vsn=d`),
    get("/images/avatars/cat.png"),
  ];

  for (const request of others) {
    assert.equal(await worker.handle(request), undefined, request.url);
  }
  assert.equal(worker.fetch.mock.callCount(), 0);
});
