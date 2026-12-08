<script>
import { GlAlert } from '@gitlab/ui';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import { handleLocationHash } from '~/lib/utils/common_utils';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import DetailLayoutSkeleton from '~/vue_shared/components/detail_layout_skeleton.vue';
import SafeHtml from '~/vue_shared/directives/safe_html';
import { __ } from '~/locale';
import { getHeadingsFromDOM } from '~/content_editor/services/table_of_contents_utils';
import { scaleTablesForPrint, resetScrollForPrint } from '../utils/print_table_scale';

export default {
  name: 'WikiContent',
  components: {
    GlAlert,
    DetailLayoutSkeleton,
  },
  directives: {
    SafeHtml,
  },

  inject: ['contentApi'],
  emits: ['headings', 'loading'],
  data() {
    return {
      content: '',
      isLoadingContent: false,
      loadingContentFailed: false,
    };
  },
  watch: {
    isLoadingContent(value) {
      this.$emit('loading', value);
    },
  },
  mounted() {
    this.loadWikiContent();
    window.addEventListener('beforeprint', this.onBeforePrint);
    window.addEventListener('afterprint', this.onAfterPrint);
  },
  beforeUnmount() {
    window.removeEventListener('beforeprint', this.onBeforePrint);
    window.removeEventListener('afterprint', this.onAfterPrint);
  },
  methods: {
    onBeforePrint() {
      if (!this.$refs.content) return;

      scaleTablesForPrint(this.$refs.content);
      this.restoreTableScroll = resetScrollForPrint(this.$refs.content);
    },
    onAfterPrint() {
      if (!this.restoreTableScroll) return;

      this.restoreTableScroll();
      this.restoreTableScroll = null;
    },
    async loadWikiContent() {
      this.loadingContentFailed = false;
      this.isLoadingContent = true;

      try {
        const {
          data: { content },
        } = await axios.get(this.contentApi, { params: { render_html: true } });
        this.content = content;
        this.isLoadingContent = false;

        this.$nextTick()
          .then(() => {
            renderGFM(this.$refs.content);
            handleLocationHash();

            this.$emit('headings', getHeadingsFromDOM(this.$refs.content));
          })
          .catch(() => {
            createAlert({
              message: __('The content for this wiki page failed to render.'),
            });
          });
      } catch (e) {
        this.isLoadingContent = false;
        this.loadingContentFailed = true;
      }
    },
  },
};
</script>
<template>
  <div>
    <div v-if="isLoadingContent" key="loading" role="status" class="wiki-content-placeholder">
      <span class="gl-sr-only">{{ __('Loading') }}</span>
      <detail-layout-skeleton />
    </div>
    <gl-alert
      v-else-if="loadingContentFailed"
      class="wiki-content-placeholder"
      :dismissible="false"
      variant="danger"
      :primary-button-text="__('Retry')"
      @primary-action="loadWikiContent"
    >
      {{ __('The content for this wiki page failed to load. To fix this error, reload the page.') }}
    </gl-alert>
    <div
      v-else-if="!loadingContentFailed && !isLoadingContent"
      ref="content"
      v-safe-html="content"
      data-testid="wiki-page-content"
      class="js-wiki-page-content md md-readable-width"
    ></div>
  </div>
</template>
