<script>
import { GlSprintf } from '@gitlab/ui';
import groupsEmptyStateIllustration from '@gitlab/svgs/dist/illustrations/empty-state/empty-groups-md.svg?url';
import ResourceListsEmptyState from '~/vue_shared/components/resource_lists/empty_state.vue';
import HelpPageLink from '~/vue_shared/components/help_page_link/help_page_link.vue';
import { SEARCH_MINIMUM_LENGTH } from '../../constants';

export default {
  name: 'SharedGroupsEmptyState',
  components: { ResourceListsEmptyState, GlSprintf, HelpPageLink },
  SEARCH_MINIMUM_LENGTH,
  groupsEmptyStateIllustration,
  props: {
    search: {
      type: String,
      required: false,
      default: '',
    },
  },
};
</script>

<template>
  <resource-lists-empty-state
    :title="s__('GroupsEmptyState|This group has not been invited to any other groups.')"
    :svg-path="$options.groupsEmptyStateIllustration"
    :search="search"
    :search-minimum-length="$options.SEARCH_MINIMUM_LENGTH"
  >
    <template #description>
      <gl-sprintf
        :message="
          s__(
            'GroupsEmptyState|Other groups this group has been %{linkStart}invited to%{linkEnd} will appear here.',
          )
        "
      >
        <template #link="{ content }">
          <help-page-link
            href="user/project/members/sharing_projects_groups"
            anchor="invite-a-group-to-a-group"
            >{{ content }}</help-page-link
          >
        </template>
      </gl-sprintf>
    </template>
  </resource-lists-empty-state>
</template>
