<script>
import { s__, n__, sprintf, __ } from '~/locale';
import ToggleList from './toggle_list.vue';

export default {
  name: 'ProjectsToggleList',
  components: {
    ToggleList,
  },
  props: {
    isInstanceLevel: {
      type: Boolean,
      required: false,
      default: false,
    },
    projects: {
      type: Array,
      required: false,
      default: () => [],
    },
    including: {
      type: Boolean,
      required: false,
      default: false,
    },
    projectsToShow: {
      type: Number,
      required: false,
      default: 0,
    },
    bulletStyle: {
      type: Boolean,
      required: false,
      default: true,
    },
    inlineList: {
      type: Boolean,
      required: false,
      default: false,
    },
    isGroup: {
      type: Boolean,
      required: false,
      default: true,
    },
    excludingPersonalProjects: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  computed: {
    allProjects() {
      return !this.including && this.projects.length === 0 && !this.excludingPersonalProjects;
    },
    allProjectsExcept() {
      return !this.including && (this.projects.length > 0 || this.excludingPersonalProjects);
    },
    projectIncludingText() {
      const projects = n__('project', 'projects', this.projects.length);
      return sprintf(__('%{projectLength} %{projects}:'), {
        projectLength: this.projects.length,
        projects,
      });
    },
    header() {
      if (this.allProjects) {
        return this.renderHeader(
          s__('SecurityOrchestration|%{allLabel}%{projectCount} %{projectLabel} in this group'),
        );
      }

      if (this.allProjectsExcept) {
        if (this.isInstanceLevel) {
          return s__('SecurityOrchestration|All projects in this instance except:');
        }

        if (this.isGroup) {
          return s__('SecurityOrchestration|All projects in this group except:');
        }

        return s__('SecurityOrchestration|All projects linked to this project except:');
      }

      return this.projectIncludingText;
    },
    projectNames() {
      return this.projects.map(({ name }) => name);
    },
    toggleListItems() {
      return this.excludingPersonalProjects
        ? [s__('SecurityOrchestration|personal projects'), ...this.projectNames]
        : this.projectNames;
    },
  },
  methods: {
    renderHeader(message) {
      const projectLength = this.projects.length;
      const projectLabel = n__('project', 'projects', projectLength);

      return sprintf(message, {
        allLabel: projectLength === 0 ? __('All') : '',
        projectCount: projectLength > 0 ? ` ${projectLength}` : '',
        projectLabel,
      }).trim();
    },
  },
};
</script>

<template>
  <div>
    <p class="gl-mb-2" data-testid="toggle-list-header">{{ header }}</p>

    <toggle-list
      v-if="toggleListItems.length"
      :bullet-style="bulletStyle"
      :custom-button-text="s__('SecurityOrchestration|Show more projects')"
      :custom-close-button-text="s__('SecurityOrchestration|Hide extra projects')"
      :inline-list="inlineList"
      :items="toggleListItems"
      :items-to-show="projectsToShow"
    />
  </div>
</template>
