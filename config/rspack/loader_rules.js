const path = require('path');
const browserslist = require('browserslist');
const { version: CORE_JS_VERSION } = require('core-js/package.json');

const ROOT_PATH = path.resolve(__dirname, '../..');

const WORKER_LOADER_PATH = path.join(__dirname, 'worker_loader.js');
const WORKER_QUERY_RE = /(^|[?&])worker(&|$)/;
const STYLESHEET_QUERY = 'stylesheet';
const STYLESHEET_QUERY_RE = new RegExp(`(^|[?&])${STYLESHEET_QUERY}(&|$)`);

const shouldExcludeFromCompiling = (modulePath) => {
  if (/\.vue\.js$/.test(modulePath)) {
    return false;
  }

  if (/graphql-ws/.test(modulePath)) {
    return false;
  }

  if (new RegExp(path.join(ROOT_PATH, 'node_modules/@gitlab/ui/src')).test(modulePath)) {
    return false;
  }

  return (
    new RegExp(path.join(ROOT_PATH, 'node_modules')).test(modulePath) ||
    new RegExp(path.join(ROOT_PATH, 'vendor/assets')).test(modulePath)
  );
};

const BROWSERSLIST_QUERIES = browserslist.loadConfig({ path: ROOT_PATH });
const BROWSERSLIST_TARGETS = browserslist(BROWSERSLIST_QUERIES);

const LIGHTNINGCSS_OPTIONS = Object.freeze({
  // Queries: Rspack's own browser data lags caniuse-lite and fails on unknown versions.
  targets: BROWSERSLIST_QUERIES,
  // Recovery silently drops unparseable rules along with valid declarations next to them.
  errorRecovery: false,
  // Lowered light-dark() needs a color-scheme declaration, and GitLab has one only for dark mode.
  exclude: { lightDark: true },
});

function buildSwcOptions() {
  const isIstanbul = process.env.BABEL_ENV === 'istanbul';

  const options = {
    jsc: {
      parser: {
        syntax: 'ecmascript',
        jsx: false,
        dynamicImport: true,
        privateMethod: true,
        functionBind: false,
        exportDefaultFrom: true,
        exportNamespaceFrom: true,
        decorators: false,
        decoratorsBeforeExport: false,
        topLevelAwait: false,
        importMeta: true,
        importAssertions: false,
      },
      experimental: {},
    },
    env: {
      mode: 'usage',
      coreJs: CORE_JS_VERSION,
      targets: BROWSERSLIST_TARGETS,
    },
    module: {
      type: 'es6',
      strictMode: false,
      lazy: false,
      noInterop: false,
    },
  };

  if (isIstanbul) {
    const pluginWasm = require.resolve('swc-plugin-coverage-instrument');
    options.jsc.experimental.plugins = [[pluginWasm, {}]];
  }

  return options;
}

function buildLoaderRules({ vueLoaderOptions = {}, minify = false } = {}) {
  const swcOptions = buildSwcOptions();
  // CSS imported from JS, Vue <style> blocks included, never reaches Lightning CSS otherwise,
  // and ends up in JS where the CSS minimizer can't minify it.
  const injectedLightningcssLoader = {
    loader: 'builtin:lightningcss-loader',
    options: { ...LIGHTNINGCSS_OPTIONS, minify },
  };

  return [
    {
      resourceQuery: WORKER_QUERY_RE,
      use: [{ loader: WORKER_LOADER_PATH }],
    },

    {
      test: /\.(js|cjs|mjs)$/,
      exclude: shouldExcludeFromCompiling,
      loader: 'builtin:swc-loader',
      options: swcOptions,
    },

    {
      test: /\.vue$/,
      // eslint-disable-next-line no-underscore-dangle -- internal key plumbed in from the config
      loader: vueLoaderOptions.__loaderModule || 'vue-loader',
      options: vueLoaderOptions,
    },

    {
      test: /\.(graphql|gql)$/,
      exclude: /node_modules/,
      loader: 'graphql-tag/loader',
    },

    {
      test: /\.svg$/,
      resourceQuery: /raw/,
      type: 'asset/source',
    },

    {
      test: /\.svg$/,
      resourceQuery: /url/,
      exclude: /@gitlab\/svgs\/.+\.svg$/,
      type: 'asset/resource',
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      test: /@gitlab\/svgs\/.+\.svg$/,
      // Every matching rule applies, so without this `type` would override the `?raw` rule above
      resourceQuery: { not: [/raw/] },
      type: 'asset/resource',
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      test: /\.(gif|png|mp4)$/,
      type: 'asset',
      parser: {
        dataUrlCondition: {
          maxSize: 2048,
        },
      },
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      test: /\.(eot|ttf|woff|woff2)$/,
      include: /node_modules\/(katex\/dist\/fonts|monaco-editor)/,
      type: 'asset/resource',
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      test: /\.(worker(\.min)?\.js|pdf)$/,
      exclude: /node_modules/,
      type: 'asset/resource',
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      test: /editor\/schema\/.+\.json$/,
      type: 'asset/resource',
      generator: {
        filename: '[name].[contenthash:8][ext]',
      },
    },

    {
      exclude: /\.svg$/,
      resourceQuery: /raw/,
      type: 'asset/source',
    },

    {
      test: /\.css$/,
      resourceQuery: { not: [STYLESHEET_QUERY_RE] },
      type: 'javascript/auto',
      use: [
        'style-loader',
        {
          loader: 'css-loader',
          options: {
            modules: 'global',
            localIdentName: '[name].[contenthash:8].[ext]',
          },
        },
        injectedLightningcssLoader,
      ],
    },

    {
      test: /\.scss$/,
      resourceQuery: { not: [STYLESHEET_QUERY_RE] },
      type: 'javascript/auto',
      use: [
        'style-loader',
        {
          loader: 'css-loader',
          options: {
            modules: 'global',
            localIdentName: '[name].[contenthash:8].[ext]',
          },
        },
        injectedLightningcssLoader,
        {
          loader: 'sass-loader',
          options: {
            api: 'modern-compiler',
          },
        },
      ],
    },
  ].filter(Boolean);
}

module.exports = {
  buildLoaderRules,
  shouldExcludeFromCompiling,
  BROWSERSLIST_TARGETS,
  BROWSERSLIST_QUERIES,
  LIGHTNINGCSS_OPTIONS,
  STYLESHEET_QUERY,
  STYLESHEET_QUERY_RE,
};
