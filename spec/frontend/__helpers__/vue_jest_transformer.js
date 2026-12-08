/* eslint-disable import-x/no-commonjs */
const path = require('path');
const crypto = require('crypto');
const vueJest = require('@vue/vue3-jest');

const ROOT = path.resolve(__dirname, '../../..');
const CACHE_SALT = 'source-file-v2-single-instrument';

// Tags each SFC with its repo-relative path, and registers it by that path, so
// vue_compat_warnings.js can tell our components from dependencies. Not `__file`: Vue uses
// that to name components. Bump CACHE_SALT when this output changes.
module.exports = {
  process(src, filename, config) {
    // Works around a @vue/vue3-jest bug: https://github.com/vuejs/vue-jest/issues/422
    // It forwards `instrument` to babel-jest, so the <script> block is instrumented twice
    // and the file's coverage is dropped or miscounted. Only let Jest instrument.
    const result = vueJest.process(src, filename, { ...config, instrument: false });
    const file = JSON.stringify(path.relative(ROOT, filename));

    return {
      ...result,
      code:
        `${result.code}\n;if (exports.default) {` +
        ` exports.default.__sourceFile = ${file};` +
        ` globalThis.gitlabVueSourceFiles?.set(${file}, exports.default); }`,
    };
  },
  // The key keeps `instrument`, because Jest caches its instrumented output under it.
  getCacheKey(...args) {
    return crypto
      .createHash('md5')
      .update(vueJest.getCacheKey(...args))
      .update(CACHE_SALT)
      .digest('hex');
  },
};
