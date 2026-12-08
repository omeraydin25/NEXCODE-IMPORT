const path = require('path');

const ROOT_PATH = path.resolve(__dirname, '..', '..');
const CACHE_PATH = process.env.WEBPACK_CACHE_PATH || path.join(ROOT_PATH, 'tmp/cache');

const EXACT_VUE_VERSION = require('vue/package.json').version;
const VUE_LOADER_VERSION = require('vue-loader-vue3/package.json').version;

const { isCustomElement } = require('../vue3migration/compilers/vue3_template');
const vendorDllHash = require('../helpers/vendor_dll_hash');
// vue-loader's own plugin needs webpack internals that rspack does not have.
const VueLoaderPlugin = require('./vue_loader_plugin');

const VUE_LOADER_MODULE = 'vue-loader-vue3';

function buildVueLoaderOptions() {
  return {
    ident: 'vue-loader-options',
    cacheDirectory: path.join(CACHE_PATH, 'vue-loader'),
    cacheIdentifier: [
      process.env.NODE_ENV || 'development',
      'rspack',
      EXACT_VUE_VERSION,
      VUE_LOADER_VERSION,
      // package.json, yarn.lock and patch-package patches (vue-loader itself is patched)
      vendorDllHash(),
    ].join('|'),
    compiler: path.join(ROOT_PATH, 'config/vue3migration/compilers/vue3_template.js'),
    compilerOptions: {
      whitespace: 'preserve',
      compatConfig: {
        MODE: 2,
        COMPILER_V_BIND_OBJECT_ORDER: 'suppress-warning',
        COMPILER_V_BIND_SYNC: 'suppress-warning',
        COMPILER_V_IF_V_FOR_PRECEDENCE: 'suppress-warning',
        COMPILER_V_ON_NATIVE: 'suppress-warning',
      },
      isCustomElement,
    },
  };
}

const vueRule = {
  test: /\.vue$/,
  loader: VUE_LOADER_MODULE,
  options: buildVueLoaderOptions(),
};

module.exports = {
  VUE_LOADER_MODULE,
  vueRule,
  VueLoaderPlugin,
};
