<script>
import { debounce } from 'lodash-es';
import { NodeViewWrapper, NodeViewContent } from '@tiptap/vue-2';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';
import { MEDIA_PARAGRAPH_CLASS } from '~/behaviors/markdown/mark_media_paragraphs';
import EditorStateObserver from '../editor_state_observer.vue';

const quickActionRegex = /^\/\w+/;
const MEDIA_NODE_TYPES = ['image', 'video', 'drawioDiagram', 'iframe'];

export default {
  name: 'ParagraphWrapper',
  components: {
    NodeViewWrapper,
    NodeViewContent,
    EditorStateObserver,
  },
  inject: ['contentEditor'],
  props: {
    node: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      hasQuickAction: false,
      quickActionExplanation: '',
    };
  },
  computed: {
    hasQuickActionExplanation() {
      return this.hasQuickAction && this.quickActionExplanation;
    },
    isMediaOnly() {
      return (
        this.node.childCount === 1 && MEDIA_NODE_TYPES.includes(this.node.firstChild.type.name)
      );
    },
  },
  async mounted() {
    this.updateQuickActionExplanation = debounce(
      this.updateQuickActionExplanation,
      DEFAULT_DEBOUNCE_AND_THROTTLE_MS,
    );
  },
  MEDIA_PARAGRAPH_CLASS,
  methods: {
    async updateNodeView() {
      const parent = this.$el.parentElement;
      const isRootElement = parent?.classList.contains('ProseMirror') || !parent?.parentElement;
      const content = this.contentEditor.serializer.serialize({ doc: this.node.content }) || '';

      this.hasQuickAction = isRootElement && quickActionRegex.test(content);
      if (!this.hasQuickAction) return;

      await this.updateQuickActionExplanation(content);
    },

    async updateQuickActionExplanation(content) {
      this.quickActionExplanation = await this.contentEditor.explainQuickAction(content.trim());
    },
  },
};
</script>
<template>
  <editor-state-observer @transaction="updateNodeView">
    <node-view-wrapper
      :class="{
        'gl-flex gl-items-baseline': hasQuickActionExplanation,
        [$options.MEDIA_PARAGRAPH_CLASS]: isMediaOnly,
      }"
    >
      <node-view-content ref="nodeViewContent" as="p" />
      <span
        v-if="hasQuickActionExplanation"
        class="gl-text-sm gl-italic gl-text-subtle"
        contenteditable="false"
      >
        &nbsp;&middot; {{ quickActionExplanation }}</span
      >
    </node-view-wrapper>
  </editor-state-observer>
</template>
