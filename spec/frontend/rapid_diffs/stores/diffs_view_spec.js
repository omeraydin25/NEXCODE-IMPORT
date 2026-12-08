import { setActivePinia } from 'pinia';
import { createTestingPinia } from '@pinia/testing';
import MockAdapter from 'axios-mock-adapter';
import waitForPromises from 'helpers/wait_for_promises';
import { useDiffsView } from '~/rapid_diffs/stores/diffs_view';
import { useDiffsList } from '~/rapid_diffs/stores/diffs_list';
import { useFileBrowser } from '~/diffs/stores/file_browser';
import { setCookie } from '~/lib/utils/common_utils';
import {
  DIFF_VIEW_COOKIE_NAME,
  TRACKING_CLICK_DIFF_VIEW_SETTING,
  TRACKING_CLICK_SINGLE_FILE_SETTING,
  TRACKING_DIFF_VIEW_INLINE,
  TRACKING_DIFF_VIEW_PARALLEL,
  TRACKING_MULTIPLE_FILES_MODE,
  TRACKING_SINGLE_FILE_MODE,
} from '~/diffs/constants';
import { queueRedisHllEvents } from '~/diffs/utils/queue_events';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { createAlert } from '~/alert';

const defaultState = {
  updateUserEndpoint: '/update',
  streamUrl: '/stream',
};

jest.mock('~/lib/utils/common_utils');
jest.mock('~/diffs/utils/queue_events');
jest.mock('~/alert');

