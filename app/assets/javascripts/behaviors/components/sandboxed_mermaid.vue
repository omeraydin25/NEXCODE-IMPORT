<script>
import {
  getSandboxFrameSrc,
  getIframeHeightFromMessage,
  getNaturalWidthFromMessage,
  openLinkFromMessage,
  BUFFER_IFRAME_HEIGHT,
  SANDBOX_ATTRIBUTES,
} from '../markdown/render_sandboxed_mermaid';

export default {
  name: 'SandboxedMermaid',

  props: {
    source: {
      type: String,
      required: true,
    },
  },

  data() {
    return {
      iframeHeight: BUFFER_IFRAME_HEIGHT,
      naturalWidth: null,
    };
  },

  computed: {
    iframeStyle() {
      // `--mermaid-natural-width` is read in framework/typography.scss
      return this.naturalWidth === null
        ? null
        : { '--mermaid-natural-width': `${this.naturalWidth}px` };
    },
  },

  watch: {
    source() {
      this.updateDiagram();
    },
  },

  mounted() {
    window.addEventListener('message', this.onPostMessage, false);
  },

  unmounted() {
    window.removeEventListener('message', this.onPostMessage);
  },

  methods: {
    onPostMessage(event) {
      const container = this.$refs.diagramContainer;

      if (event.origin !== 'null' || event.source !== container?.contentWindow) {
        return;
      }

      if (openLinkFromMessage(event.data)) {
        return;
      }

      const height = getIframeHeightFromMessage(event.data);
      if (height === null) {
        return;
      }

      this.iframeHeight = height;
      this.naturalWidth = getNaturalWidthFromMessage(event.data);
    },

    updateDiagram() {
      const container = this.$refs.diagramContainer;

      // Potential risk associated with '*' discussed in below thread
      // https://gitlab.com/gitlab-org/gitlab/-/merge_requests/74414#note_735183398
      container.contentWindow?.postMessage({ source: this.source, proxiedUrls: null }, '*');
    },
  },

  sandboxFrameSrc: getSandboxFrameSrc(),
  sandboxAttributes: SANDBOX_ATTRIBUTES,
};
</script>
<template>
  <iframe
    ref="diagramContainer"
    :src="$options.sandboxFrameSrc"
    :sandbox="$options.sandboxAttributes"
    frameborder="0"
    scrolling="no"
    width="100%"
    :height="iframeHeight"
    :style="iframeStyle"
    @load="updateDiagram"
  >
  </iframe>
</template>
