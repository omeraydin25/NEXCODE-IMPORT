/* eslint-disable import-x/no-commonjs */
const path = require('path');
const { compatConfig, jestCompatConfig } = require('~/lib/utils/vue3compat/compat_config');

const ROOT = path.resolve(__dirname, '../../..');
const OUR_CODE = /^(ee\/|jh\/)?app\/assets\/javascripts\//;
const DEPENDENCY = /^(node_modules|vendor|spec|ee\/spec|jh\/spec)\//;
// Frames of Vue itself and of the helpers that pass a warning on to the console watcher.
const PASS_THROUGH =
  /^(node_modules\/@vue\/|spec\/frontend\/environment\.js|spec\/frontend\/__helpers__\/(console_watcher|vue_compat_warnings)\.js)/;
const DEPRECATION = /^\(deprecation ([A-Z_]+)\)\s*(.*)/s;

// Global mixins, such as the one of Pinia's Vue 2 plugin, add these hooks to every component.
// Count them only when the component's own definition declares them.
const OWN_OPTION = { OPTIONS_DESTROYED: 'destroyed', OPTIONS_BEFORE_DESTROY: 'beforeDestroy' };

// Keys that Vue raises when code reads an instance property. Dependencies and specs read them on
// our components too, for example Pinia reads `$options.parent`. Count only reads from our code.
const ACCESS_KEYS = [
  'PRIVATE_APIS',
  'INSTANCE_SCOPED_SLOTS',
  'INSTANCE_LISTENERS',
  'INSTANCE_SET',
  'INSTANCE_DELETE',
  'INSTANCE_CHILDREN',
  'INSTANCE_EVENT_EMITTER',
  'INSTANCE_DESTROY',
];

const hasOwnOption = (definition, name) =>
  Boolean(definition) &&
  (Object.hasOwn(definition, name) ||
    [definition.extends, ...(definition.mixins ?? [])].some((d) => hasOwnOption(d, name)));

// Returns the repository path of the first stack frame outside Vue and these helpers. Jest prints
// most frames relative to the repository root, but some are absolute.
const findReader = (stack) => {
  for (const frame of stack.split('\n').slice(1)) {
    const [, file] = frame.match(/\(?([^\s()]+):\d+:\d+\)?$/) ?? [];
    const repoPath = file && path.relative(ROOT, path.resolve(ROOT, file));
    if (repoPath && !repoPath.startsWith('..') && !PASS_THROUGH.test(repoPath)) return repoPath;
  }
  return null;
};

const isReadByDependency = (stack) => DEPENDENCY.test(findReader(stack) ?? '');

// Vue calls warnHandler inside render, watchers and hooks, and swallows what it throws. A throw also
// leaves Vue's warn() locked, so it drops every later warning. Record the report without throwing:
// the console watcher then fails the test after it ends, with the report's text.
const warnWithoutThrowing = (message) => {
  const watcher = global.jestConsoleWatcher;
  const throwsImmediately = watcher?.shouldThrowImmediately();
  watcher?.setShouldThrowImmediately(false);
  try {
    // eslint-disable-next-line no-console
    console.warn(message);
  } finally {
    watcher?.setShouldThrowImmediately(throwsImmediately);
  }
};

const isMarked = (definition, key) => definition?.compatConfig?.[key] === 'suppress-warning';

const getEnforcedKeys = (base, jest) => {
  const keys = Object.keys(jest).filter((key) => jest[key] === true);
  const invalid = keys.filter((key) => base[key] !== 'suppress-warning');
  if (invalid.length) {
    throw new Error(
      `jestCompatConfig enforces ${invalid.join(', ')}, which compatConfig does not set to ` +
        `'suppress-warning'. Enforcing it would change compat behaviour in specs.`,
    );
  }
  return keys;
};