describe('Diffs view store', () => {
  let store;
  let mockAxios;

  beforeEach(() => {
    mockAxios = new MockAdapter(axios);
    mockAxios.onPut(defaultState.updateUserEndpoint).reply(HTTP_STATUS_OK);
    const pinia = createTestingPinia({
      stubActions: false,
      initialState: {
        diffsView: defaultState,
      },
    });
    setActivePinia(pinia);
    store = useDiffsView();
    useDiffsList().reloadDiffs.mockResolvedValue();
  });

  it('has fileByFileMode default state', () => {
    expect(store.fileByFileMode).toBe(false);
    expect(store.singleFileMode).toBe(false);
  });

  describe('#setDiffsStats', () => {
    it('sets diff stats', () => {
      const addedLines = 10;
      const removedLines = 20;
      const diffsCount = 5;
      const realSize = '5';
      store.setDiffsStats({
        diffs_stats: {
          added_lines: addedLines,
          removed_lines: removedLines,
          diffs_count: diffsCount,
          real_size: realSize,
        },
      });
      expect(store.diffsStats).toEqual({ addedLines, removedLines, diffsCount, realSize });
      expect(store.overflow).toBe(null);
    });

    it('sets overflow', () => {
      const addedLines = 10;
      const removedLines = 20;
      const diffsCount = 500;
      const visibleCount = 50;
      const emailPath = '/email';
      const diffPath = '/diff';
      store.setDiffsStats({
        diffs_stats: {
          added_lines: addedLines,
          removed_lines: removedLines,
          diffs_count: diffsCount,
        },
        overflow: {
          visible_count: visibleCount,
          email_path: emailPath,
          diff_path: diffPath,
        },
      });
      expect(store.overflow).toEqual({ visibleCount, emailPath, diffPath });
    });

    it('does not show encoded file paths alert by default', () => {
      store.setDiffsStats({ diffs_stats: {} });
      expect(createAlert).not.toHaveBeenCalled();
    });

    it('shows encoded file paths alert', () => {
      store.setDiffsStats({ diffs_stats: {}, has_encoded_file_paths: true });
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({
          title: 'Some changes are not shown.',
          message: 'Some files cannot be displayed due to their file path encoding.',
          dismissible: false,
          containerSelector: '[data-diffs-list-alert]',
        }),
      );
    });
  });

  describe('#updateDiffView', () => {
    it('calls reloadDiffs on diffsList store', () => {
      const spy = useDiffsList().reloadDiffs.mockResolvedValue();
      store.updateDiffView();
      expect(spy).toHaveBeenCalledWith(`${defaultState.streamUrl}?view=inline&w=0`);
    });
  });

  describe('#updateViewType', () => {
    it('handles switch to parallel view', () => {
      store.updateViewType('parallel');
      expect(useDiffsList().reloadDiffs).toHaveBeenCalledWith(
        `${defaultState.streamUrl}?view=parallel&w=0`,
      );
      expect(setCookie).toHaveBeenCalledWith(DIFF_VIEW_COOKIE_NAME, 'parallel');
      expect(queueRedisHllEvents).toHaveBeenCalledWith([
        TRACKING_CLICK_DIFF_VIEW_SETTING,
        TRACKING_DIFF_VIEW_PARALLEL,
      ]);
      expect(store.viewType).toEqual('parallel');
    });

    it('handles switch to inline view', () => {
      store.updateViewType('inline');
      expect(useDiffsList().reloadDiffs).toHaveBeenCalledWith(
        `${defaultState.streamUrl}?view=inline&w=0`,
      );
      expect(setCookie).toHaveBeenCalledWith(DIFF_VIEW_COOKIE_NAME, 'inline');
      expect(queueRedisHllEvents).toHaveBeenCalledWith([
        TRACKING_CLICK_DIFF_VIEW_SETTING,
        TRACKING_DIFF_VIEW_INLINE,
      ]);
      expect(store.viewType).toEqual('inline');
    });
  });

  describe('#toggleFileByFile', () => {
    it('enables file by file mode', () => {
      store.toggleFileByFile(true);
      expect(store.fileByFileMode).toBe(true);
      expect(store.singleFileMode).toBe(true);
      expect(queueRedisHllEvents).toHaveBeenCalledWith([
        TRACKING_CLICK_SINGLE_FILE_SETTING,
        TRACKING_SINGLE_FILE_MODE,
      ]);
    });

    it('disables file by file mode', () => {
      store.fileByFileMode = true;
      store.singleFileMode = true;
      store.toggleFileByFile(false);
      expect(store.fileByFileMode).toBe(false);
      expect(store.singleFileMode).toBe(false);
      expect(queueRedisHllEvents).toHaveBeenCalledWith([
        TRACKING_CLICK_SINGLE_FILE_SETTING,
        TRACKING_MULTIPLE_FILES_MODE,
      ]);
    });

    it.each([true, false])('starts again from the first file (enabled: %s)', (value) => {
      store.currentFile = { oldPath: 'c.js', newPath: 'c.js' };
      store.toggleFileByFile(value);
      expect(store.currentFile).toBe(null);
    });

    it('persists preference for authenticated users', async () => {
      store.toggleFileByFile(true);
      await waitForPromises();
      expect(
        mockAxios.history.put.some(
          (item) => JSON.parse(item.data).view_diffs_file_by_file === true,
        ),
      ).toBe(true);
    });

    it('does not persist when updateUserEndpoint is undefined', async () => {
      store.updateUserEndpoint = undefined;
      store.toggleFileByFile(true);
      await waitForPromises();
      expect(mockAxios.history.put).toHaveLength(0);
    });

    it('calls loadCurrentFile when enabling', () => {
      useDiffsList().loadSingleFile.mockResolvedValue();
      store.diffFileEndpoint = '/diff_file';
      useFileBrowser().tree = [
        { type: 'blob', filePaths: { old: 'a.js', new: 'a.js' }, fileHash: 'abc' },
      ];
      store.toggleFileByFile(true);
      expect(useDiffsList().loadSingleFile).toHaveBeenCalled();
    });

    it('calls reloadDiffs when disabling', () => {
      store.singleFileMode = true;
      store.toggleFileByFile(false);
      expect(useDiffsList().reloadDiffs).toHaveBeenCalledWith(
        `${defaultState.streamUrl}?view=inline&w=0`,
      );
    });
  });

  describe('#updateShowWhitespace', () => {
    it('handles switch to hide whitespace', () => {
      store.updateShowWhitespace(false);
      expect(useDiffsList().reloadDiffs).toHaveBeenCalledWith(
        `${defaultState.streamUrl}?view=inline&w=1`,
      );
      expect(store.showWhitespace).toEqual(false);
    });

    it('handles switch to show whitespace', () => {
      store.updateShowWhitespace(true);
      expect(useDiffsList().reloadDiffs).toHaveBeenCalledWith(
        `${defaultState.streamUrl}?view=inline&w=0`,
      );
      expect(store.showWhitespace).toEqual(true);
    });

    it('stores setting for authenticated users', async () => {
      store.updateShowWhitespace(true);
      await waitForPromises();
      expect(
        mockAxios.history.put.some(
          (item) => JSON.parse(item.data).show_whitespace_in_diffs === true,
        ),
      ).toBe(true);
    });
  });

  describe('#totalFilesCount', () => {
    it('returns diffs count when real size is not provided', () => {
      store.diffsStats = { diffsCount: 10 };
      expect(store.totalFilesCount).toBe(10);
    });

    it('returns real size when provided so the "+" suffix is preserved', () => {
      store.diffsStats = { diffsCount: 10, realSize: '10+' };
      expect(store.totalFilesCount).toBe('10+');
    });
  });

  describe('file-by-file navigation', () => {
    const files = [
      { type: 'blob', filePaths: { old: 'a.js', new: 'a.js' }, fileHash: 'aaa' },
      { type: 'blob', filePaths: { old: 'b.js', new: 'b.js' }, fileHash: 'bbb' },
      { type: 'blob', filePaths: { old: 'c.js', new: 'c.js' }, fileHash: 'ccc' },
    ];

    beforeEach(() => {
      store.diffFileEndpoint = '/diff_file';
      store.singleFileMode = true;
      useFileBrowser().tree = files;
      useDiffsList().loadSingleFile.mockResolvedValue();
    });

    const loadedFile = (path) => ({
      endpoint: '/diff_file',
      oldPath: path,
      newPath: path,
      viewType: 'inline',
      showWhitespace: true,
    });

    describe('#loadCurrentFile', () => {
      it('loads the current file', () => {
        store.currentFile = { oldPath: 'b.js', newPath: 'b.js' };
        store.loadCurrentFile();
        expect(useDiffsList().loadSingleFile).toHaveBeenCalledWith(loadedFile('b.js'));
      });

      it('loads the first file when there is no current file', () => {
        store.loadCurrentFile();
        expect(useDiffsList().loadSingleFile).toHaveBeenCalledWith(loadedFile('a.js'));
      });

      it('does nothing without files', () => {
        useFileBrowser().tree = [];
        store.loadCurrentFile();
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });
    });

    describe('#goToFile', () => {
      it('makes the file current and loads it', async () => {
        await store.goToFile({ oldPath: 'c.js', newPath: 'c.js' });
        expect(store.currentFile).toEqual({ oldPath: 'c.js', newPath: 'c.js' });
        expect(useDiffsList().loadSingleFile).toHaveBeenCalledWith(loadedFile('c.js'));
      });

      it('does nothing outside single file mode', () => {
        store.singleFileMode = false;
        store.goToFile({ oldPath: 'c.js', newPath: 'c.js' });
        expect(store.currentFile).toBe(null);
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });
    });

    describe('#goToFileByHash', () => {
      it('goes to the file with that hash', async () => {
        await store.goToFileByHash('ccc');
        expect(store.currentFile).toEqual({ oldPath: 'c.js', newPath: 'c.js' });
        expect(store.currentFileIndex).toBe(2);
        expect(useDiffsList().loadSingleFile).toHaveBeenCalledWith(loadedFile('c.js'));
      });

      it('does nothing when no file has that hash', async () => {
        await store.goToFileByHash('missing');
        expect(store.currentFile).toBe(null);
        expect(store.currentFileIndex).toBe(0);
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });
    });

    describe('#setRenderedFile', () => {
      it('makes the file current without loading it', () => {
        store.setRenderedFile({ oldPath: 'c.js', newPath: 'c.js' });
        expect(store.currentFile).toEqual({ oldPath: 'c.js', newPath: 'c.js' });
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });

      it('does nothing outside single file mode', () => {
        store.singleFileMode = false;
        store.setRenderedFile({ oldPath: 'c.js', newPath: 'c.js' });
        expect(store.currentFile).toBe(null);
      });
    });

    describe('#goToNextFile', () => {
      it('advances to the next file', () => {
        store.currentFile = { oldPath: 'a.js', newPath: 'a.js' };
        store.goToNextFile();
        expect(store.currentFile).toEqual({ oldPath: 'b.js', newPath: 'b.js' });
      });

      it('advances from the first file when there is no current file', () => {
        store.goToNextFile();
        expect(store.currentFile).toEqual({ oldPath: 'b.js', newPath: 'b.js' });
      });

      it('does nothing at the last file', () => {
        store.currentFile = { oldPath: 'c.js', newPath: 'c.js' };
        store.goToNextFile();
        expect(store.currentFile).toEqual({ oldPath: 'c.js', newPath: 'c.js' });
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });
    });

    describe('#goToPrevFile', () => {
      it('goes to the previous file', () => {
        store.currentFile = { oldPath: 'c.js', newPath: 'c.js' };
        store.goToPrevFile();
        expect(store.currentFile).toEqual({ oldPath: 'b.js', newPath: 'b.js' });
      });

      it.each`
        scenario                                 | currentFile
        ${'at the first file'}                   | ${{ oldPath: 'a.js', newPath: 'a.js' }}
        ${'when the current file is not listed'} | ${{ oldPath: 'x.js', newPath: 'x.js' }}
      `('does nothing $scenario', ({ currentFile }) => {
        store.currentFile = currentFile;
        store.goToPrevFile();
        expect(store.currentFile).toEqual(currentFile);
        expect(useDiffsList().loadSingleFile).not.toHaveBeenCalled();
      });
    });

    describe('navigation getters', () => {
      it.each`
        currentFile                             | index
        ${null}                                 | ${0}
        ${{ oldPath: 'b.js', newPath: 'b.js' }} | ${1}
        ${{ oldPath: 'x.js', newPath: 'x.js' }} | ${-1}
      `('finds the current file at index $index', ({ currentFile, index }) => {
        store.currentFile = currentFile;
        expect(store.currentFileIndex).toBe(index);
      });

      it('finds the current file by its paths when the list order changes', () => {
        store.currentFile = { oldPath: 'b.js', newPath: 'b.js' };
        useFileBrowser().tree = [files[2], files[1], files[0]];
        expect(store.currentFileNumber).toBe(2);
      });

      it('currentFileNumber is 1-indexed', () => {
        expect(store.currentFileNumber).toBe(1);
      });

      it('hasNextFile is false at the last file', () => {
        store.currentFile = { oldPath: 'c.js', newPath: 'c.js' };
        expect(store.hasNextFile).toBe(false);
      });

      it('hasPrevFile is true when not at the start', () => {
        store.currentFile = { oldPath: 'b.js', newPath: 'b.js' };
        expect(store.hasPrevFile).toBe(true);
        expect(store.hasNextFile).toBe(true);
      });

      it('hasPrevFile is false at the first file', () => {
        expect(store.hasPrevFile).toBe(false);
      });
    });
  });

  describe('active file selection', () => {
    beforeEach(() => {
      useFileBrowser().tree = [
        { type: 'blob', filePaths: { old: 'a.js', new: 'a.js' }, fileHash: 'aaa' },
        { type: 'blob', filePaths: { old: 'b.js', new: 'b.js' }, fileHash: 'bbb' },
      ];
    });

    it('has no current file by default', () => {
      expect(store.currentDiffFileHash).toBe(null);
    });

    it('has no current file in multi-file mode', () => {
      store.currentFile = { oldPath: 'b.js', newPath: 'b.js' };
      expect(store.currentDiffFileHash).toBe(null);
    });

    describe('in single file mode', () => {
      beforeEach(() => {
        store.singleFileMode = true;
      });

      it.each`
        currentFile                             | expected
        ${null}                                 | ${'aaa'}
        ${{ oldPath: 'b.js', newPath: 'b.js' }} | ${'bbb'}
        ${{ oldPath: 'x.js', newPath: 'x.js' }} | ${null}
      `('reports $expected for $currentFile', ({ currentFile, expected }) => {
        store.currentFile = currentFile;
        expect(store.currentDiffFileHash).toBe(expected);
      });
    });
  });

  describe('#updateDiffView in single file mode', () => {
    it('loads current file instead of reloading all diffs', () => {
      store.singleFileMode = true;
      store.diffFileEndpoint = '/diff_file';
      useFileBrowser().tree = [
        { type: 'blob', filePaths: { old: 'a.js', new: 'a.js' }, fileHash: 'aaa' },
      ];
      useDiffsList().loadSingleFile.mockResolvedValue();
      store.updateDiffView();
      expect(useDiffsList().loadSingleFile).toHaveBeenCalled();
      expect(useDiffsList().reloadDiffs).not.toHaveBeenCalled();
    });
  });
});
