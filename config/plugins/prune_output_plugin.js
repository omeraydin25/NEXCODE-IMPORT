const fs = require('node:fs/promises');
const path = require('node:path');

const PLUGIN_NAME = 'PruneOutputPlugin';
const STATE_FILE = '.prune-output-plugin.json';

async function readEmittedBefore(outputPath) {
  try {
    return JSON.parse(await fs.readFile(path.join(outputPath, STATE_FILE), 'utf8'));
  } catch {
    return [];
  }
}

// output.clean would empty the whole directory on every rebuild, which takes seconds for GitLab.
// The previous compilation's files stay for pages still loading them, and only files recorded in
// STATE_FILE go, so a wrong output path can't delete files that something else wrote.
class PruneOutputPlugin {
  constructor({ keep = 2 } = {}) {
    this.keep = keep;
    this.history = [];
  }

  apply(compiler) {
    compiler.hooks.afterEmit.tapPromise(PLUGIN_NAME, async (compilation) => {
      const outputPath = path.resolve(compiler.outputPath);
      const emitted = new Set(compilation.getAssets().map(({ name }) => path.normalize(name)));
      const isFirst = this.history.length === 0;

      this.history.push(emitted);
      const dropped = this.history.length > this.keep ? this.history.shift() : new Set();

      const candidates = isFirst ? await readEmittedBefore(outputPath) : [...dropped];
      const stale = candidates.filter(
        (name) =>
          !this.history.some((kept) => kept.has(name)) &&
          path.resolve(outputPath, name).startsWith(`${outputPath}${path.sep}`),
      );

      await Promise.all(stale.map((name) => fs.rm(path.join(outputPath, name), { force: true })));

      const kept = [...new Set(this.history.flatMap((names) => [...names]))];
      await fs.mkdir(outputPath, { recursive: true });
      await fs.writeFile(path.join(outputPath, STATE_FILE), JSON.stringify(kept));
    });
  }
}

module.exports = PruneOutputPlugin;
