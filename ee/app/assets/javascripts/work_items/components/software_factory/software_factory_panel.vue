<script>
import { GlIcon } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import { SOFTWARE_FACTORY_TITLE } from 'ee/ai/duo_agents_platform/pages/software_factory/constants';
import SoftwareFactoryContent from './software_factory_content.vue';

export default {
  name: 'SoftwareFactoryPanel',
  components: {
    DynamicPanel,
    GlIcon,
    MountingPortal,
    SoftwareFactoryContent,
  },
  props: {
    open: {
      type: Boolean,
      required: true,
    },
    focusOnOpen: {
      type: Boolean,
      required: false,
      default: false,
    },
    workItem: {
      type: Object,
      required: true,
    },
  },
  emits: ['close'],
  watch: {
    open: {
      immediate: true,
      async handler(open) {
        if (!open) {
          document.removeEventListener('keydown', this.handleKeydown);
          return;
        }

        document.addEventListener('keydown', this.handleKeydown);
        if (this.focusOnOpen) {
          await this.$nextTick();
          this.$refs.title?.focus();
        }
      },
    },
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this.handleKeydown);
  },
  methods: {
    hasPriorEscapeHandler() {
      const active = document.activeElement;

      return (
        document.body.classList.contains('modal-open') ||
        document.body.classList.contains('image-lightbox-open') ||
        active?.closest('.js-editor') != null ||
        active?.closest('[contenteditable]:not([contenteditable="false"])') != null ||
        active?.tagName === 'INPUT' ||
        active?.tagName === 'TEXTAREA'
      );
    },
    handleKeydown({ key }) {
      if (key === 'Escape' && !this.hasPriorEscapeHandler()) {
        this.$emit('close');
      }
    },
  },
  SOFTWARE_FACTORY_TITLE,
};
</script>

<template>
  <mounting-portal v-if="open" mount-to="#contextual-panel-portal" append>
    <dynamic-panel
      class="contextual-panel-narrow"
      data-testid="software-factory-panel"
      @close="$emit('close')"
    >
      <template #header>
        <h2
          ref="title"
          tabindex="-1"
          class="panel-header-inner-text gl-m-0 gl-items-center"
          data-testid="software-factory-panel-title"
        >
          <gl-icon name="flow-ai" />
          {{ $options.SOFTWARE_FACTORY_TITLE }}
        </h2>
      </template>
      <software-factory-content class="gl-mt-4" :work-item="workItem" />
    </dynamic-panel>
  </mounting-portal>
</template>
