<script>
import { debounce } from 'lodash-es';
import { parseBoolean } from '@gitlab/frontend-utils';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import SafeHtml from '~/vue_shared/directives/safe_html';
import { getParameterByName } from '~/lib/utils/url_utility';
import { __ } from '~/locale';
import { createAlert } from '~/alert';
import Blame from '../source_viewer/components/blame_info.vue';
import { calculateBlameOffset, shouldRender, toggleBlameLineBorders } from '../source_viewer/utils';
import blameDataQuery from '../source_viewer/queries/blame_data.query.graphql';
import ViewerMixin from './mixins';
import {
  HIGHLIGHT_CLASS_NAME,
  HIGHLIGHT_TOP_CLASS_NAME,
  HIGHLIGHT_BOTTOM_CLASS_NAME,
  MAX_BLAME_LINES,
} from './constants';

const HIGHLIGHT_CLASS_NAMES = [
  HIGHLIGHT_CLASS_NAME,
  HIGHLIGHT_TOP_CLASS_NAME,
  HIGHLIGHT_BOTTOM_CLASS_NAME,
];

const rangeStartFor = (line) => Math.floor((line - 1) / MAX_BLAME_LINES) * MAX_BLAME_LINES + 1;

export default {
  name: 'SimpleViewer',
  components: {
    Blame,
  },
  directives: {
    SafeHtml,
  },
  mixins: [ViewerMixin],
  inject: ['blobHash'],
  props: {
    blobPath: {
      type: String,
      required: true,
    },
    shouldPreloadBlame: {
      type: Boolean,
      required: false,
      default: false,
    },
    showBlame: {
      type: Boolean,
      required: false,
      default: false,
    },
    isBlameLinkHidden: {
      type: Boolean,
      required: false,
      default: false,
    },
    projectPath: {
      type: String,
      required: false,
      default: '',
    },
    lineNumbers: {
      type: Number,
      required: true,
    },
    currentRef: {
      type: String,
      required: false,
      default: '',
    },
    blamePath: {
      type: String,
      required: false,
      default: '',
    },
  },
  data() {
    return {
      highlightedLines: [],
      blameData: [],
      isBlameRequestInFlight: false,
    };
  },
  computed: {
    showBlameLink() {
      return !this.isBlameLinkHidden && !this.showBlame;
    },
    blameInfoForRange() {
      return this.blameData.reduce((result, blame, index) => {
        if (shouldRender(this.blameData, index)) {
          result.push({
            ...blame,
            blameOffset: calculateBlameOffset(blame.lineno, index),
          });
        }

        return result;
      }, []);
    },
  },
  watch: {
    shouldPreloadBlame: {
      handler(shouldPreload) {
        if (!shouldPreload) return;
        this.requestBlameInfo();
      },
    },
    showBlame: {
      handler(isVisible) {
        toggleBlameLineBorders(this.blameData, isVisible);
        if (!isVisible) return;

        this.hasBlameRequestFailed = false;
        this.requestBlameInfo();
      },
    },
    blameData: {
      handler(blameData) {
        if (!this.showBlame) return;
        toggleBlameLineBorders(blameData, false);
        toggleBlameLineBorders(blameData, true);
      },
      immediate: true,
    },
  },
  created() {
    this.requestedRangeStarts = new Set();
    this.requestVisibleBlame = debounce(() => {
      if (this.scrollTarget && this.gutterRect().top !== this.scrollTarget.gutterTop) {
        this.scrollTarget = null;
      }
      if (this.showBlame) this.requestBlameInfo();
    }, DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
  },
  mounted() {
    const { hash } = window.location;
    if (hash) {
      this.scrollToLine(hash, true);
    }
    // Captures scrolls of any scrolling ancestor, not only the window.
    document.addEventListener('scroll', this.requestVisibleBlame, { capture: true, passive: true });
    this.requestBlameInfo();
  },
  beforeUnmount() {
    this.isDestroyed = true;
    document.removeEventListener('scroll', this.requestVisibleBlame, { capture: true });
    this.requestVisibleBlame.cancel?.();
  },
  methods: {
    scrollToLine(hash, scroll = false) {
      const lineToHighlight = hash && this.$el.querySelector(hash);
      if (!lineToHighlight) return;

      // The hash targets either the code line (`#LC2`) or the line number (`#L2`);
      // highlight both so the selection reads as one box across the gutter and the
      // code, as it does in the source viewer.
      const lineNumber = lineToHighlight.id.replace(/^LC?/, '');
      const gutter = this.$el.querySelector(`#L${lineNumber}`)?.closest('.diff-line-num');
      const code = this.$el.querySelector(`#LC${lineNumber}`);

      this.highlightedLines.forEach((line) => line.classList.remove(...HIGHLIGHT_CLASS_NAMES));
      this.highlightedLines = [code, gutter].filter(Boolean);
      this.highlightedLines.forEach((line) => line.classList.add(...HIGHLIGHT_CLASS_NAMES));

      if (scroll) {
        this.scrollTarget = { line: Number(lineNumber), gutterTop: this.gutterRect().top };
        lineToHighlight.scrollIntoView({ behavior: 'smooth', block: 'center' });
      }
    },
    gutterRect() {
      return this.$refs.lineNumbers?.getBoundingClientRect() ?? {};
    },
    visibleRangeStarts() {
      // Until the smooth scroll to a linked line settles, the gutter's position, and on long
      // files its height, aren't final yet. The linked line's range is known without them.
      if (this.scrollTarget) return [rangeStartFor(this.scrollTarget.line)];

      const { top, height } = this.gutterRect();
      if (!height) return [1];

      // Every line in this viewer has the same height, so the gutter maps pixels to lines.
      const lineHeight = height / this.lineNumbers;
      const clampLine = (line) => Math.min(Math.max(line, 1), this.lineNumbers);
      const firstLine = clampLine(Math.floor(-top / lineHeight) + 1);
      const lastLine = clampLine(Math.ceil((window.innerHeight - top) / lineHeight));

      const starts = [];
      for (let start = rangeStartFor(firstLine); start <= lastLine; start += MAX_BLAME_LINES) {
        starts.push(start);
      }
      return starts;
    },
    async requestBlameInfo() {
      if (this.isBlameRequestInFlight || this.isDestroyed || this.hasBlameRequestFailed) return;
      if (!this.showBlame && !this.shouldPreloadBlame) return;

      const fromLine = this.visibleRangeStarts().find(
        (start) => !this.requestedRangeStarts.has(start),
      );
      if (!fromLine) return;

      this.isBlameRequestInFlight = true;
      this.requestedRangeStarts.add(fromLine);
      let succeeded = false;
      try {
        const { data } = await this.$apollo.query({
          query: blameDataQuery,
          variables: {
            ref: this.currentRef,
            fullPath: this.projectPath,
            filePath: this.blobPath,
            fromLine,
            toLine: fromLine + MAX_BLAME_LINES - 1,
            ignoreRevs: parseBoolean(getParameterByName('ignore_revs')),
          },
        });

        const blob = data?.project?.repository?.blobs?.nodes[0];
        const blameGroups = blob?.blame?.groups;
        if (blameGroups) {
          // Ranges arrive in scroll order; `shouldRender` expects groups in line order.
          this.blameData.push(...blameGroups);
          this.blameData.sort((a, b) => a.lineno - b.lineno);
        }
        succeeded = true;
      } catch (error) {
        if (this.isDestroyed) return;
        this.requestedRangeStarts.delete(fromLine);
        this.hasBlameRequestFailed = true;
        const errorMessage =
          error.graphQLErrors?.[0]?.message ||
          __('Unable to load blame information. Please try again.');
        createAlert({
          message: errorMessage,
          parent: this.$refs.fileContent?.parentElement,
          dismissible: false,
          captureError: true,
          error,
        });
      } finally {
        this.isBlameRequestInFlight = false;
      }

      // A preload fetches one range; the rest waits for blame to be shown.
      if (succeeded && this.showBlame) this.requestBlameInfo();
    },
  },
};
</script>
<template>
  <div>
    <div class="flash-container gl-mb-3"></div>
    <div
      ref="fileContent"
      class="file-content code code-syntax-highlight-theme js-syntax-highlight gl-flex"
    >
      <blame
        v-if="showBlame && blameInfoForRange.length"
        :blame-info="blameInfoForRange"
        :project-path="projectPath"
      />
      <div ref="lineNumbers" class="line-numbers !gl-px-0">
        <div v-for="line in lineNumbers" :key="line" class="diff-line-num line-links gl-flex">
          <a
            v-if="showBlameLink"
            class="file-line-blame -gl-mx-2 gl-select-none !gl-shadow-none"
            :href="`${blamePath}#L${line}`"
          ></a>
          <a
            :id="`L${line}`"
            :key="line"
            class="file-line-num gl-select-none !gl-shadow-none"
            :href="`#L${line}`"
            :data-line-number="line"
            @click="scrollToLine(`#LC${line}`)"
          >
            {{ line }}
          </a>
        </div>
      </div>
      <div class="blob-content gl-flex gl-w-full gl-flex-col gl-overflow-y-auto">
        <pre
          class="code highlight !gl-p-0"
        ><code v-safe-html="content" :data-blob-hash="blobHash"></code></pre>
      </div>
    </div>
  </div>
</template>
