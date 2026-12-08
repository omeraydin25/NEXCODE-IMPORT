import './helpers/patched_crypto.js';

import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { RsdoctorRspackPlugin } from '@rsdoctor/core';
import rspack from '@rspack/core';
import gqlTag from 'graphql-tag';

import { buildOutput } from './helpers/output.js';
import { supportedBrowsersHash } from './helpers/supported_browsers.js';
import vendorDllHash from './helpers/vendor_dll_hash.js';
import { cacheGroups } from './rspack/cache_groups.js';
import { define } from './rspack/define.js';
import { entries } from './rspack/entries.js';
import GraphqlKnownOperationsPlugin from './plugins/graphql_known_operations_plugin.js';
import GzipAssetsPlugin from './plugins/gzip_assets_plugin.js';
import PruneOutputPlugin from './plugins/prune_output_plugin.js';
import { buildLoaderRules, LIGHTNINGCSS_OPTIONS } from './rspack/loader_rules.js';
import { slimManifest } from './rspack/manifest_plugin.js';
import { resolve } from './rspack/resolve.js';
import { buildStylesheetEntries, buildStylesheetRules, urlResolve } from './rspack/stylesheets.mjs';
import {
  DEVTOOL,
  HASHED_CHUNKS,
  COMPRESSION,
  MINIFY,
  RSDOCTOR,
  RSDOCTOR_LEAN,
} from './rspack/settings.js';
import vue from './rspack/vue.js';
import {
  IS_EE,
  IS_JH,
  ROOT_PATH,
  copyFilesPatterns,
  IS_PRODUCTION,
  IS_DEV_SERVER,
  DEV_SERVER_HOST,
  DEV_SERVER_PUBLIC_ADDR,
  DEV_SERVER_PORT,
  DEV_SERVER_ALLOWED_HOSTS,
  DEV_SERVER_LIVERELOAD,
  WEBPACK_PUBLIC_PATH,
  DEV_SERVER_WRITES_TO_DISK,
} from './webpack.constants.js';

const configPath = fileURLToPath(import.meta.url);
const require = createRequire(import.meta.url);
const MonacoWebpackPlugin = require('monaco-editor-webpack-plugin');

gqlTag.disableFragmentWarnings();

const replaceWithEmptyComponent = (pattern) =>
  new rspack.NormalModuleReplacementPlugin(pattern, (resource) => {
    // eslint-disable-next-line no-param-reassign
    resource.request = path.join(
      ROOT_PATH,
      'app/assets/javascripts/vue_shared/components/empty_component.js',
    );
  });

const plugins = [
  new vue.VueLoaderPlugin(),
  slimManifest(),
  new rspack.CopyRspackPlugin({ patterns: copyFilesPatterns }),
  new GraphqlKnownOperationsPlugin({ filename: 'graphql_known_operations.yml' }),
  new rspack.ProvidePlugin({
    $: 'jquery',
    jQuery: 'jquery',
    process: [require.resolve('process/browser')],
  }),
  !IS_EE && replaceWithEmptyComponent(/^ee_component\/(.*)\.vue/),
  !IS_JH && replaceWithEmptyComponent(/^jh_component\/(.*)\.vue/),
  !IS_EE && !IS_JH && replaceWithEmptyComponent(/^jh_else_ee\/(.*)\.vue/),
  new rspack.ContextReplacementPlugin(/^\.$/, (context) => {
    if (!/\/node_modules\/pdfjs-dist/.test(context.context)) return;
    for (const d of context.dependencies || []) {
      if (d.critical) d.critical = false;
    }
  }),
  new rspack.DefinePlugin(define),
  new MonacoWebpackPlugin({
    filename: '[name].[contenthash:8].worker.js',
    customLanguages: [
      {
        label: 'yaml',
        entry: 'monaco-yaml',
        worker: {
          id: 'monaco-yaml/yamlWorker',
          entry: 'monaco-yaml/yaml.worker',
        },
      },
    ],
  }),
  new rspack.IgnorePlugin({ resourceRegExp: /moment/, contextRegExp: /pikaday/ }),
  IS_PRODUCTION && COMPRESSION !== false && new GzipAssetsPlugin(),
  DEV_SERVER_WRITES_TO_DISK && new PruneOutputPlugin(),
  RSDOCTOR &&
    new RsdoctorRspackPlugin(
      RSDOCTOR_LEAN
        ? {
            output: { mode: 'brief' },
            features: ['bundle'],
          }
        : {},
    ),
].filter(Boolean);

const minimize = MINIFY ?? IS_PRODUCTION;

