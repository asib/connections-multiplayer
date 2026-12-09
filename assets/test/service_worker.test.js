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
    assert.match(await response.text(), /You're offline/);
  }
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
