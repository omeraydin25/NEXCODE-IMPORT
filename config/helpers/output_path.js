const path = require('path');

const ROOT_PATH = path.resolve(__dirname, '../..');
const WEBPACK_PUBLIC_PATH = '/assets/webpack/';

const { FE_DEV_SERVER_WRITE_TO_DISK_DIR } = process.env;
const DEV_SERVER_WRITES_TO_DISK = Boolean(FE_DEV_SERVER_WRITE_TO_DISK_DIR);

const outputRoot = path.resolve(ROOT_PATH, FE_DEV_SERVER_WRITE_TO_DISK_DIR || 'public');
const WEBPACK_OUTPUT_PATH = path.join(outputRoot, WEBPACK_PUBLIC_PATH);

module.exports = {
  WEBPACK_PUBLIC_PATH,
  WEBPACK_OUTPUT_PATH,
  DEV_SERVER_WRITES_TO_DISK,
};
