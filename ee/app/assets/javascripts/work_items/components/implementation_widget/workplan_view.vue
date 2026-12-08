<script>
import { GlButton, GlEmptyState, GlLoadingIcon } from '@gitlab/ui';
import emptyStateSvg from '@gitlab/svgs/dist/illustrations/status/status-new-sm.svg';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import { destroyImageLightbox } from '~/behaviors/markdown/render_image_lightbox';
import SafeHtml from '~/vue_shared/directives/safe_html';
import WorkplanAvailabilityPopover from './workplan_availability_popover.vue';
import WorkplanSkeleton from './workplan_skeleton.vue';

export default {
  name: 'WorkplanView',
  directives: {
    SafeHtml,
  },
  components: {
    GlButton,
    GlEmptyState,
    GlLoadingIcon,
    WorkplanAvailabilityPopover,
    WorkplanSkeleton,
  },
  emptyStateSvg,
  props: {
    generationDisabledReason: {
      type: String,
      required: true,
    },
    isLoading: {
      type: Boolean,
      required: true,
    },
    canUpdate: {
      type: Boolean,
      required: true,
    },
    savedContent: {
      type: String,
      required: true,
    },
    savedContentHtml: {
      type: String,
      required: true,
    },
    isFlowActive: {
      type: Boolean,
      required: false,
      default: false,
    },
    canStartWorkplan: {
      type: Boolean,
      required: true,
    },
    // The Software Factory writes the workplan of its work items.
    isInSoftwareFactory: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['start-edit', 'generate'],
  data() {
    return {
      hasShownLoading: false,
    };
  },
  computed: {
    isRegenerating() {
      return this.isFlowActive && this.hasSavedContent;
    },
    hasSavedContent() {
      return Boolean(this.savedContent);
    },
  },
  watch: {
    isLoading: {
      handler(isLoading) {
        if (isLoading) {
          this.hasShownLoading = true;
        }
      },
      immediate: true,
    },
    savedContentHtml: {
      handler() {
        this.renderMarkdown();
      },
      immediate: true,
    },
  },
  beforeUnmount() {
    if (this.$refs['gfm-content']) {
      destroyImageLightbox(this.$refs['gfm-content']);
    }
  },
  methods: {
    async renderMarkdown() {
      await this.$nextTick();
      renderGFM(this.$refs['gfm-content']);
    },
  },
};
</script>

<template>
  <div>
    <span role="status" class="gl-sr-only" data-testid="workplan-loading-status">
      <template v-if="isLoading">{{ s__('AgentPlan|Loading workplan') }}</template>
    </span>
    <workplan-skeleton v-if="isLoading" aria-hidden="true" />
    <gl-loading-icon v-else-if="isRegenerating" size="md" class="gl-my-5" />
    <template v-else-if="!hasSavedContent">
      <gl-empty-state
        v-if="canUpdate && canStartWorkplan"
        data-testid="workplan-empty-state"
        :svg-path="$options.emptyStateSvg"
        :svg-height="72"
        content-class="!gl-px-0"
        :title="s__('AgentPlan|Create a workplan')"
        :description="
          s__(
            'AgentPlan|A workplan breaks down your work item into a step-by-step implementation guide for GitLab Duo to execute. Create one manually or let Duo generate it for you.',
          )
        "
      >
        <template v-if="!isInSoftwareFactory" #actions>
          <div class="gl-flex gl-flex-wrap gl-justify-center gl-gap-3">
            <template v-if="!isFlowActive">
              <gl-button
                ref="generateButton"
                :disabled="Boolean(generationDisabledReason)"
                accessible-disabled
                icon="tanuki-ai"
                variant="confirm"
                data-testid="panel-generate-button"
                @click="$emit('generate')"
              >
                {{ s__('AgentPlan|Generate') }}
              </gl-button>
              <workplan-availability-popover
                v-if="generationDisabledReason"
                :target="() => $refs.generateButton?.$el"
                :reason="generationDisabledReason"
              />
            </template>
            <gl-button
              category="secondary"
              data-testid="panel-create-manually-button"
              @click="$emit('start-edit')"
            >
              {{ s__('AgentPlan|Create manually') }}
            </gl-button>
          </div>
        </template>
      </gl-empty-state>
      <p v-else-if="canUpdate" data-testid="workplan-empty-state" class="gl-mb-0 gl-text-subtle">
        {{
          s__(
            "AgentPlan|No workplan has been added yet. You don't have permission to generate one.",
          )
        }}
      </p>
      <p v-else data-testid="workplan-empty-state" class="gl-mb-0 gl-text-subtle">
        {{
          s__(
            "AgentPlan|No workplan has been added yet. You don't have permission to create or edit the workplan.",
          )
        }}
      </p>
    </template>
    <transition v-else name="fade-in" :appear="hasShownLoading">
      <div
        ref="gfm-content"
        v-safe-html="savedContentHtml"
        class="md"
        data-testid="workplan-rendered"
      ></div>
    </transition>
  </div>
</template>
