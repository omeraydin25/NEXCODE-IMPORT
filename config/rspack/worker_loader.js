const path = require('path');

module.exports = function workerLoader() {
  const basename = path.basename(this.resourcePath);
  const chunkName = basename.replace(/\.[^.]+$/, '');

  return `import SameOriginWorker from ${JSON.stringify(path.join(__dirname, 'worker_url.js'))};

export default function WorkerFactory(options) {
  return new SameOriginWorker(
    /* webpackChunkName: ${JSON.stringify(chunkName)} */
    new URL('./${basename}?worker_chunk', import.meta.url),
    { type: 'module', name: options && options.name },
  );
}
`;
};
