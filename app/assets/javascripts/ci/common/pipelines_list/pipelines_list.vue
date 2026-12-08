<script>
import { GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import PipelinesEmptyState from '~/ci/common/empty_state/pipelines_empty_state.vue';
import PipelinesErrorState from '~/ci/common/empty_state/pipelines_error_state.vue';
import PipelinesTable from '~/ci/common/pipelines_table.vue';
import { glSlotsMixin } from '~/lib/utils/vue3compat/gl_slots_mixin';

/**
 * Renders a GraphQL pipelines connection: loading, error and empty states,
 * the pipelines table and keyset pagination.
 *
 * The parent owns the query, so it decides how the list stays up to date.
 */
export default {
  name: 'PipelinesList',
  components: {
    GlKeysetPagination,
    GlLoadingIcon,
    PipelinesEmptyState,
    PipelinesErrorState,
    PipelinesTable,
  },
  mixins: [glSlotsMixin],
  props: {
    pipelines: {
      type: Array,
      required: true,
    },
    pageInfo: {
      type: Object,
      required: false,
      default: () => ({}),
    },
    isLoading: {
      type: Boolean,
      required: false,
      default: false,
    },
    hasError: {
      type: Boolean,
      required: false,
      default: false,
    },
    isCreatingPipeline: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['cancel-pipeline', 'job-action-executed', 'next', 'prev', 'retry-pipeline'],
  computed: {
    showPagination() {
      return Boolean(this.pageInfo.hasNextPage || this.pageInfo.hasPreviousPage);
    },
  },
};
</script>
<template>
  <div>
    <gl-loading-icon
      v-if="isLoading"
      :label="s__('Pipelines|Loading pipelines')"
      size="lg"
      class="gl-mt-6"
    />

    <pipelines-error-state v-else-if="hasError" />

    <pipelines-empty-state
      v-else-if="!pipelines.length"
      :title="s__('Pipelines|There are currently no pipelines.')"
    >
      <template v-if="glSlots()['empty-state-description']" #description>
        <slot name="empty-state-description" />
      </template>
      <template v-if="glSlots()['empty-state-actions']" #actions>
        <slot name="empty-state-actions" />
      </template>
    </pipelines-empty-state>

    <div v-else>
      <slot name="before-table" />
      <pipelines-table
        :is-creating-pipeline="isCreatingPipeline"
        :pipelines="pipelines"
        class="@lg/panel:-gl-mt-px"
        @cancel-pipeline="$emit('cancel-pipeline', $event)"
        @job-action-executed="$emit('job-action-executed', $event)"
        @retry-pipeline="$emit('retry-pipeline', $event)"
      >
        <template v-if="glSlots()['table-header-actions']" #table-header-actions>
          <slot name="table-header-actions" />
        </template>
      </pipelines-table>
      <div class="gl-mt-5 gl-flex gl-justify-center">
        <gl-keyset-pagination
          v-if="showPagination"
          v-bind="pageInfo"
          @prev="$emit('prev')"
          @next="$emit('next')"
        />
      </div>
    </div>
  </div>
</template>
