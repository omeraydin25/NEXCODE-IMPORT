import SameOriginWorker from '../../../../config/rspack/worker_url';

describe('SameOriginWorker', () => {
  const { origin } = window.location;
  const cdn = 'https://cdn.example.com';
  const options = { type: 'module', name: 'highlight' };

  let originalWorker;

  const createWorker = (url, { publicPath, relativeUrlRoot }) => {
    // eslint-disable-next-line no-underscore-dangle
    global.__webpack_public_path__ = publicPath;
    window.gon.relative_url_root = relativeUrlRoot;

    return new SameOriginWorker(new URL(url), options);
  };

  const workerUrl = () => global.Worker.mock.calls[0][0].href;

  beforeEach(() => {
    originalWorker = global.Worker;
    global.Worker = jest.fn().mockImplementation(function FakeWorker(url, workerOptions) {
      this.url = url;
      this.options = workerOptions;
    });
  });

  afterEach(() => {
    global.Worker = originalWorker;
    // eslint-disable-next-line no-underscore-dangle
    delete global.__webpack_public_path__;
  });

  it('returns the worker it starts, with the given options', () => {
    const worker = createWorker(`${origin}/assets/webpack/worker.js`, {
      publicPath: `${origin}/assets/webpack/`,
      relativeUrlRoot: '',
    });

    expect(worker).toBeInstanceOf(global.Worker);
    expect(global.Worker).toHaveBeenCalledWith(expect.any(URL), options);
  });

  it.each`
    description                                      | url                                          | publicPath                            | relativeUrlRoot | expected
    ${'keeps a worker on the page origin'}           | ${`${origin}/assets/webpack/worker.js`}      | ${`${origin}/assets/webpack/`}        | ${''}           | ${`${origin}/assets/webpack/worker.js`}
    ${'keeps a worker under the relative URL root'}  | ${`${origin}/gitlab/assets/webpack/w.js`}    | ${`${origin}/gitlab/assets/webpack/`} | ${'/gitlab'}    | ${`${origin}/gitlab/assets/webpack/w.js`}
    ${'moves a CDN worker to the page origin'}       | ${`${cdn}/assets/webpack/worker.js`}         | ${`${cdn}/assets/webpack/`}           | ${''}           | ${`${origin}/assets/webpack/worker.js`}
    ${'adds the relative URL root'}                  | ${`${cdn}/assets/webpack/worker.js`}         | ${`${cdn}/assets/webpack/`}           | ${'/gitlab'}    | ${`${origin}/gitlab/assets/webpack/worker.js`}
    ${'replaces a CDN path that has its own prefix'} | ${`${cdn}/gitlab/assets/webpack/w/x.js`}     | ${`${cdn}/gitlab/assets/webpack/`}    | ${'/gitlab'}    | ${`${origin}/gitlab/assets/webpack/w/x.js`}
    ${'leaves a URL outside the public path alone'}  | ${'https://elsewhere.example.com/worker.js'} | ${`${cdn}/assets/webpack/`}           | ${''}           | ${'https://elsewhere.example.com/worker.js'}
  `('$description', ({ url, publicPath, relativeUrlRoot, expected }) => {
    createWorker(url, { publicPath, relativeUrlRoot });

    expect(workerUrl()).toBe(expected);
  });

  it('works without a relative URL root in gon', () => {
    createWorker(`${cdn}/assets/webpack/worker.js`, {
      publicPath: `${cdn}/assets/webpack/`,
      relativeUrlRoot: undefined,
    });

    expect(workerUrl()).toBe(`${origin}/assets/webpack/worker.js`);
  });
});
