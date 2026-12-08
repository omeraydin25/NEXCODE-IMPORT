import { defineStore } from 'pinia';
import types from '~/mr_notes/stores/mutation_types';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { useNotes } from '~/notes/store/legacy_notes';

export const useMrNotes = defineStore('legacyMrNotes', {
  state() {
    return {
      activeTab: null,
      mrMetadata: {},
    };
  },
  actions: {
    setActiveTab(tab) {
      this[types.SET_ACTIVE_TAB](tab);
    },
    toggleAllVisibleDiscussions() {
      if (this.isDiffsPage) {
        useLegacyDiffs().toggleAllDiffDiscussions();
      } else {
        useNotes().toggleAllDiscussions();
      }
    },
    [types.SET_ACTIVE_TAB](tab) {
      this.activeTab = tab;
    },
    [types.SET_MR_METADATA](metadata) {
      this.mrMetadata = metadata;
    },
  },
  getters: {
    isLoggedIn() {
      return Boolean(useNotes().getUserData.id);
    },
    isDiffsPage() {
      return this.activeTab === 'diffs';
    },
    allVisibleDiscussionsExpanded() {
      if (this.isDiffsPage) return useLegacyDiffs().allDiffDiscussionsExpanded;
      return useNotes().allDiscussionsExpanded;
    },
  },
});
