import { uniqueId } from 'lodash-es';
import {
  LEGACY_FALLBACKS,
  LINES_PER_CHUNK,
  ROUGE_TO_HLJS_LANGUAGE_MAP,
} from '~/highlight_js/constants';
import { EVENT_ACTION, EVENT_LABEL_FALLBACK } from '~/blob/components/source_viewer/constants';
import { splitByLineBreaks, splitIntoChunks } from '~/highlight_js/workers/highlight_utils';
import languageLoader from '~/content_editor/services/highlight_js_language_loader';
import Tracking from '~/tracking';
import axios from '~/lib/utils/axios_utils';
import { TEXT_FILE_TYPE, FILE_EXTENSION_MAPPING_HLJS } from '../constants';

const PLAINTEXT_LANGUAGE = 'plaintext';

// Browsers don't draw elements wider than about 17.9M px (Firefox) or 33.5M px (Chrome),
// so longer lines render blank. This leaves margin for wider fonts.
const MAX_LINE_LENGTH = 1000000;

const hasLineLongerThan = (text, maxLength) => {
  let lineStart = 0;
  while (lineStart < text.length) {
    const newline = text.indexOf('\n', lineStart);
    const lineEnd = newline === -1 ? text.length : newline;
    if (lineEnd - lineStart > maxLength) return true;
    lineStart = lineEnd + 1;
  }
  return false;
};

/*
 * This mixin is intended to be used as an interface between our highlight worker and Vue components
 */
