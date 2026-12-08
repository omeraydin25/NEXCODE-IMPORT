const ASSETS_PATH = '/assets/webpack/';

/**
 * Runtime for the code that worker_loader.js generates. Browsers start a worker only from the
 * page's own origin. Assets can come from a CDN, so a worker URL there points at the same file
 * on GitLab's origin. The worker then loads its own chunks from there, while the page keeps
 * loading from the CDN.
 */
function sameOriginWorkerUrl(url, { publicPath, origin, relativeUrlRoot = '' }) {
  const workerUrl = new URL(url, origin);
  if (workerUrl.origin === origin || !workerUrl.href.startsWith(publicPath)) return workerUrl;

  const file = workerUrl.href.slice(publicPath.length);
  return new URL(`${relativeUrlRoot}${ASSETS_PATH}${file}`, origin);
}

// Called with `new`, which returns the worker built here. Rspack builds a chunk for each
// `new SameOriginWorker(new URL(...))` because the config lists it as a worker constructor.
export default function SameOriginWorker(url, options) {
  return new Worker(
    sameOriginWorkerUrl(url, {
      publicPath: __webpack_public_path__, // eslint-disable-line camelcase
      origin: window.location.origin,
      relativeUrlRoot: window.gon?.relative_url_root,
    }),
    options,
  );
}
