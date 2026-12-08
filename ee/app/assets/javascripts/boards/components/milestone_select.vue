<script>
import { GlButton } from '@gitlab/ui';
import { isEmpty } from 'lodash-es';
import { s__ } from '~/locale';

import { setError } from '~/boards/graphql/cache_updates';
import groupMilestonesQuery from '~/sidebar/queries/group_milestones.query.graphql';
import projectMilestonesQuery from '~/sidebar/queries/project_milestones.query.graphql';

import DropdownWidget from '~/vue_shared/components/dropdown/dropdown_widget/dropdown_widget.vue';

import { MilestonesPreset, DONT_FILTER_MILESTONE } from '../constants';

export default {
  name: 'MilestoneSelect',
  MilestonesPreset,
  components: {
    GlButton,
    DropdownWidget,
  },
  inject: ['fullPath', 'isProjectBoard'],
  props: {
    board: {
      type: Object,
      required: true,
    },
    canEdit: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['set-milestone'],
  data() {
    return {
      search: '',
      milestones: [],
      selected: this.board.milestone,
      isEditing: false,
      isDropdownShowing: false,
    };
  },
  apollo: {
    milestones: {
      query() {
        return this.isProjectBoard ? projectMilestonesQuery : groupMilestonesQuery;
      },
      variables() {
        return {
          fullPath: this.fullPath,
          title: this.search,
          first: 20,
        };
      },
      skip() {
        return !this.isEditing;
      },
      update(data) {
        return data?.namespace?.attributes?.nodes || [];
      },
      error(error) {
        setError({
          error,
          message: s__('BoardScope|An error occurred while getting milestones, please try again.'),
        });
      },
    },
  },
  computed: {
    anyMilestone() {
      return this.selected.title === DONT_FILTER_MILESTONE.title;
    },
    milestoneTitle() {
      return this.selected.title;
    },
    milestoneTitleClass() {
      return this.anyMilestone ? 'gl-text-subtle' : 'gl-font-bold';
    },
    isLoading() {
      return this.$apollo.queries.milestones.loading;
    },
  },
  created() {
    if (isEmpty(this.board.milestone)) {
      this.selected = DONT_FILTER_MILESTONE;
    }
  },
  methods: {
    selectMilestone(milestone) {
      this.selected = milestone;
      this.toggleEdit();
      this.$emit('set-milestone', milestone?.id);
    },
    toggleEdit() {
      if (!this.isEditing && !this.isDropdownShowing) {
        this.isEditing = true;
        this.showDropdown();
      } else {
        this.isEditing = false;
        this.isDropdownShowing = false;
      }
    },
    showDropdown() {
      this.$refs.editDropdown.showDropdown();
      this.isDropdownShowing = true;
    },
    hideDropdown() {
      this.isEditing = false;
    },
    setSearch(search) {
      this.search = search;
    },
  },
};
</script>

<template>
  <div class="block milestone">
    <div class="title gl-mb-3">
      {{ s__('BoardScope|Milestone') }}
      <gl-button
        v-if="canEdit"
        category="tertiary"
        size="small"
        class="edit-link gl-float-right"
        @click="toggleEdit"
      >
        {{ s__('BoardScope|Edit') }}
      </gl-button>
    </div>
    <div v-if="!isEditing" :class="milestoneTitleClass" data-testid="selected-milestone">
      {{ milestoneTitle }}
    </div>

    <dropdown-widget
      v-show="isEditing"
      ref="editDropdown"
      :select-text="s__('BoardScope|Select milestone')"
      :search-text="s__('BoardScope|Search milestones')"
      :preset-options="$options.MilestonesPreset"
      :options="milestones"
      :is-loading="isLoading"
      :selected="selected"
      :search-term="search"
      @hide="hideDropdown"
      @set-option="selectMilestone"
      @set-search="setSearch"
    />
  </div>
</template>
