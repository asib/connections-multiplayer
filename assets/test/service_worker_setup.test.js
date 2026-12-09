// Tests for setting up the service worker, run with `npm test --prefix assets`.

import { test, mock } from "node:test";
import assert from "node:assert/strict";
import { setUpServiceWorker } from "../js/service_worker_setup.js";

function fakeServiceWorkers(registrations = []) {
  return {
    register: mock.fn(async () => {}),
    getRegistrations: async () => registrations,
  };
}

const registration = () => ({ unregister: mock.fn(async () => true) });
// A page whose service-worker meta tag is meta, or which has none when meta is
// null. The root layout renders the tag only in production.
const page = (meta) => ({
  querySelector: (selector) => (selector === 'meta[name="service-worker"]' ? meta : null),
});

test("registers the worker the layout names", async () => {
  const serviceWorkers = fakeServiceWorkers();

  await setUpServiceWorker(page({ content: "/sw.js" }), serviceWorkers);

  assert.deepEqual(serviceWorkers.register.mock.calls.map((call) => call.arguments), [["/sw.js"]]);
});

test("removes every registered worker when the layout names none", async () => {
  const registrations = [registration(), registration()];
  const serviceWorkers = fakeServiceWorkers(registrations);

  await setUpServiceWorker(page(null), serviceWorkers);

  assert.equal(serviceWorkers.register.mock.callCount(), 0);
  for (const { unregister } of registrations) assert.equal(unregister.mock.callCount(), 1);
});
