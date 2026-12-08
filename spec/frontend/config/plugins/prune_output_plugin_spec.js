import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import PruneOutputPlugin from '../../../../config/plugins/prune_output_plugin';

const STATE_FILE = '.prune-output-plugin.json';

describe('PruneOutputPlugin', () => {
  let tmpRoot;
  let outputPath;
  let afterEmit;

  const writeFiles = (names) => {
    names.forEach((name) => {
      const file = path.join(outputPath, name);
      fs.mkdirSync(path.dirname(file), { recursive: true });
      fs.writeFileSync(file, name);
    });
  };

  // Rspack writes a compilation's assets to disk before it calls afterEmit.
  const compile = (names) => {
    writeFiles(names);
    return afterEmit({ getAssets: () => names.map((name) => ({ name })) });
  };

  const filesOnDisk = () =>
    fs
      .readdirSync(outputPath, { recursive: true, withFileTypes: true })
      .filter((entry) => entry.isFile() && entry.name !== STATE_FILE)
      .map((entry) => path.relative(outputPath, path.join(entry.parentPath, entry.name)))
      .sort();

  const createPlugin = (options, compilerOutputPath = outputPath) => {
    const compiler = {
      outputPath: compilerOutputPath,
      hooks: { afterEmit: { tapPromise: jest.fn() } },
    };
    new PruneOutputPlugin(options).apply(compiler);
    [[, afterEmit]] = compiler.hooks.afterEmit.tapPromise.mock.calls;
  };

  beforeEach(() => {
    tmpRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'prune-output-'));
    outputPath = path.join(tmpRoot, 'webpack');
    fs.mkdirSync(outputPath);
  });

  afterEach(() => {
    fs.rmSync(tmpRoot, { recursive: true, force: true });
  });

  describe('on the first compilation', () => {
    it('deletes files that an earlier run emitted, in subdirectories too', async () => {
      createPlugin();
      await compile(['main.old.js', 'styles/application.old.css']);

      createPlugin();
      await compile(['main.new.js', 'styles/application.new.css']);

      expect(filesOnDisk()).toEqual(['main.new.js', 'styles/application.new.css']);
    });

    it('keeps files it did not emit', async () => {
      writeFiles(['icons.svg', 'robots.txt']);
      createPlugin();

      await compile(['main.js']);

      expect(filesOnDisk()).toEqual(['icons.svg', 'main.js', 'robots.txt']);
    });

    it('ignores recorded names outside the output directory', async () => {
      fs.writeFileSync(path.join(tmpRoot, 'outside.txt'), 'outside');
      fs.writeFileSync(path.join(outputPath, STATE_FILE), JSON.stringify(['../outside.txt']));
      createPlugin();

      await compile(['main.js']);

      expect(fs.existsSync(path.join(tmpRoot, 'outside.txt'))).toBe(true);
    });

    it('deletes files of an earlier run when the output path ends with a slash', async () => {
      createPlugin({}, `${outputPath}/`);
      await compile(['main.old.js']);

      createPlugin({}, `${outputPath}/`);
      await compile(['main.new.js']);

      expect(filesOnDisk()).toEqual(['main.new.js']);
    });

    it('does not fail when the output directory does not exist yet', async () => {
      fs.rmSync(outputPath, { recursive: true });
      createPlugin();

      await expect(afterEmit({ getAssets: () => [] })).resolves.toBeUndefined();
    });
  });

  describe('on later compilations', () => {
    beforeEach(() => {
      createPlugin();
    });

    it('keeps the files of the previous compilation for pages still loading them', async () => {
      await compile(['main.1.js']);
      await compile(['main.2.js']);

      expect(filesOnDisk()).toEqual(['main.1.js', 'main.2.js']);
    });

    it('deletes a file once no compilation in the window emits it', async () => {
      await compile(['main.1.js']);
      await compile(['main.2.js']);
      await compile(['main.3.js']);

      expect(filesOnDisk()).toEqual(['main.2.js', 'main.3.js']);
    });

    it('keeps a file that a newer compilation emits again', async () => {
      await compile(['runtime.js', 'main.1.js']);
      await compile(['main.2.js']);
      await compile(['runtime.js', 'main.3.js']);

      expect(filesOnDisk()).toEqual(['main.2.js', 'main.3.js', 'runtime.js']);
    });

    it('keeps a file the previous compilation emits when an older one drops out', async () => {
      await compile(['shared.js', 'main.1.js']);
      await compile(['shared.js', 'main.2.js']);
      await compile(['main.3.js']);

      expect(filesOnDisk()).toEqual(['main.2.js', 'main.3.js', 'shared.js']);
    });

    it('does not delete files it did not track after the first compilation', async () => {
      await compile(['main.1.js']);
      writeFiles(['added-later.txt']);
      await compile(['main.2.js']);
      await compile(['main.3.js']);

      expect(filesOnDisk()).toEqual(['added-later.txt', 'main.2.js', 'main.3.js']);
    });
  });

  it('keeps as many compilations as the keep option says', async () => {
    createPlugin({ keep: 1 });

    await compile(['main.1.js']);
    await compile(['main.2.js']);

    expect(filesOnDisk()).toEqual(['main.2.js']);
  });
});
