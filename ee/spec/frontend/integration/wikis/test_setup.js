import setWindowLocation from 'helpers/set_window_location_helper';
import {
  createPaneledPage,
  recordedDataset,
  registerBootstrappedApp,
} from 'ee_jest/integration/helpers/test_helpers';
import { unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { mountWikiApp } from '~/wikis/mount_content';

export const WIKI_APP_SELECTOR = '#js-vue-wiki-app';
const PAGE_TESTID = 'wiki-page';

let wikiApp;

export const mountWikiEditPage = ({ page, autocompleteSources }) => {
  const dataset = recordedDataset(page, WIKI_APP_SELECTOR);
  const { path } = JSON.parse(dataset.pageInfo);
  setWindowLocation(`${path}?edit=true`);

  window.gl = { ...window.gl, GfmAutoComplete: { dataSources: autocompleteSources } };

  const pageEl = createPaneledPage(PAGE_TESTID, `<div id="${WIKI_APP_SELECTOR.slice(1)}"></div>`);
  Object.assign(pageEl.querySelector(WIKI_APP_SELECTOR).dataset, dataset);

  wikiApp = registerBootstrappedApp(mountWikiApp());
  return wikiApp;
};

// The form saves its drafts on `beforeunload`, which a page reload fires.
export const reloadWikiEditPage = (options) => {
  window.dispatchEvent(new Event('beforeunload'));
  unmountVueApp(wikiApp);
  return mountWikiEditPage(options);
};

// jsdom never loads images, so reading an attached image's dimensions would wait forever.
// Failing the load makes the upload insert the Markdown without dimensions.
export const failDataImageLoads = () => {
  let srcDescriptor;

  beforeEach(() => {
    srcDescriptor = Object.getOwnPropertyDescriptor(HTMLImageElement.prototype, 'src');

    Object.defineProperty(HTMLImageElement.prototype, 'src', {
      configurable: true,
      get() {
        return srcDescriptor.get.call(this);
      },
      set(value) {
        srcDescriptor.set.call(this, value);
        if (String(value).startsWith('data:')) {
          setTimeout(() => this.dispatchEvent(new Event('error')));
        }
      },
    });
  });

  afterEach(() => {
    Object.defineProperty(HTMLImageElement.prototype, 'src', srcDescriptor);
  });
};
