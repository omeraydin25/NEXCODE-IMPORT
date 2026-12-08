const loadSettings = (env) => {
  let settings;
  jest.replaceProperty(process, 'env', { ...env });
  jest.isolateModules(() => {
    // eslint-disable-next-line global-require
    settings = require('../../../../config/rspack/settings');
  });
  return settings;
};

describe('config/rspack/settings', () => {
  it.each([
    [undefined, undefined],
    ['', undefined],
    ['true', true],
    ['false', false],
  ])('reads FE_MINIFY=%p as %p', (value, expected) => {
    expect(loadSettings({ FE_MINIFY: value }).MINIFY).toBe(expected);
  });

  it.each(['0', '1', 'yes', 'TRUE'])('throws on FE_MINIFY=%p', (value) => {
    expect(() => loadSettings({ FE_MINIFY: value })).toThrow(
      `Expected true or false. Got "${value}".`,
    );
  });
});