// For a warning that Vue passes to warnHandler with the component on top of its warning stack.
const getOwnerFile = (key, vm, stack) => {
  const definition = vm?.$?.type;
  // eslint-disable-next-line no-underscore-dangle
  const file = definition?.__sourceFile;
  if (!OUR_CODE.test(file)) return null;
  // Vue reads the marker from the instance it checks, which can be another one, for example
  // `this.$root` in `this.$root.$on()`. Honour the marker of the component that runs the code.
  if (isMarked(definition, key)) return null;
  if (OWN_OPTION[key] && !hasOwnOption(definition, OWN_OPTION[key])) return null;
  if (ACCESS_KEYS.includes(key) && isReadByDependency(stack)) return null;
  return file;
};

// For a warning that Vue logs with no component on its warning stack, for example from a method,
// a watcher or `mounted`. The code that triggers it is the first frame outside Vue. Only SFCs are
// charged, because only an SFC can take a marker.
const getStackOwner = (key, stack, components) => {
  const reader = findReader(stack);
  if (!reader || !OUR_CODE.test(reader)) return null;
  if (!components?.has(reader)) return null;
  if (isMarked(components.get(reader), key)) return null;
  return reader;
};

/**
 * Reports a deprecation of an enforced key when our code uses it, so the console watcher fails the
 * spec. Drops it when a dependency (gitlab-ui, vendored code, VTU's root, stubs) or a spec uses it.
 *
 * - `warnHandler` handles the warnings that Vue raises with a component on its warning stack.
 *   Every other Vue warning keeps Vue's default format.
 * - `consoleIgnore` handles the deprecations that Vue logs with `console.warn` because no
 *   component is on its warning stack.
 */
const createCompatReporter = (keys, { getStack = () => new Error().stack, components } = {}) => {
  // Vue prints a deprecation's full text once per key. Later ones read "(deprecation X) (3)".
  const messages = {};
  const remember = (key, text) => {
    if (!/^\(\d+\)/.test(text)) messages[key] ??= text;
  };
  const report = ({ key, file, text, trace }) => {
    warnWithoutThrowing(
      `[Vue warn]: (deprecation ${key}) in ${file}: ${messages[key] ?? text}\n` +
        `Migrate it, or add \`compatConfig: { ${key}: 'suppress-warning' }\` to the component.` +
        `${trace ? `\n${trace}` : ''}`,
    );
  };

  const warnHandler = (msg, vm, trace) => {
    const [, key, text] = msg.match(DEPRECATION) ?? [];
    if (!keys.includes(key)) {
      // The console watcher's ignores match on this format.
      // eslint-disable-next-line no-console
      console.warn(`[Vue warn]: ${msg}`, ...(trace ? ['\n', trace] : []));
      return;
    }

    remember(key, text);
    const file = getOwnerFile(key, vm, getStack());
    if (file) report({ key, file, text, trace });
  };

  const unattributed = new RegExp(
    `^\\[Vue warn\\]: \\(deprecation (${keys.join('|')})\\) (?!in \\S+: )([^\\n]*)`,
  );
  const consoleIgnore = {
    test(message) {
      const [, key, text] = message.match(unattributed) ?? [];
      if (!key) return false;

      remember(key, text);
      const file = getStackOwner(key, getStack(), components);
      if (file) report({ key, file, text });
      return true;
    },
  };

  return { warnHandler, consoleIgnore };
};

const installCompatWarnings = (Vue) => {
  const keys = getEnforcedKeys(compatConfig, jestCompatConfig);
  if (!keys.length) return;

  // vue_jest_transformer.js registers each SFC here, to find the marker of a stack frame's file.
  const components = new Map();
  global.gitlabVueSourceFiles = components;

  const { warnHandler, consoleIgnore } = createCompatReporter(keys, { components });
  Vue.configureCompat(Object.fromEntries(keys.map((key) => [key, true])));
  // eslint-disable-next-line no-param-reassign
  Vue.config.warnHandler = warnHandler;

  const watcher = global.jestConsoleWatcher;
  watcher.setIgnores([...watcher.getIgnores(), consoleIgnore]);
};

module.exports = {
  createCompatReporter,
  findReader,
  getEnforcedKeys,
  getOwnerFile,
  getStackOwner,
  hasOwnOption,
  installCompatWarnings,
  isReadByDependency,
};
