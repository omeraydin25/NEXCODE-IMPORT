<script>
import CodeOwners from 'ee/vue_shared/components/code_owners/code_owners.vue';

export default {
  name: 'CodeOwnersWrapper',
  components: { CodeOwners },
  inject: ['codeOwnersAvailable', 'canViewBranchRules', 'branchRulesPath'],
  props: {
    projectPath: {
      type: String,
      required: true,
    },
    filePath: {
      type: String,
      required: true,
    },
    branch: {
      type: String,
      required: true,
    },
  },
};
</script>

<template>
  <code-owners
    v-if="codeOwnersAvailable"
    :project-path="projectPath"
    :file-path="filePath"
    :branch="branch"
    :can-view-branch-rules="canViewBranchRules"
    :branch-rules-path="branchRulesPath"
  />
</template>
