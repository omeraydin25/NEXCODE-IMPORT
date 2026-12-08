<script>
import { GlFormGroup } from '@gitlab/ui';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import LabelsSelect from '~/sidebar/components/labels/labels_select_widget/labels_select_root.vue';

export default {
  name: 'IssuableLabelSelector',
  components: {
    GlFormGroup,
    LabelsSelect,
  },
  inject: [
    'allowLabelRemove',
    'attrWorkspacePath',
    'fieldName',
    'fullPath',
    'labelsFilterBasePath',
    'initialLabels',
    'issuableType',
    'labelType',
    'issuableSupportsLockOnMerge',
    'variant',
    'workspaceType',
  ],
  data() {
    return {
      selectedLabels: this.initialLabels || [],
    };
  },
  methods: {
    handleUpdateSelectedLabels({ labels }) {
      this.selectedLabels = labels.map((label) => ({ ...label, id: getIdFromGraphQLId(label.id) }));
    },
    handleLabelRemove(labelId) {
      this.selectedLabels = this.selectedLabels.filter((label) => label.id !== labelId);
    },
  },
};
</script>

<template>
  <gl-form-group class="row" label-class="gl-hidden">
    <label class="gl-col-12 gl-align-center gl-flex">
      {{ __('Labels') }}
    </label>
    <div class="gl-col-12">
      <div>
        <input
          v-for="selectedLabel in selectedLabels"
          :key="selectedLabel.id"
          :value="selectedLabel.id"
          :name="fieldName"
          type="hidden"
        />
        <labels-select
          class="block labels"
          :allow-label-remove="allowLabelRemove"
          :allow-multiselect="true"
          :show-embedded-labels-list="true"
          :full-path="fullPath"
          :attr-workspace-path="attrWorkspacePath"
          :labels-filter-base-path="labelsFilterBasePath"
          :dropdown-button-text="__('Select label')"
          :labels-list-title="__('Select label')"
          :footer-create-label-title="__('Create project label')"
          :footer-manage-label-title="__('Manage project labels')"
          :variant="variant"
          :workspace-type="workspaceType"
          :issuable-type="issuableType"
          :label-create-type="labelType"
          :selected-labels="selectedLabels"
          :issuable-supports-lock-on-merge="issuableSupportsLockOnMerge"
          @update-selected-labels="handleUpdateSelectedLabels"
          @label-removed="handleLabelRemove"
        >
          {{ __('None') }}
        </labels-select>
      </div>
    </div>
  </gl-form-group>
</template>
