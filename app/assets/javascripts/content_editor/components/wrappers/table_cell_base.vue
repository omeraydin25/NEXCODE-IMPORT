<script>
import { NodeViewWrapper, NodeViewContent } from '@tiptap/vue-2';

const TABLE_CELL_HEADER = 'th';
const TABLE_CELL_BODY = 'td';

export default {
  name: 'TableCellBaseWrapper',
  components: {
    NodeViewWrapper,
    NodeViewContent,
  },
  props: {
    cellType: {
      type: String,
      validator: (type) => [TABLE_CELL_HEADER, TABLE_CELL_BODY].includes(type),
      required: true,
    },
    editor: {
      type: Object,
      required: true,
    },
    node: {
      type: Object,
      required: true,
    },
    getPos: {
      type: Function,
      required: true,
    },
  },
  methods: {
    dir() {
      const $pos = this.editor.state.doc.resolve(this.getPos());
      const ancestors = Array.from({ length: $pos.depth }, (_, i) => $pos.node($pos.depth - i));
      const dirs = [this.node, ...ancestors].flatMap(({ attrs }) => [
        attrs.htmlAttributes?.dir,
        attrs.section?.htmlAttributes.dir,
      ]);

      return dirs.find(Boolean) ?? 'auto';
    },
  },
};
</script>
<template>
  <node-view-wrapper
    v-bind="node.attrs.htmlAttributes"
    :as="cellType"
    :rowspan="node.attrs.rowspan || 1"
    :colspan="node.attrs.colspan || 1"
    :align="node.attrs.align || 'left'"
    :dir="dir()"
    class="gl-relative !gl-m-0 !gl-p-0"
  >
    <node-view-content
      as="div"
      class="gl-min-w-10 gl-p-5"
      :style="{ 'text-align': node.attrs.align || 'left' }"
    />
  </node-view-wrapper>
</template>