// Static builds rename entry chunks to Webpack's `[name].chunk.js` (runtimeChunk:'single'
// routes the runtime through output.filename, entry code through chunkFilename). The dev
// server keeps the defaults — renaming entry chunks there breaks persistent-cache/HMR.
// Output written to disk is served with far-future cache headers, so it needs content hashes too.
const output = (() => {
  const hashed = (IS_PRODUCTION && HASHED_CHUNKS !== false) || DEV_SERVER_WRITES_TO_DISK;
  const base = {
    ...buildOutput({ hashed }),
    // Take the prefix from the runtime script's own URL, which Rails renders with the
    // instance's asset host and relative URL root. The build can't know either.
    publicPath: 'auto',
    cssFilename: hashed ? '[name].[contenthash:8].css' : '[name].css',
    cssChunkFilename: hashed ? '[name].[contenthash:8].chunk.css' : '[name].chunk.css',
  };
  if (IS_DEV_SERVER) return base;
  return {
    ...base,
    filename: (pathData) =>
      pathData.chunk?.name === 'runtime' ? base.filename : base.chunkFilename,
  };
})();

// Pages written to disk are served by another server, so the HMR client can't reach the dev
// server through the page's own origin.
const devServerWebSocketURL =
  DEV_SERVER_PUBLIC_ADDR ||
  (DEV_SERVER_WRITES_TO_DISK &&
    `ws://${DEV_SERVER_HOST || 'localhost'}:${DEV_SERVER_PORT || 3808}/ws`);

export default {
  bail: !IS_DEV_SERVER,
  mode: IS_PRODUCTION ? 'production' : 'development',
  context: path.join(ROOT_PATH, 'app/assets/javascripts'),
  target: 'web',
  devtool: DEVTOOL,
  entry: { ...entries, ...buildStylesheetEntries() },
  output,
  resolve: {
    ...resolve,
    fallback: { path: false, 'graphql-ws': false },
    byDependency: { url: urlResolve },
  },
  module: {
    parser: {
      // worker_loader.js creates workers through SameOriginWorker from rspack/worker_url.js,
      // so Rspack must still recognize it as a worker constructor and build a worker chunk.
      javascript: { worker: ['SameOriginWorker', '...'] },
    },
    rules: [
      ...buildLoaderRules({
        vueLoaderOptions: { ...vue.vueRule.options, __loaderModule: vue.VUE_LOADER_MODULE },
        minify: minimize,
      }),
      ...buildStylesheetRules({ sourceMap: DEVTOOL !== false }),
    ].filter(Boolean),
  },
  optimization: {
    runtimeChunk: 'single',
    // Use the real NODE_ENV (not `mode`) so the app's env-gated behavior matches Webpack.
    nodeEnv: process.env.NODE_ENV || 'development',
    minimize,
    minimizer: [
      new rspack.SwcJsMinimizerRspackPlugin(),
      new rspack.LightningCssMinimizerRspackPlugin({ minimizerOptions: LIGHTNINGCSS_OPTIONS }),
    ],
    splitChunks: {
      maxInitialRequests: 20,
      maxAsyncRequests: 20,
      minSize: 150000,
      automaticNameDelimiter: '-',
      cacheGroups,
    },
  },
  node: {
    __dirname: 'mock',
    __filename: 'mock',
  },
  // Must stay explicit: `rspack serve` turns lazy compilation on when this is undefined.
  // Lazily compiled imports stall on a full rebuild the first time they are used.
  lazyCompilation: false,
  devServer: {
    devMiddleware: {
      // With output.publicPath 'auto', the dev server would serve from / instead.
      publicPath: WEBPACK_PUBLIC_PATH,
      stats: 'errors-only',
      writeToDisk: DEV_SERVER_WRITES_TO_DISK,
    },
    host: DEV_SERVER_HOST || 'localhost',
    port: DEV_SERVER_PORT || 3808,
    webSocketServer: DEV_SERVER_LIVERELOAD ? 'ws' : false,
    hot: DEV_SERVER_LIVERELOAD,
    liveReload: DEV_SERVER_LIVERELOAD,
    allowedHosts: DEV_SERVER_ALLOWED_HOSTS || 'all',
    // Rails serves public/. The default static dir would serve stale build output from it and
    // watch it with an fd per file (chokidar 4 has no fsevents), crashing with EMFILE.
    static: false,
    client: {
      ...(devServerWebSocketURL ? { webSocketURL: devServerWebSocketURL } : {}),
      overlay: {
        runtimeErrors: (error) => {
          return !(
            error instanceof DOMException && error.message === 'The user aborted a request.'
          );
        },
      },
    },
  },
  plugins,
  cache: IS_PRODUCTION
    ? false
    : {
        type: 'persistent',
        version: [
          supportedBrowsersHash,
          // package.json, yarn.lock and patch-package patches: a changed dependency
          // must not be served from a persisted cache of the old one.
          vendorDllHash(),
        ].join('-'),
        buildDependencies: [configPath],
        storage: {
          type: 'filesystem',
          location: path.join(ROOT_PATH, 'tmp/cache/rspack'),
        },
      },
  stats: {
    children: false,
    chunks: false,
    modules: false,
  },
  performance: {
    hints: false,
  },
  infrastructureLogging: {
    level: 'warn',
  },
};
