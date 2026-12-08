<script>
import { BubbleMenuPlugin } from '@tiptap/extension-bubble-menu';

export default {
  name: 'BubbleMenu',
  inject: ['tiptapEditor'],
  props: {
    ariaLabel: {
      type: String,
      required: false,
      default: undefined,
    },
    pluginKey: {
      type: String,
      required: true,
    },
    shouldShow: {
      type: Function,
      required: true,
    },
    tippyOptions: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  emits: ['hidden', 'show'],
  data() {
    return {
      menuVisible: false,
    };
  },
  async mounted() {
    await this.$nextTick();

    this.tiptapEditor.registerPlugin(
      BubbleMenuPlugin({
        pluginKey: this.pluginKey,
        editor: this.tiptapEditor,
        element: this.$el,
        shouldShow: this.shouldShow,
        tippyOptions: {
          ...this.tippyOptions,
          onShow: (...args) => {
            this.$emit('show', ...args);
            this.menuVisible = true;
            this.observeEditorResize(args[0]);
          },
          onHidden: (...args) => {
            this.$emit('hidden', ...args);
            this.menuVisible = false;
            this.resizeObserver?.disconnect();
          },
          popperOptions: {
            strategy: 'absolute',
          },
          maxWidth: '400px',
          // The tippy reference is the role-less editor wrapper, where `aria-expanded` is invalid.
          aria: { ...this.tippyOptions.aria, expanded: false },
        },
      }),
    );
  },

  beforeUnmount() {
    this.resizeObserver?.disconnect();
    this.tiptapEditor.unregisterPlugin(this.pluginKey);
  },
  methods: {
    observeEditorResize(tippyInstance) {
      this.resizeObserver?.disconnect();
      this.resizeObserver = new ResizeObserver(() => tippyInstance.popperInstance?.update());
      this.resizeObserver.observe(this.tiptapEditor.view.dom);
    },
  },
};
</script>
<template>
  <div :aria-label="ariaLabel">
    <slot v-if="menuVisible"></slot>
  </div>
</template>
