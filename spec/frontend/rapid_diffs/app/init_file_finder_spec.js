import { nextTick } from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { useFileBrowser } from '~/diffs/stores/file_browser';
import { initFileFinder } from '~/rapid_diffs/app/init_file_finder';
import { addShortcutsExtension } from '~/behaviors/shortcuts';
import { Mousetrap } from '~/lib/mousetrap';

jest.mock('~/behaviors/shortcuts');

jest.mock('~/vue_shared/components/file_finder/index.vue', () => ({
  name: 'FindFile',
  props: {
    files: { type: Array, required: true },
    visible: { type: Boolean, required: true },
    loading: { type: Boolean, required: true },
    showDiffStats: { type: Boolean, default: false },
    clearSearchOnClose: { type: Boolean, default: true },
  },
  render(h) {
    const attrs = {
      'data-testid': 'mock-find-file',
      'data-visible': String(this.visible),
      'data-loading': String(this.loading),
    };
    return h('div', { attrs }, [
      h('button', {
        attrs: { 'data-testid': 'mock-toggle' },
        on: { click: () => this.$emit('toggle', !this.visible) },
      }),
      h('button', {
        attrs: { 'data-testid': 'mock-click-file' },
        on: {
          click: () => this.$emit('click', { fileHash: 'abc123', path: 'foo.js', name: 'foo.js' }),
        },
      }),
    ]);
  },
}));

const findFileFinder = () => document.querySelector('[data-testid="mock-find-file"]');
const isFinderVisible = () => findFileFinder().dataset.visible === 'true';

describe('initFileFinder', () => {
  let goToFile;

  const createFileFinder = () => initFileFinder({ goToFile });

  beforeEach(() => {
    goToFile = jest.fn();
    createTestingPinia({ stubActions: false });
    setHTMLFixture('<div id="js-diff-file-finder"></div>');
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it('mounts the file finder on the target element', () => {
    createFileFinder();

    expect(findFileFinder()).not.toBeNull();
  });

  it('does nothing when the mount element is absent', () => {
    resetHTMLFixture();

    expect(createFileFinder()).toBeNull();
  });

  it('goes to the selected file when the component emits click', () => {
    createFileFinder();
    document.querySelector('[data-testid="mock-click-file"]').click();

    expect(goToFile).toHaveBeenCalledWith('abc123');
  });

  it('toggles visibility when the component emits toggle', async () => {
    createFileFinder();
    expect(isFinderVisible()).toBe(false);

    document.querySelector('[data-testid="mock-toggle"]').click();
    await nextTick();

    expect(isFinderVisible()).toBe(true);
  });

  it('passes loading state from the file browser store', () => {
    useFileBrowser().isLoadingFileBrowser = true;

    createFileFinder();

    expect(findFileFinder().dataset.loading).toBe('true');
  });

  it('binds the go-to-file hotkey through a shortcuts extension', async () => {
    createFileFinder();
    const [[Extension]] = addShortcutsExtension.mock.calls;

    new Extension(); // eslint-disable-line no-new
    Mousetrap.trigger('t');
    await nextTick();

    expect(isFinderVisible()).toBe(true);
  });
});