export default {
  HLJS_MAX_SIZE: 2000000, // 2MB
  mixins: [Tracking.mixin()],
  inject: {
    highlightWorker: { default: null },
  },
  data() {
    return {
      chunks: [],
      hasTooLongLine: false,
      fullContentLineCount: 0,
      highlightRequestId: null,
    };
  },
  beforeUnmount() {
    this.highlightRequestId = null;
    if (this.highlightWorker?.onmessage === this.handleWorkerMessage) {
      this.highlightWorker.onmessage = null;
    }
  },
  methods: {
    trackViewSource(label, language) {
      this.track(EVENT_ACTION, { label, property: language });
    },
    isUnsupportedLanguage(language) {
      const mappedLanguage = ROUGE_TO_HLJS_LANGUAGE_MAP[language];
      const supportedLanguages = Object.keys(languageLoader);
      const isUnsupportedLanguage = !supportedLanguages.includes(mappedLanguage);

      return LEGACY_FALLBACKS.includes(language) || isUnsupportedLanguage;
    },
    handleUnsupportedLanguage(language) {
      this.trackViewSource(EVENT_LABEL_FALLBACK, language);
      this?.onError();
    },
    async handleLFSBlob({ externalStorageUrl, rawPath, rawSize }, language) {
      const requestId = this.highlightRequestId;
      await axios
        .get(externalStorageUrl || rawPath)
        .then(({ data }) => {
          if (requestId !== this.highlightRequestId) return;
          if (this.checkLineLength(data, rawSize)) return;
          this.fullContentLineCount = splitByLineBreaks(data).length;
          this.instructWorker(data, language);
        })
        .catch(() => {
          if (requestId === this.highlightRequestId) this.$emit('error');
        });
    },
    // Smaller files still draw their longest line, so they keep rendering as before
    checkLineLength(content, rawSize) {
      this.hasTooLongLine =
        rawSize >= this.$options.HLJS_MAX_SIZE && hasLineLongerThan(content, MAX_LINE_LENGTH);
      return this.hasTooLongLine;
    },
    initHighlightWorker(blob, isUsingLfs) {
      this.highlightRequestId = uniqueId('highlight-');
      const { rawTextBlob, name, fileType, simpleViewer, rawSize } = blob;
      let { language } = blob;

      const fileExtensionOverride = name
        ? Object.keys(FILE_EXTENSION_MAPPING_HLJS).find((extension) =>
            name.toLowerCase().endsWith(extension.toLowerCase()),
          )
        : undefined;

      if (fileExtensionOverride) {
        language = FILE_EXTENSION_MAPPING_HLJS[fileExtensionOverride];
      }

      if (simpleViewer?.fileType !== TEXT_FILE_TYPE) return;

      // The worker is null when the browser refused to construct it; use the legacy viewer.
      if (!this.highlightWorker) {
        this.onError?.();
        return;
      }

      if (this.isUnsupportedLanguage(language)) {
        this.handleUnsupportedLanguage(language);
        return;
      }

      // Files this large only render after "Load it anyway". Token spans for that much content
      // freeze the tab when sanitized and laid out, so only wrap lines, like Rouge's plain fallback.
      // `rawSize` is the LFS object's size, where `size` would be the pointer's.
      if (rawSize >= this.$options.HLJS_MAX_SIZE) language = PLAINTEXT_LANGUAGE;

      this.highlightWorker.onmessage = this.handleWorkerMessage;

      if (isUsingLfs) {
        this.handleLFSBlob(blob, language);
        return;
      }

      if (this.checkLineLength(rawTextBlob, rawSize)) return;

      /*
       * We want to start rendering content as soon as possible, but highlighting large amounts of
       * content can take long, so we render the content in phases:
       *
       * 1. `splitIntoChunks` with the first 70 lines of raw text.
       *     This ensures that we start rendering raw content in the DOM as soon as we can so that
       *     the user can see content as fast as possible (improves perceived performance and LCP).
       * 2. `instructWorker` to start highlighting the first 70 lines.
       *     This ensures that we display highlighted** content to the user as fast as possible
       *     (improves perceived performance and makes the first 70 lines look nice).
       * 3. `instructWorker` to start highlighting all the content.
       *     This is the longest task. It ensures that we highlight all content, since the first 70
       *     lines are already rendered, this can happen in the background.
       */

      const lines = splitByLineBreaks(rawTextBlob);
      this.fullContentLineCount = lines.length;

      // Render the first 70 lines (raw text) ASAP, this improves perceived performance and LCP.
      const firstSeventyLines = lines.slice(0, LINES_PER_CHUNK).join('\n');

      this.chunks = splitIntoChunks(language, firstSeventyLines);

      // Instruct the worker to highlight the first 70 lines ASAP, this improves perceived performance.
      this.instructWorker(firstSeventyLines, language);

      // Instruct the worker to start highlighting all lines in the background.
      this.instructWorker(rawTextBlob, language, fileType);
    },
    handleWorkerMessage({ data: { requestId, chunks } }) {
      if (!this.highlightRequestId || requestId !== this.highlightRequestId) return;
      // If the current length of chunks is bigger, it means we've highlighted the whole file already, so nothing to be done here
      if (chunks.length < this.chunks.length) return;
      this.chunks = chunks;
      this.highlightHash(); // highlight the line if a line number hash is present in the URL

      // Files of 70 lines or fewer get the same chunk count from both replies, so compare lines
      if (this.isFullContent(chunks)) {
        this.$nextTick(() => {
          if (requestId === this.highlightRequestId) this.onFullContentHighlighted?.();
        });
      }
    },
    isFullContent(chunks) {
      const totalLines = chunks.reduce((sum, chunk) => sum + chunk.totalLines, 0);
      return totalLines === this.fullContentLineCount;
    },
    instructWorker(content, language, fileType) {
      this.highlightWorker.postMessage({
        requestId: this.highlightRequestId,
        content,
        language,
        fileType,
      });
    },
    highlightHash() {
      const { hash } = this.$route;
      if (!hash) return;

      const [fromLineNumber, toLineNumber] = hash.substring(hash.indexOf('L') + 1).split('-');
      const isInRange = ({ startingFrom, totalLines }, lineNumber) =>
        startingFrom <= lineNumber && startingFrom + totalLines >= lineNumber;

      this.chunks.map((chunk) => {
        const formattedChunk = chunk;
        const totalLineSpan = chunk.startingFrom + chunk.totalLines;
        if (
          fromLineNumber >= chunk.startingFrom ||
          totalLineSpan <= toLineNumber ||
          isInRange(chunk, toLineNumber)
        ) {
          formattedChunk.isHighlighted = true; // Make the chunk containing the line number visible
        }

        return formattedChunk;
      });
    },
  },
};
