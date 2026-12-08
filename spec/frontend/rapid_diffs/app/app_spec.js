import MockAdapter from 'axios-mock-adapter';
import { createTestingPinia } from '@pinia/testing';
import { setHTMLFixture } from 'helpers/fixtures';
import setWindowLocation from 'helpers/set_window_location_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { RapidDiffsFacade } from '~/rapid_diffs/app';
import { initViewSettings } from '~/rapid_diffs/app/view_settings';
import { DiffFile } from '~/rapid_diffs/web_components/diff_file';
import { useDiffsList } from '~/rapid_diffs/stores/diffs_list';
import { pinia } from '~/pinia/instance';
import { initHiddenFilesWarning } from '~/rapid_diffs/app/init_hidden_files_warning';
import { initFileBrowser } from '~/rapid_diffs/app/file_browser';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_INTERNAL_SERVER_ERROR, HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { createAlert } from '~/alert';
import { StreamingError } from '~/rapid_diffs/web_components/streaming_error';
import { useDiffsView } from '~/rapid_diffs/stores/diffs_view';
import { DIFF_FILE_MOUNTED } from '~/rapid_diffs/dom_events';
import { useMockIntersectionObserver } from 'helpers/mock_dom_observer';
import { disableBrokenContentVisibility } from '~/rapid_diffs/app/quirks/content_visibility_fix';
import { useApp } from '~/rapid_diffs/stores/app';

jest.mock('~/lib/graphql');
jest.mock('~/rapid_diffs/app/view_settings');
jest.mock('~/rapid_diffs/app/init_hidden_files_warning');
jest.mock('~/rapid_diffs/app/file_browser');
jest.mock('~/alert');
jest.mock('~/rapid_diffs/app/quirks/content_visibility_fix');

