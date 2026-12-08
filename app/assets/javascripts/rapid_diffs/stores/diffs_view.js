import { defineStore } from 'pinia';
import { historyPushState, setCookie } from '~/lib/utils/common_utils';
import {
  DIFF_VIEW_COOKIE_NAME,
  INLINE_DIFF_VIEW_TYPE,
  TRACKING_CLICK_DIFF_VIEW_SETTING,
  TRACKING_CLICK_SINGLE_FILE_SETTING,
  TRACKING_DIFF_VIEW_INLINE,
  TRACKING_DIFF_VIEW_PARALLEL,
  TRACKING_MULTIPLE_FILES_MODE,
  TRACKING_SINGLE_FILE_MODE,
} from '~/diffs/constants';
import { queueRedisHllEvents } from '~/diffs/utils/queue_events';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import axios from '~/lib/utils/axios_utils';
import { useDiffsList } from '~/rapid_diffs/stores/diffs_list';
import { blobPathsKey, useFileBrowser } from '~/diffs/stores/file_browser';
import { createAlert } from '~/alert';
import { ENCODED_FILE_PATHS_TITLE, ENCODED_FILE_PATHS_MESSAGE } from '~/diffs/i18n';

const toFile = (entry) =>
  entry ? { oldPath: entry.filePaths.old, newPath: entry.filePaths.new } : null;

export const useDiffsView = defineStore('diffsView', {
  state() {
    return {
      viewType: INLINE_DIFF_VIEW_TYPE,
      showWhitespace: true,
      fileByFileMode: false,
      singleFileMode: false,
      currentFile: null,
      updateUserEndpoint: undefined,
      diffFileEndpoint: undefined,
      streamUrl: undefined,
      diffsStats: null,
      overflow: null,
    };
  },
  actions: {
    setDiffsStats(data) {
      const {
        added_lines: addedLines,
        removed_lines: removedLines,
        diffs_count: diffsCount,
        real_size: realSize,
      } = data.diffs_stats;
      this.diffsStats = {
        addedLines,
        removedLines,
        diffsCount,
        realSize,
      };
      if (data.overflow) {
        const {
          visible_count: visibleCount,
          email_path: emailPath,
          diff_path: diffPath,
        } = data.overflow || {};
        this.overflow = {
          visibleCount,
          emailPath,
          diffPath,
        };
      } else {
        this.overflow = null;
      }
      if (data.has_encoded_file_paths) {
        createAlert({
          title: ENCODED_FILE_PATHS_TITLE,
          message: ENCODED_FILE_PATHS_MESSAGE,
          dismissible: false,
          parent: document.querySelector('[data-rapid-diffs]'),
          containerSelector: '[data-diffs-list-alert]',
        });
      }
    },
    updateDiffView() {
      if (this.singleFileMode) {
        this.loadCurrentFile();
        return;
      }
      useDiffsList().reloadDiffs(mergeUrlParams(this.requestParams, this.streamUrl));
    },
    loadCurrentFile() {
      const file = this.currentFile ?? toFile(useFileBrowser().flatBlobsList[0]);
      if (!file) return undefined;
      return useDiffsList().loadSingleFile({
        endpoint: this.diffFileEndpoint,
        ...file,
        viewType: this.viewType,
        showWhitespace: this.showWhitespace,
      });
    },
    goToFile({ oldPath, newPath }) {
      if (!this.singleFileMode) return undefined;
      this.currentFile = { oldPath, newPath };
      return this.loadCurrentFile();
    },
    goToFileByHash(fileHash) {
      const entry = useFileBrowser().flatBlobsList.find((item) => item.fileHash === fileHash);
      if (!entry) return undefined;
      return this.goToFile(toFile(entry));
    },
    // the page already shows this file, so it isn't loaded again
    setRenderedFile({ oldPath, newPath }) {
      if (!this.singleFileMode) return;
      this.currentFile = { oldPath, newPath };
    },
    goToNextFile() {
      const next = useFileBrowser().flatBlobsList[this.currentFileIndex + 1];
      if (next) this.goToFile(toFile(next));
    },
    goToPrevFile() {
      const prev = useFileBrowser().flatBlobsList[this.currentFileIndex - 1];
      if (prev) this.goToFile(toFile(prev));
    },
    updateViewType(view) {
      this.viewType = view;
      setCookie(DIFF_VIEW_COOKIE_NAME, view);
      queueRedisHllEvents([
        TRACKING_CLICK_DIFF_VIEW_SETTING,
        view === INLINE_DIFF_VIEW_TYPE ? TRACKING_DIFF_VIEW_INLINE : TRACKING_DIFF_VIEW_PARALLEL,
      ]);
      historyPushState(mergeUrlParams({ view }, window.location.href));
      this.updateDiffView();
    },
    toggleFileByFile(value) {
      this.fileByFileMode = value;
      this.singleFileMode = value;
      this.currentFile = null;
      queueRedisHllEvents([
        TRACKING_CLICK_SINGLE_FILE_SETTING,
        value ? TRACKING_SINGLE_FILE_MODE : TRACKING_MULTIPLE_FILES_MODE,
      ]);
      if (this.updateUserEndpoint) {
        axios.put(this.updateUserEndpoint, { view_diffs_file_by_file: value });
      }
      this.updateDiffView();
    },
    updateShowWhitespace(value) {
      this.showWhitespace = value;
      // whitespace setting persists only for authenticated users
      if (this.updateUserEndpoint) {
        // we don't have to wait for the setting to be saved since whitespace param is passed explicitly
        axios.put(this.updateUserEndpoint, { show_whitespace_in_diffs: value });
      }
      this.updateDiffView();
    },
  },
  getters: {
    requestParams() {
      // w: '1' means ignore whitespace, app/helpers/diff_helper.rb#hide_whitespace?
      return { view: this.viewType, w: this.showWhitespace ? '0' : '1' };
    },
    totalFilesCount() {
      return this.diffsStats?.realSize ?? this.diffsStats?.diffsCount;
    },
    currentFileNumber() {
      return this.currentFileIndex + 1;
    },
    // no current file means single file mode shows the first one
    currentFileIndex() {
      if (!this.currentFile) return 0;
      const { oldPath, newPath } = this.currentFile;
      return useFileBrowser().blobIndexByPaths.get(blobPathsKey(oldPath, newPath)) ?? -1;
    },
    currentDiffFileHash() {
      if (!this.singleFileMode) return null;
      return useFileBrowser().flatBlobsList[this.currentFileIndex]?.fileHash ?? null;
    },
    hasNextFile() {
      return this.currentFileIndex < useFileBrowser().flatBlobsList.length - 1;
    },
    hasPrevFile() {
      return this.currentFileIndex > 0;
    },
  },
});
