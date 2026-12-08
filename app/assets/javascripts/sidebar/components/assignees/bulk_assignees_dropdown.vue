<script>
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { __ } from '~/locale';
import UserSelect from '~/vue_shared/components/user_select/user_select.vue';

export default {
  name: 'BulkAssigneesDropdown',
  components: {
    UserSelect,
  },
  props: {
    fullPath: {
      type: String,
      required: true,
    },
    currentUser: {
      type: Object,
      required: true,
    },
  },
  data() {
    return {
      assigneeIds: undefined,
      selectedUserName: '',
      value: [],
    };
  },
  methods: {
    onInput(selected) {
      if (!selected.length) {
        // 0 tells the bulk update endpoint to remove all assignees.
        this.assigneeIds = 0;
        this.value = [];
        this.selectedUserName = __('Unassigned');
        return;
      }

      this.assigneeIds = selected.map((user) => getIdFromGraphQLId(user.id));
      this.value = selected;
      this.selectedUserName = selected.map((user) => user.name).join(', ');
    },
  },
};
</script>

<template>
  <div>
    <input type="hidden" name="update[assignee_ids][]" :value="assigneeIds" />
    <user-select
      class="gl-w-full"
      :text="selectedUserName || __('Select assignee')"
      :header-text="__('Select assignees')"
      :full-path="fullPath"
      :current-user="currentUser"
      :value="value"
      @input="onInput"
    />
  </div>
</template>
