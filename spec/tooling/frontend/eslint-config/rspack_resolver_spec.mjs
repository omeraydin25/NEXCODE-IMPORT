import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const ROOT = path.resolve(import.meta.dirname, '../../../..');

describe('rspackResolver', () => {
  let rspackResolver;
  let now;
  let tmpDir;
  let importer;

  beforeEach(async () => {
    now = Date.now();
    vi.spyOn(Date, 'now').mockImplementation(() => now);
    vi.resetModules();
    ({ rspackResolver } = await import('../../../../tooling/eslint-config/rspack_resolver.mjs'));

    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'rspack-resolver-'));
    importer = path.join(tmpDir, 'importer.js');
    fs.writeFileSync(importer, '');
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
    vi.restoreAllMocks();
  });

  it('resolves Node builtins without a path', () => {
    expect(rspackResolver.resolve('node:path', importer)).toEqual({ found: true, path: null });
  });

  it('resolves the build aliases', () => {
    expect(rspackResolver.resolve('~/lib/utils/common_utils', importer)).toEqual({
      found: true,
      path: path.join(ROOT, 'app/assets/javascripts/lib/utils/common_utils.js'),
    });
  });

  it('does not find a missing file', () => {
    expect(rspackResolver.resolve('./missing', importer)).toEqual({ found: false });
  });

  it('finds a file created after a lookup, once the cache expires', () => {
    expect(rspackResolver.resolve('./new_file', importer)).toEqual({ found: false });

    const newFile = path.join(tmpDir, 'new_file.js');
    fs.writeFileSync(newFile, '');
    now += 4001;

    expect(rspackResolver.resolve('./new_file', importer)).toEqual({
      found: true,
      path: fs.realpathSync(newFile),
    });
  });
});
