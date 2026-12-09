// Tests for the service worker in priv/static/sw.js, run with
// `npm test --prefix assets`.
//
// The worker runs in a VM context that stands in for a service worker's
// global scope, with fakes for the cache storage and fetch.

import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(new URL("../../priv/static/sw.js", import.meta.url), "utf8");
const ORIGIN = "https://connections.test";

const urlOf = (request) => (typeof request === "string" ? request : request.url);

class FakeCache {
  entries = new Map();

  async match(request) {
    return this.entries.get(urlOf(request))?.clone();
  }

  async put(request, response) {
    this.entries.set(urlOf(request), response);
  }

  async delete(request) {
    return this.entries.delete(urlOf(request));
  }

  async keys() {
    return [...this.entries.keys()].map((url) => ({ url }));
  }
}

class FakeCacheStorage {
  caches = new Map();

  async open(name) {
    if (!this.caches.has(name)) this.caches.set(name, new FakeCache());
    return this.caches.get(name);
  }

  async keys() {
    return [...this.caches.keys()];
  }

  async delete(name) {
    return this.caches.delete(name);
  }
}

function startWorker({ fetch = async () => new Response("from the network"), caches } = {}) {
  const listeners = {};
  const storage = caches ?? new FakeCacheStorage();
  const fetchMock = mock.fn(fetch);
  const self = {
    location: new URL(`${ORIGIN}/sw.js`),
    registration: { navigationPreload: { enable: async () => {} } },
    clients: { claim: async () => {} },
    skipWaiting: async () => {},
    addEventListener: (type, listener) => (listeners[type] = listener),
  };
  vm.runInNewContext(source, { self, caches: storage, fetch: fetchMock, Response, URL });

  return {
    storage,
    fetch: fetchMock,

    // Dispatches a fetch event, and resolves to the worker's response, or to
    // undefined when the worker leaves the request to the browser.
    async handle(request, { preloadResponse } = {}) {
      const waits = [];
      let response;
      listeners.fetch({
        request,
        preloadResponse,
        respondWith: (promise) => (response = promise),
        waitUntil: (promise) => waits.push(promise),
      });
      const result = await response;
      await Promise.all(waits);
      return result;
    },

    async activate() {
      const waits = [];
      listeners.activate({ waitUntil: (promise) => waits.push(promise) });
      await Promise.all(waits);
    },

    async cachedUrls() {
      const urls = [];
      for (const cache of storage.caches.values()) urls.push(...cache.entries.keys());
      return urls.sort();
    },
  };
}

const get = (path, init = {}) => ({ url: ORIGIN + path, method: "GET", mode: "cors", ...init });
const page = (path) => get(path, { mode: "navigate" });
const digested = (name, digit, extension) =>
  get(`/assets/${name}-${digit.repeat(32)}.${extension}?vsn=d`);

const offline = () => Promise.reject(new TypeError("Failed to fetch"));

test("shows an offline page when a page can't load, whether or not the browser preloaded it", async () => {
  const worker = startWorker({ fetch: offline });

  for (const preloadResponse of [undefined, offline()]) {
    const response = await worker.handle(page("/a-game"), { preloadResponse });

    assert.match(response.headers.get("content-type"), /^text\/html/);
    assert.match(await response.text(), /You're offline/);
  }
});

test("passes pages through from the network, and never stores them", async () => {
  const lobby = new Response("the lobby");
  const worker = startWorker({ fetch: async () => lobby });

  assert.equal(await worker.handle(page("/")), lobby);
  assert.deepEqual(await worker.cachedUrls(), []);
});

test("uses the page the browser preloaded, instead of fetching it again", async () => {
  const preloaded = new Response("the lobby");
  const worker = startWorker();

  assert.equal(await worker.handle(page("/"), { preloadResponse: Promise.resolve(preloaded) }), preloaded);
  assert.equal(worker.fetch.mock.callCount(), 0);
});

test("keeps digested files, and serves them from the cache afterwards", async () => {
  const worker = startWorker({ fetch: async () => new Response("console.log('app')") });
  const app = digested("app", "a", "js");

  await worker.handle(app);
  const again = await worker.handle(app);

  assert.equal(await again.text(), "console.log('app')");
  assert.equal(worker.fetch.mock.callCount(), 1);
});

test("keeps only the newest version of each digested file", async () => {
  const worker = startWorker({ fetch: async () => new Response("") });

  await worker.handle(digested("app", "a", "js"));
  await worker.handle(digested("app", "b", "css"));
  await worker.handle(digested("app", "c", "js"));

  assert.deepEqual(await worker.cachedUrls(), [
    urlOf(digested("app", "b", "css")),
    urlOf(digested("app", "c", "js")),
  ]);
});

test("doesn't keep what the server sends in place of a digested file", async () => {
  const instead = [
    new Response("", { status: 404 }),
    // What the "/:game_id" route sends for a top-level file Plug.Static doesn't serve.
    new Response("<!DOCTYPE html>", { headers: { "content-type": "text/html; charset=utf-8" } }),
  ];

  for (const response of instead) {
    const worker = startWorker({ fetch: async () => response });

    assert.equal(await worker.handle(digested("manifest", "a", "webmanifest")), response);
    assert.deepEqual(await worker.cachedUrls(), []);
  }
});

test("fetches digested files when the browser refuses the cache", async () => {
  const caches = { open: () => Promise.reject(new DOMException("No cache here", "SecurityError")) };
  const worker = startWorker({ fetch: async () => new Response("console.log('app')"), caches });

  assert.equal(await (await worker.handle(digested("app", "a", "js"))).text(), "console.log('app')");
});

test("leaves every other request to the browser", async () => {
  const worker = startWorker();
  const others = [
    get("/", { method: "POST", mode: "navigate" }),
    get("/live/longpoll?vsn=2.0.0"),
    get("/images/avatars/cat.png"),
    { ...digested("app", "a", "js"), url: `https://elsewhere.test/assets/app-${"a".repeat(32)}.js?vsn=d` },
  ];

  for (const request of others) {
    assert.equal(await worker.handle(request), undefined, request.url);
  }
  assert.equal(worker.fetch.mock.callCount(), 0);
});

test("deletes caches from earlier versions of the worker when it takes over", async () => {
  const worker = startWorker({ fetch: async () => new Response("") });
  await worker.handle(digested("app", "a", "js"));
  const [current] = await worker.storage.keys();
  await worker.storage.open("an-earlier-version");

  await worker.activate();

  assert.deepEqual(await worker.storage.keys(), [current]);
});
