<script>
import { GlDisclosureDropdown, GlTooltipDirective } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { s__ } from '~/locale';
import { joinPaths, visitUrl } from '~/lib/utils/url_utility';
import { BV_SHOW_MODAL } from '~/lib/utils/constants';
import permissionsQuery from 'shared_queries/repository/permissions.query.graphql';
import projectPathQuery from '~/repository/queries/project_path.query.graphql';
import UploadBlobModal from '~/repository/components/upload_blob_modal.vue';
import NewDirectoryModal from '~/repository/components/new_directory_modal.vue';
import ForkSuggestionModal from '~/repository/components/header_area/fork_suggestion_modal.vue';
import { InternalEvents } from '~/tracking';
import {
  ADD_DROPDOWN_CLICK,
  NEW_FILE_CLICK,
  UPLOAD_FILE_CLICK,
  NEW_DIRECTORY_CLICK,
  NEW_BRANCH_CLICK,
  NEW_TAG_CLICK,
} from './constants';

export default {
  name: 'AddToTree',
  components: {
    GlDisclosureDropdown,
    UploadBlobModal,
    NewDirectoryModal,
    ForkSuggestionModal,
  },
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  mixins: [InternalEvents.mixin()],
  props: {
    currentPath: {
      type: String,
      required: false,
      default: '',
    },
    canEditTree: {
      type: Boolean,
      required: false,
      default: false,
    },
    canCollaborate: {
      type: Boolean,
      required: false,
      default: false,
    },
    newBlobPath: {
      type: String,
      required: false,
      default: null,
    },
    forkNewBlobPath: {
      type: String,
      required: false,
      default: null,
    },
    forkNewDirectoryPath: {
      type: String,
      required: false,
      default: null,
    },
    forkUploadBlobPath: {
      type: String,
      required: false,
      default: null,
    },
    newBranchPath: {
      type: String,
      required: false,
      default: null,
    },
    newTagPath: {
      type: String,
      required: false,
      default: null,
    },
    uploadPath: {
      type: String,
      required: false,
      default: '',
    },
    newDirPath: {
      type: String,
      required: false,
      default: '',
    },
    selectedBranch: {
      type: String,
      required: false,
      default: '',
    },
    originalBranch: {
      type: String,
      required: false,
      default: '',
    },
    canPushCode: {
      type: Boolean,
      required: false,
      default: false,
    },
    canPushToBranch: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  apollo: {
    projectPath: {
      query: projectPathQuery,
    },
    userPermissions: {
      query: permissionsQuery,
      variables() {
        return {
          projectPath: this.projectPath,
        };
      },
      update: (data) => data.project?.userPermissions,
    },
  },
  data() {
    return {
      projectPath: '',
      userPermissions: {},
      forkSuggestionPath: '',
      isForkSuggestionModalVisible: false,
    };
  },
  computed: {
    uploadBlobModalId() {
      return uniqueId('modal-upload-blob');
    },
    newDirectoryModalId() {
      return uniqueId('modal-new-directory');
    },
    canCreateMrFromFork() {
      return this.userPermissions?.forkProject && this.userPermissions?.createMergeRequestIn;
    },
    hasPushCodePermission() {
      return this.userPermissions?.pushCode;
    },
    dropdownDirectoryItems() {
      if (this.canEditTree) {
        return [
          {
            text: s__('Repository|New file'),
            action: async () => {
              await this.trackEvent(NEW_FILE_CLICK);

              visitUrl(
                joinPaths(
                  this.newBlobPath,
                  this.currentPath ? encodeURIComponent(this.currentPath) : '',
                ),
              );
            },
            extraAttrs: {
              'data-testid': 'new-file-menu-item',
            },
          },
          {
            text: s__('Repository|Upload file'),
            action: () => {
              this.trackEvent(UPLOAD_FILE_CLICK);
              this.$root.$emit(BV_SHOW_MODAL, this.uploadBlobModalId);
            },
            extraAttrs: {
              'data-testid': 'upload-file-menu-item',
            },
          },
          {
            text: s__('Repository|New directory'),
            action: () => {
              this.trackEvent(NEW_DIRECTORY_CLICK);
              this.$root.$emit(BV_SHOW_MODAL, this.newDirectoryModalId);
            },
            extraAttrs: {
              'data-testid': 'new-directory-menu-item',
            },
          },
        ];
      }

      if (this.showForkSuggestionModal) {
        return [
          this.forkSuggestionItem(
            s__('Repository|New file'),
            this.forkNewBlobPath,
            'new-file-menu-item',
          ),
          this.forkSuggestionItem(
            s__('Repository|Upload file'),
            this.forkUploadBlobPath,
            'upload-file-menu-item',
          ),
          this.forkSuggestionItem(
            s__('Repository|New directory'),
            this.forkNewDirectoryPath,
            'new-directory-menu-item',
          ),
        ];
      }

      if (this.canCreateMrFromFork) {
        return [
          {
            text: s__('Repository|New file'),
            href: this.forkNewBlobPath,
            extraAttrs: {
              'data-method': 'post',
            },
          },
          {
            text: s__('Repository|Upload file'),
            href: this.forkUploadBlobPath,
            extraAttrs: {
              'data-method': 'post',
            },
          },
          {
            text: s__('Repository|New directory'),
            href: this.forkNewDirectoryPath,
            extraAttrs: {
              'data-method': 'post',
            },
          },
        ];
      }

      return [];
    },
    dropdownRepositoryItems() {
      if (!this.hasPushCodePermission) return [];
      return [
        {
          text: s__('Repository|New branch'),
          action: async () => {
            await this.trackEvent(NEW_BRANCH_CLICK);
            visitUrl(this.newBranchPath);
          },
          extraAttrs: {
            'data-testid': 'new-branch-menu-item',
          },
        },
        {
          text: s__('Repository|New tag'),
          action: async () => {
            await this.trackEvent(NEW_TAG_CLICK);
            visitUrl(this.newTagPath);
          },
          extraAttrs: {
            'data-testid': 'new-tag-menu-item',
          },
        },
      ];
    },
    dropdownItems() {
      if (!this.canCollaborate && !this.canCreateMrFromFork) return [];
      return [
        this.dropdownDirectoryItems?.length && {
          name: s__('Repository|This directory'),
          items: this.dropdownDirectoryItems,
        },
        this.dropdownRepositoryItems?.length && {
          name: s__('Repository|This repository'),
          items: this.dropdownRepositoryItems,
        },
      ].filter(Boolean);
    },
    renderAddToTreeDropdown() {
      return this.dropdownItems.length;
    },
    showUploadModal() {
      return this.canEditTree && !this.$apollo.queries.userPermissions.loading;
    },
    showNewDirectoryModal() {
      return this.canEditTree && !this.$apollo.queries.userPermissions.loading;
    },
    showForkSuggestionModal() {
      return this.canCreateMrFromFork && !this.hasPushCodePermission;
    },
    newDirectoryPath() {
      return joinPaths(this.newDirPath, this.currentPath);
    },
  },
  methods: {
    onDropdownShown() {
      this.trackEvent(ADD_DROPDOWN_CLICK);
    },
    forkSuggestionItem(text, forkPath, testId) {
      return {
        text,
        action: () => {
          this.forkSuggestionPath = forkPath;
          this.isForkSuggestionModalVisible = true;
        },
        extraAttrs: { 'data-testid': testId },
      };
    },
    // The menu item that opened the dialog is gone once the menu closes.
    focusAddToTreeToggle() {
      this.$refs.addToTreeDropdown?.focusToggle();
    },
  },
};
</script>

<template>
  <div>
    <gl-disclosure-dropdown
      v-if="renderAddToTreeDropdown"
      ref="addToTreeDropdown"
      v-gl-tooltip="__('Add to tree')"
      :toggle-text="__('Add to tree')"
      toggle-class="add-to-tree"
      data-testid="add-to-tree"
      text-sr-only
      icon="plus"
      :items="dropdownItems"
      @shown="onDropdownShown"
    />
    <upload-blob-modal
      v-if="showUploadModal"
      :modal-id="uploadBlobModalId"
      :commit-message="__('Upload New File')"
      :target-branch="selectedBranch"
      :original-branch="originalBranch"
      :can-push-code="canPushCode"
      :can-push-to-branch="canPushToBranch"
      :path="uploadPath"
    />
    <new-directory-modal
      v-if="showNewDirectoryModal"
      :can-push-code="canPushCode"
      :can-push-to-branch="canPushToBranch"
      :modal-id="newDirectoryModalId"
      :target-branch="selectedBranch"
      :original-branch="originalBranch"
      :path="newDirectoryPath"
    />
    <fork-suggestion-modal
      v-if="showForkSuggestionModal"
      :visible="isForkSuggestionModalVisible"
      :fork-path="forkSuggestionPath"
      @hide="isForkSuggestionModalVisible = false"
      @hidden="focusAddToTreeToggle"
    />
  </div>
</template>
