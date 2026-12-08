<script>
import { GlAccordion, GlAccordionItem, GlLink } from '@gitlab/ui';
import { s__, n__, sprintf } from '~/locale';
import { getSecurityPolicyListUrl } from '~/lib/utils/security_policy_url_utility';

export default {
  name: 'GroupsToggleList',
  components: {
    GlAccordion,
    GlAccordionItem,
    GlLink,
  },
  props: {
    inlineList: {
      type: Boolean,
      required: false,
      default: false,
    },
    groups: {
      type: Array,
      required: false,
      default: () => [],
    },
    projects: {
      type: Array,
      required: false,
      default: () => [],
    },
    isLink: {
      type: Boolean,
      required: false,
      default: false,
    },
    excludingPersonalProjects: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    hasProjects() {
      return this.projectsLength > 0 || this.excludingPersonalProjects;
    },
    hasGroups() {
      return this.groupsLength > 0;
    },
    groupsLength() {
      return this.groups.length;
    },
    projectsLength() {
      return this.projects.length;
    },
    groupsHeader() {
      const template = this.hasProjects
        ? n__(
            'All projects in %{groupsLength} group, with exclusions:',
            'All projects in %{groupsLength} groups, with exclusions:',
            this.groupsLength,
          )
        : n__(
            'All projects in %{groupsLength} group:',
            'All projects in %{groupsLength} groups:',
            this.groupsLength,
          );

      return sprintf(template, { groupsLength: this.groupsLength });
    },
    groupsInlineListSubHeader() {
      const groupsMessage = sprintf(
        n__('%{groupsLength} group', '%{groupsLength} groups', this.groupsLength),
        {
          groupsLength: this.groupsLength,
        },
      );

      return sprintf(s__('SecurityOrchestration|(%{groups})'), {
        groups: groupsMessage,
      });
    },
  },
  methods: {
    getSecurityPolicyListUrl(source, namespaceType = 'group') {
      return getSecurityPolicyListUrl({ namespacePath: source?.fullPath || '', namespaceType });
    },
  },
};
</script>

<template>
  <div>
    <div v-if="inlineList" data-testid="groups-list-inline-header">
      <p class="gl-mb-2">{{ s__('SecurityOrchestration|All projects in linked groups') }}</p>
      <p v-if="hasGroups" class="gl-m-0">{{ groupsInlineListSubHeader }}</p>
    </div>

    <template v-else>
      <p class="gl-mb-3" data-testid="groups-list-header">{{ groupsHeader }}</p>

      <gl-accordion :header-level="3" :class="{ 'gl-mb-2': hasProjects }">
        <gl-accordion-item
          :title="s__('SecurityOrchestration|Linked groups')"
          data-testid="groups-list"
        >
          <ul>
            <li v-for="group of groups" :key="group.fullPath" data-testid="group-item">
              <template v-if="isLink">
                <gl-link :href="getSecurityPolicyListUrl(group)" target="_blank">{{
                  group.name
                }}</gl-link>
              </template>
              <span v-else>{{ group.name }}</span>
            </li>
          </ul>
        </gl-accordion-item>
      </gl-accordion>

      <gl-accordion v-if="hasProjects" :header-level="3">
        <gl-accordion-item
          :title="s__('SecurityOrchestration|Excluded projects')"
          data-testid="projects-list"
        >
          <ul>
            <li v-if="excludingPersonalProjects" data-testid="personal-projects-item">
              <span>{{ s__('SecurityOrchestration|personal projects') }}</span>
            </li>
            <li v-for="project of projects" :key="project.fullPath" data-testid="project-item">
              <template v-if="isLink">
                <gl-link :href="getSecurityPolicyListUrl(project, 'project')" target="_blank">{{
                  project.name
                }}</gl-link>
              </template>
              <span v-else>{{ project.name }}</span>
            </li>
          </ul>
        </gl-accordion-item>
      </gl-accordion>
    </template>
  </div>
</template>
