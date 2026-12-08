<script>
import AccessiblePanelResizer from '~/vue_shared/components/accessible_panel_resizer.vue';

export default {
  name: 'PanelSidebarResizer',
  components: {
    AccessiblePanelResizer,
  },
  props: {
    initialWidth: {
      type: Number,
      required: true,
    },
    defaultWidth: {
      type: Number,
      required: true,
    },
    minWidth: {
      type: Number,
      required: true,
    },
    maxWidth: {
      type: Number,
      required: true,
    },
    resizeLabel: {
      type: String,
      required: true,
    },
  },
  emits: ['input', 'resize-start', 'resize-end'],
  data() {
    return {
      width: this.initialWidth,
    };
  },
  methods: {
    // A reset emits `null`, so the layout can forget the remembered width
    updateWidth(width) {
      this.width = width ?? this.defaultWidth;
      this.$emit('input', width);
    },
  },
};
</script>

<template>
  <accessible-panel-resizer
    :value="width"
    :default-size="defaultWidth"
    :min-size="minWidth"
    :max-size="maxWidth"
    side="right"
    :aria-label="resizeLabel"
    custom-class="gl-hidden @lg/content-panels:gl-block"
    data-testid="panel-sidebar-resizer"
    @input="updateWidth"
    @resize-start="$emit('resize-start')"
    @resize-end="$emit('resize-end')"
  />
</template>
