// Registers the service worker, priv/static/sw.js, when the root layout names
// it in a meta tag, and otherwise removes any worker registered on this
// origin. The layout names the worker only in production (see
// config/prod.exs), so turning :service_worker off there also removes the
// workers that browsers installed, and development keeps no worker from
// earlier versions of the app.
export async function setUpServiceWorker(document, serviceWorkers) {
  const url = document.querySelector('meta[name="service-worker"]')?.content;

  if (url) {
    await serviceWorkers.register(url);
  } else {
    for (const registration of await serviceWorkers.getRegistrations()) {
      await registration.unregister();
    }
  }
}
