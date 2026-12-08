import { createRequire, isBuiltin } from 'node:module';
import path from 'node:path';
import rspack from '@rspack/core';

const require = createRequire(import.meta.url);
const { resolve } = require('../../config/rspack/resolve.js');

const factory = new rspack.experiments.resolver.ResolverFactory({
  ...resolve,
  // What rspack uses for `target: 'web'` ES module imports.
  conditionNames: ['import', 'module', 'webpack', 'browser', 'default'],
  mainFields: ['browser', 'module', 'main'],
});

// The resolver caches file lookups until clearCache(). Expire them like enhanced-resolve
// does, so long-lived ESLint processes (editor servers) see new and deleted files.
const CACHE_TTL_MS = 4000;
let cacheClearedAt = Date.now();

/**
 * An `import-x/resolver-next` resolver that resolves imports with rspack's own
 * resolver and the build's `resolve` options.
 */
export const rspackResolver = {
  interfaceVersion: 3,
  name: 'rspack',
  resolve(source, file) {
    if (isBuiltin(source)) return { found: true, path: null };

    if (Date.now() - cacheClearedAt > CACHE_TTL_MS) {
      factory.clearCache();
      cacheClearedAt = Date.now();
    }

    const result = factory.sync(path.dirname(file), source);
    return result.path ? { found: true, path: result.path } : { found: false };
  },
};