describe('Rapid Diffs App Facade', () => {
  const { trigger } = useMockIntersectionObserver();

  let app;
  let mockAxios;

  const appData = {
    diffsStreamUrl: '/stream',
    reloadStreamUrl: '/reload',
    diffFilesEndpoint: '/diff-files-metadata',
    shouldSortMetadataFiles: true,
    lazy: false,
  };
  const getHiddenFilesWarningTarget = () => document.querySelector('[data-hidden-files-warning]');
  const getDiffFile = () => document.querySelector('diff-file');

  const createApp = (data = {}) => {
    setHTMLFixture(
      `
        <div
          data-rapid-diffs
          data-app-data='${JSON.stringify({ ...appData, ...data })}'
        >
          <diff-file>
            <button>Click me!</button>
          </diff-file>
          <div data-view-settings></div>
          <div data-file-browser></div>
          <div data-file-browser-toggle></div>
          <div data-hidden-files-warning></div>
          <div data-stream-remaining-diffs></div>
          <div data-list-loading></div>
        </div>
      `,
    );
    app = new RapidDiffsFacade();
  };

  beforeAll(() => {
    Object.defineProperty(window, 'customElements', {
      value: { define: jest.fn() },
      writable: true,
    });
  });

  beforeEach(() => {
    createTestingPinia();
    mockAxios = new MockAdapter(axios);
    mockAxios
      .onGet(appData.diffFilesEndpoint)
      .reply(HTTP_STATUS_OK, { diff_files: [], diffs_stats: {} });
    // Waits on the diff files like the real file browser does.
    initFileBrowser.mockImplementation(({ diffFiles }) => diffFiles.then(() => {}));
  });

  afterEach(() => {
    mockAxios.restore();
  });

  it('does not throw error when there are no diffs to compare', () => {
    setHTMLFixture('<div></div>');
    app = new RapidDiffsFacade();

    expect(() => {
      app.init();
    }).not.toThrow();
  });

  it('initializes the app', () => {
    createApp();
    app.init();
    expect(initViewSettings).toHaveBeenCalledWith({
      pinia,
      appData: app.appData,
      target: document.querySelector('[data-view-settings]'),
    });
    expect(window.customElements.define).toHaveBeenCalledWith('diff-file', DiffFile);
    expect(window.customElements.define).toHaveBeenCalledWith(
      'diff-file-mounted',
      expect.any(Function),
    );
    expect(window.customElements.define).toHaveBeenCalledWith('streaming-error', StreamingError);
    expect(initHiddenFilesWarning).toHaveBeenCalledWith(getHiddenFilesWarningTarget());
    expect(disableBrokenContentVisibility).toHaveBeenCalled();
    expect(initFileBrowser).toHaveBeenCalledWith({
      toggleTarget: document.querySelector('[data-file-browser-toggle]'),
      browserTarget: document.querySelector('[data-file-browser]'),
      appData: app.appData,
      diffFiles: expect.anything(),
    });
    expect(useDiffsList().streamRemainingDiffs).toHaveBeenCalledWith(
      '/stream',
      document.querySelector('[data-stream-remaining-diffs]'),
      undefined,
    );
  });

  describe('diffs metadata', () => {
    const diffFiles = [{ file_hash: 'abc' }];
    const stats = {
      diffs_stats: { added_lines: 1, removed_lines: 2, diffs_count: 1, real_size: '1' },
      has_encoded_file_paths: false,
    };

    const expectRestOfAppToInit = () => {
      expect(initViewSettings).toHaveBeenCalled();
      expect(initHiddenFilesWarning).toHaveBeenCalled();
      expect(useDiffsList().streamRemainingDiffs).toHaveBeenCalled();
    };

    it('requests the metadata once', async () => {
      createApp();
      app.init();
      await waitForPromises();

      expect(mockAxios.history.get.map(({ url }) => url)).toEqual(['/diff-files-metadata']);
    });

    it('passes the stats to the diffs view store', async () => {
      mockAxios
        .onGet(appData.diffFilesEndpoint)
        .reply(HTTP_STATUS_OK, { diff_files: diffFiles, ...stats });
      createApp();
      app.init();
      await waitForPromises();

      expect(useDiffsView().setDiffsStats).toHaveBeenCalledWith(stats);
    });

    it('passes the diff files to the file browser', async () => {
      mockAxios
        .onGet(appData.diffFilesEndpoint)
        .reply(HTTP_STATUS_OK, { diff_files: diffFiles, ...stats });
      createApp();
      app.init();

      await expect(initFileBrowser.mock.calls[0][0].diffFiles).resolves.toEqual(diffFiles);
    });

    describe('when the request fails', () => {
      beforeEach(async () => {
        mockAxios.onGet(appData.diffFilesEndpoint).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);
        createApp();
        app.init();
        await waitForPromises();
      });

      it('shows the header and file browser alerts', () => {
        expect(createAlert).toHaveBeenCalledTimes(2);
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Failed to load additional diffs information. Try reloading the page.',
          }),
        );
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Failed to load file browser. Try reloading the page.',
          }),
        );
        expect(useDiffsView().setDiffsStats).not.toHaveBeenCalled();
      });

      it('still initializes the rest of the app', () => {
        expectRestOfAppToInit();
      });
    });

    describe('when the header fails to initialize', () => {
      beforeEach(async () => {
        useDiffsView().setDiffsStats.mockImplementation(() => {
          throw new Error('bad stats');
        });
        createApp();
        app.init();
        await waitForPromises();
      });

      it('shows only the header alert', () => {
        expect(createAlert).toHaveBeenCalledTimes(1);
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Failed to load additional diffs information. Try reloading the page.',
          }),
        );
      });

      it('still gives the file browser its files', async () => {
        await expect(initFileBrowser.mock.calls[0][0].diffFiles).resolves.toEqual([]);
      });

      it('still initializes the rest of the app', () => {
        expectRestOfAppToInit();
      });
    });

    describe('when the file browser fails to initialize', () => {
      beforeEach(async () => {
        initFileBrowser.mockRejectedValue(new Error('broken tree'));
        createApp();
        app.init();
        await waitForPromises();
      });

      it('shows only the file browser alert and still sets the stats', () => {
        expect(createAlert).toHaveBeenCalledTimes(1);
        expect(createAlert).toHaveBeenCalledWith(
          expect.objectContaining({
            message: 'Failed to load file browser. Try reloading the page.',
          }),
        );
        expect(useDiffsView().setDiffsStats).toHaveBeenCalled();
      });

      it('still initializes the rest of the app', () => {
        expectRestOfAppToInit();
      });
    });
  });

  it('streams preloaded remaining diffs', () => {
    const preload = {};
    window.gl.rapidDiffsPreload = preload;
    createApp();
    app.init();
    expect(useDiffsList().streamRemainingDiffs).toHaveBeenCalledWith(
      '/stream',
      document.querySelector('[data-stream-remaining-diffs]'),
      preload,
    );
  });

  it('inits lazy app via streamInitialDiffs', () => {
    // eslint-disable-next-line vue/one-component-per-file
    createApp({ lazy: true });
    app.init();
    expect(useDiffsList().streamInitialDiffs).toHaveBeenCalledWith('/reload');
  });

  describe('goToFile', () => {
    it('loads the file in single file mode', () => {
      createApp();
      useDiffsView().singleFileMode = true;

      app.goToFile('abc123');

      expect(useDiffsView().goToFileByHash).toHaveBeenCalledWith('abc123');
    });

    it('selects the rendered file in multiple files mode', () => {
      const selectFile = jest.fn();
      jest.spyOn(DiffFile, 'findByFileHash').mockReturnValue({ selectFile });
      createApp();

      app.goToFile('abc123');

      expect(DiffFile.findByFileHash).toHaveBeenCalledWith('abc123');
      expect(selectFile).toHaveBeenCalled();
    });

    it('does nothing when the file is not rendered', () => {
      jest.spyOn(DiffFile, 'findByFileHash').mockReturnValue(null);
      createApp();

      expect(() => app.goToFile('missing')).not.toThrow();
    });
  });

  describe('single file mode', () => {
    const initialFile = { old_path: 'old.txt', new_path: 'new.txt' };
    const initSingleFile = async (data = {}) => {
      createApp(data);
      useDiffsView().singleFileMode = true;
      app.init();
      await waitForPromises();
    };

    describe('when the server named the rendered file', () => {
      it('makes that file current and does not load a file', async () => {
        await initSingleFile({ lazy: false, initialFile });

        expect(useDiffsView().setRenderedFile).toHaveBeenCalledWith({
          oldPath: 'old.txt',
          newPath: 'new.txt',
        });
        expect(useDiffsView().loadCurrentFile).not.toHaveBeenCalled();
      });
    });

    describe.each`
      scenario          | lazy
      ${'lazy app'}     | ${true}
      ${'non-lazy app'} | ${false}
    `('when the server rendered no file ($scenario)', ({ lazy }) => {
      it('loads the first file', async () => {
        await initSingleFile({ lazy, initialFile: null });

        expect(useDiffsView().loadCurrentFile).toHaveBeenCalledTimes(1);
        expect(useDiffsView().currentFile).toBe(null);
      });
    });

    it('does not open a file when the file browser fails', async () => {
      initFileBrowser.mockRejectedValue(new Error('broken tree'));
      await initSingleFile({ lazy: false, initialFile: null });

      expect(useDiffsView().loadCurrentFile).not.toHaveBeenCalled();
    });

    it('does not stream diffs', async () => {
      await initSingleFile({ lazy: false, initialFile: null });

      expect(useDiffsList().streamInitialDiffs).not.toHaveBeenCalled();
      expect(useDiffsList().streamRemainingDiffs).not.toHaveBeenCalled();
    });
  });

  it('reports mounted files to the store once per frame', () => {
    createApp();
    app.init();
    const root = document.querySelector('[data-rapid-diffs]');
    ['foo', 'bar'].forEach((id) => {
      const file = document.createElement('diff-file');
      file.id = id;
      root.appendChild(file);
      file.dispatchEvent(new CustomEvent(DIFF_FILE_MOUNTED, { bubbles: true }));
    });
    expect(useDiffsList(pinia).addLoadedFiles).not.toHaveBeenCalled();

    jest.runOnlyPendingTimers();

    expect(useDiffsList(pinia).addLoadedFiles).toHaveBeenCalledTimes(1);
    expect(useDiffsList(pinia).addLoadedFiles).toHaveBeenCalledWith(['foo', 'bar']);
  });

  it('skips sorting', () => {
    // eslint-disable-next-line vue/one-component-per-file
    createApp({ shouldSortMetadataFiles: false });
    app.init();
    expect(app.appData.shouldSortMetadataFiles).toBe(false);
  });

  it('hides the app', () => {
    createApp();
    app.hide();
    expect(useApp().appVisible).toBe(false);
  });

  it('shows the app', () => {
    createApp();
    app.hide();
    app.show();
    expect(useApp().appVisible).toBe(true);
  });

  it('delegates clicks', () => {
    const onClick = jest.fn();
    createApp();
    getDiffFile().onClick = onClick;
    app.init();
    document.querySelector('button').click();
    expect(onClick).toHaveBeenCalled();
  });

  it('delegates visibility', () => {
    const onVisible = jest.fn();
    const onInvisible = jest.fn();
    createApp();
    getDiffFile().onVisible = onVisible;
    getDiffFile().onInvisible = onInvisible;
    app.init();
    app.observe(getDiffFile());
    trigger(getDiffFile(), { entry: { isIntersecting: true, target: getDiffFile() } });
    expect(onVisible).toHaveBeenCalled();
    trigger(getDiffFile(), { entry: { isIntersecting: false, target: getDiffFile() } });
    expect(onInvisible).toHaveBeenCalled();
  });

  describe('appData', () => {
    it('provides legacyFileFragment with line numbers', () => {
      setWindowLocation('#1234567890123456789012345678901234567890_10_20');
      createApp();
      app.init();
      expect(app.appData.legacyFileFragment).toMatchObject({
        fileHash: '1234567890123456789012345678901234567890',
        oldLine: '10',
        newLine: '20',
      });
    });

    it('provides legacyFileFragment without line numbers', () => {
      setWindowLocation('#1234567890123456789012345678901234567890');
      createApp();
      app.init();
      expect(app.appData.legacyFileFragment).toMatchObject({
        fileHash: '1234567890123456789012345678901234567890',
      });
    });
  });
});
