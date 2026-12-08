const { aliases } = require('../helpers/aliases');

// Loaded by tools that resolve imports like the build (ESLint, dependency-cruiser),
// so keep it free of entries and plugins.
const resolve = {
  extensions: ['.mjs', '.js'],
  alias: { ...aliases },
};

module.exports = { resolve };
