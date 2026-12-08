<script>
import MemoryEditor from './memory_editor.vue';
import MemoryGroupSelector from './memory_group_selector.vue';
import MemoryLock from './memory_lock.vue';

export default {
  name: 'UserMemoryApp',
  components: { MemoryEditor, MemoryGroupSelector, MemoryLock },
  props: {
    defaultGroupId: { type: String, required: false, default: null },
    maxLength: { type: Number, required: true },
    organizationId: { type: String, required: false, default: null },
    showGroupSelector: { type: Boolean, required: false, default: false },
  },
  data() {
    return { group: null };
  },
  computed: {
    scope() {
      if (this.organizationId) return { organizationId: this.organizationId };
      return this.group ? { namespaceId: this.group.id } : null;
    },
  },
  methods: {
    onSaveError(message, lockSaveError) {
      lockSaveError(message);
      this.$refs.groupSelector?.recheckAccess();
    },
  },
};
</script>

<template>
  <div data-testid="user-memory-app">
    <memory-group-selector
      v-if="showGroupSelector"
      ref="groupSelector"
      :default-group-id="defaultGroupId"
      @change="group = $event"
    />
    <memory-lock
      :namespace-id="group ? group.id : null"
      :group-name="group ? group.name : ''"
      :locked-by-group="showGroupSelector"
    >
      <template #default="{ onSaveError: lockSaveError, onSave: lockSave }">
        <memory-editor
          v-if="scope"
          :key="scope.namespaceId"
          :scope="scope"
          :group-name="group ? group.name : ''"
          :max-length="maxLength"
          @save-error="onSaveError($event, lockSaveError)"
          @save="lockSave"
        />
      </template>
    </memory-lock>
  </div>
</template>
