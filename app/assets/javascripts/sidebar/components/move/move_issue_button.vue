<script>
import ProjectSelect from '~/sidebar/components/move/issuable_move_dropdown.vue';
import { __ } from '~/locale';
import { createAlert } from '~/alert';
import { TYPE_TICKET } from '~/issues/constants';
import { visitUrl } from '~/lib/utils/url_utility';
import moveIssueMutation from '../../queries/move_issue.mutation.graphql';

export default {
  name: 'MoveIssueButton',
  components: { ProjectSelect },
  inject: ['projectsAutocompleteEndpoint', 'projectFullPath', 'issueIid', 'issueType'],
  data() {
    return {
      moveInProgress: false,
    };
  },
  computed: {
    dropdownButtonTitle() {
      const title = this.issueType === TYPE_TICKET ? __('Move ticket') : __('Move issue');
      return this.moveInProgress ? __('Moving issue') : title;
    },
  },
  methods: {
    async moveIssue(targetProject) {
      this.moveInProgress = true;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: moveIssueMutation,
          variables: {
            moveIssueInput: {
              projectPath: this.projectFullPath,
              iid: this.issueIid,
              targetProjectPath: targetProject.full_path,
            },
          },
        });

        if (!data.issueMove) return;

        const { errors } = data.issueMove;
        if (errors?.length > 0) {
          throw new Error(`Error moving the issue. Error message: ${errors[0].message}`);
        }

        visitUrl(data.issueMove?.issue.webPath);
      } catch (error) {
        createAlert({
          message: __('An error occurred while moving the issue.'),
          captureError: true,
          error,
        });
      } finally {
        this.moveInProgress = false;
      }
    },
  },
};
</script>
<template>
  <project-select
    :projects-fetch-path="projectsAutocompleteEndpoint"
    :dropdown-button-title="dropdownButtonTitle"
    :dropdown-header-title="__('Move issue')"
    :move-in-progress="moveInProgress"
    @move-issuable="moveIssue"
  />
</template>
