const nodemon = require('nodemon');

const DEV_SERVER_HOST = process.env.DEV_SERVER_HOST || 'localhost';
const DEV_SERVER_PORT = process.env.DEV_SERVER_PORT || '3808';
const STATIC_MODE = process.env.DEV_SERVER_STATIC && process.env.DEV_SERVER_STATIC !== 'false';

const CONFIG_PATH = 'config/rspack.config.mjs';
const BUILD_CMD = 'yarn run rspack-prod';
// @rspack/cli doesn't set WEBPACK_SERVE; the config keys HMR and bail off it.
const SERVE_CMD = `WEBPACK_SERVE=true rspack serve --config ${CONFIG_PATH}`;

const baseConfig = {
  ignoreRoot: ['.git', 'node_modules/*/'],
  noUpdateNotifier: true,
  signal: 'SIGTERM',
  delay: 1000,
};

// run the bundler in compile-once mode and watch for changes
if (STATIC_MODE) {
  nodemon({
    exec: `rm -rf public/assets/webpack ; ${BUILD_CMD} && exec ruby -run -e httpd public/ -p ${DEV_SERVER_PORT}`,
    watch: [
      CONFIG_PATH,
      'app/assets/javascripts',
      'ee/app/assets/javascripts',
      // ensure we refresh when running yarn install
      'node_modules/.yarn-state.yml',
    ],
    ext: 'js,json,vue',
    ...baseConfig,
  });
}

// run the bundler's dev server
else {
  nodemon({
    exec: SERVE_CMD,
    watch: [
      CONFIG_PATH,
      // ensure we refresh when running yarn install
      'node_modules/.yarn-state.yml',
    ],
    ...baseConfig,
  });
}

class Plugins {
  #plugins = [];

  addAndStart(plugin) {
    if (!plugin) return;

    this.#plugins.push(plugin);
    plugin.start();
  }

  call(method) {
    return Promise.all(this.#plugins.map((plugin) => plugin[method]?.()));
  }
}

const plugins = new Plugins();

let pluginsStarted = false;

function startPlugins() {
  // nodemon re-fires start in this same process when the bundler respawns, on a config
  // edit or a yarn install. The mailer CSS plugin is independent and keeps watching across
  // that, so running this again would stack a second watcher over the same files.
  if (pluginsStarted) return;

  pluginsStarted = true;

  /* eslint-disable promise/catch-or-return */
  import('./lib/compile_css.mjs').then(({ simplePluginForNodemon }) => {
    plugins.addAndStart(simplePluginForNodemon({ shouldWatch: !STATIC_MODE }));
  });
  /* eslint-enable promise/catch-or-return */
}

nodemon
  .on('start', () => {
    console.log(`Starting webpack webserver on http://${DEV_SERVER_HOST}:${DEV_SERVER_PORT}`);
    if (STATIC_MODE) {
      console.log('You are starting webpack in compile-once mode');
      console.log('The JavaScript assets are recompiled only if they change');
      console.log('If you change them often, you might want to unset DEV_SERVER_STATIC');
    }
    startPlugins();
  })
  .on('crash', () => {
    // nodemon would sit here waiting for a file change that never comes, leaving
    // the process alive with nothing serving the dev server port. Exit instead,
    // so a supervisor restarts us and reports the service as down meanwhile.
    console.error(
      `The bundler crashed, so nothing is serving http://${DEV_SERVER_HOST}:${DEV_SERVER_PORT}. ` +
        'Exiting to let the process be restarted.',
    );

    plugins.call('stop');
    process.exit(1);
  })
  .on('exit', (signal) => {
    if (signal) return;

    queueMicrotask(() => {
      plugins.call('stop');
      process.exit(1);
    });
  })
  .on('quit', () => {
    console.log('Shutting down CSS compilation process');
    plugins.call('stop');
    console.log('Shutting down webpack process');
    process.exit();
  })
  .on('restart', (files) => {
    console.log('Restarting webpack process due to: ', files);
    plugins.call('start');
  });
