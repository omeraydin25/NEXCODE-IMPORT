#!/usr/bin/env node

if (process.env.RAILS_ENV !== 'production') {
  console.log(
    `RAILS_ENV is not set to 'production': ${process.env.RAILS_ENV} - Not executing check`,
  );
  process.exit(0);
}

const fs = require('fs');
const path = require('path');
const pjs = require('postcss');
const { WEBPACK_OUTPUT_PATH } = require('../../config/webpack.constants');

const ENTRY = 'styles/page_bundles/_mixins_and_variables_and_functions';

const manifest = JSON.parse(
  fs.readFileSync(path.join(WEBPACK_OUTPUT_PATH, 'manifest.rspack.json'), 'utf-8'),
);
const entry = manifest.entrypoints[ENTRY];

if (!entry) {
  console.log(`Could not find the ${ENTRY} entry in the Rspack manifest`);
  process.exit(1);
}

const cssFiles = entry.assets.filter((asset) => asset.endsWith('.css'));

const hasSideEffects = cssFiles.some((asset) => {
  console.log(`Checking ${asset} for side effects`);
  const file = fs.readFileSync(path.join(WEBPACK_OUTPUT_PATH, asset), 'utf-8');
  return pjs.parse(file).nodes.some((node) => node.type !== 'comment');
});

if (!hasSideEffects) {
  console.log('The file does not introduce any side effects, we are all good.');
  process.exit(0);
}

console.log(`At least one unwanted style was introduced.`);
process.exit(1);
