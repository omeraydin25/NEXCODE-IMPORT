const { PDF_JS_WORKER_PUBLIC_PATH, PDF_JS_CMAPS_PUBLIC_PATH } = require('../pdfjs.constants');
const {
  IS_EE,
  IS_JH,
  SOURCEGRAPH_PUBLIC_PATH,
  GITLAB_WEB_IDE_PUBLIC_PATH,
  MFE_DUO_CHAT_PUBLIC_PATH,
} = require('../webpack.constants');

const define = {
  IS_EE: IS_EE ? 'window.gon && window.gon.ee' : JSON.stringify(false),
  IS_JH: IS_JH ? 'window.gon && window.gon.jh' : JSON.stringify(false),
  'process.env.SOURCEGRAPH_PUBLIC_PATH': JSON.stringify(SOURCEGRAPH_PUBLIC_PATH),
  'process.env.GITLAB_WEB_IDE_PUBLIC_PATH': JSON.stringify(GITLAB_WEB_IDE_PUBLIC_PATH),
  'process.env.MFE_DUO_CHAT_PUBLIC_PATH': JSON.stringify(MFE_DUO_CHAT_PUBLIC_PATH),
  'window.IS_VITE': JSON.stringify(false),
  'process.env.PDF_JS_WORKER_PUBLIC_PATH': JSON.stringify(PDF_JS_WORKER_PUBLIC_PATH),
  'process.env.PDF_JS_CMAPS_PUBLIC_PATH': JSON.stringify(PDF_JS_CMAPS_PUBLIC_PATH),
  // The @vue/compat esm-bundler runtime logs a console warning unless these flags
  // are defined, which fails system specs.
  __VUE_OPTIONS_API__: JSON.stringify(true),
  __VUE_PROD_DEVTOOLS__: JSON.stringify(false),
  __VUE_PROD_HYDRATION_MISMATCH_DETAILS__: JSON.stringify(false),
};

module.exports = { define };
