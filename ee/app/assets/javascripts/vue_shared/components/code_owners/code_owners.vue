<script>
import { uniqueId } from 'lodash-es';
import { GlIcon, GlLink, GlButton, GlCollapse, GlBadge, GlPopover, GlSprintf } from '@gitlab/ui';
import { __, s__ } from '~/locale';
import { createAlert } from '~/alert';
import { helpPagePath } from '~/helpers/help_page_helper';
import { toNounSeriesText } from '~/lib/utils/grammar';
import HelpIcon from '~/vue_shared/components/help_icon/help_icon.vue';
import codeOwnersInfoQuery from '../../../graphql_shared/queries/code_owners_info.query.graphql';

export const i18n = {
  title: s__('CodeOwners|Code owners'),
  and: __('and'),
  errorMessage: s__('CodeOwners|An error occurred while loading code owners.'),
  manageBranchRules: __('Manage branch rules'),
  noCodeOwnersText: s__(
    'CodeOwners|Assign users and groups as approvers for specific file changes.',
  ),
  helpText: s__(
    'CodeOwners|Code owners are users and groups that can approve specific file changes.',
  ),
  learnMore: s__('CodeOwners|Learn more.'),
  showAll: s__('CodeOwners|Show all'),
  hideAll: s__('CodeOwners|Hide all'),
};

export const codeOwnersHelpPath = helpPagePath('user/project/codeowners/_index.md');

export default {
  name: 'CodeOwners',
  i18n,
  codeOwnersHelpPath,
  helpPopoverId: uniqueId('help-popover-'),
  components: {
    GlIcon,
    GlLink,
    GlButton,
    GlBadge,
    GlCollapse,
    GlPopover,
    GlSprintf,
    HelpIcon,
  },
  apollo: {
    project: {
      query: codeOwnersInfoQuery,
      variables() {
        return {
          projectPath: this.projectPath,
          filePath: this.filePath,
          ref: this.branch,
        };
      },
      skip() {
        return !this.filePath;
      },
      result() {
        // The query refetches when the path changes, so each path is reported once.
        if (this.isLoading || this.renderedPath === this.filePath) return;
        this.renderedPath = this.filePath;

        // Wait for the code owners to render.
        this.$nextTick(() => this.$emit('rendered'));
      },
      error() {
        createAlert({ message: this.$options.i18n.errorMessage });
      },
    },
  },
  props: {
    projectPath: {
      type: String,
      required: true,
    },
    filePath: {
      type: String,
      required: false,
      default: '',
    },
    branch: {
      type: String,
      required: false,
      default: '',
    },
    canViewBranchRules: {
      type: Boolean,
      required: false,
      default: false,
    },
    branchRulesPath: {
      type: String,
      required: false,
      default: '',
    },
  },
  emits: ['rendered'],
  data() {
    return {
      isCodeOwnersExpanded: false,
      project: {},
      renderedPath: null,
    };
  },
  computed: {
    blobInfo() {
      return this.project?.repository?.blobs?.nodes[0];
    },
    collapseIcon() {
      return this.isCodeOwnersExpanded ? 'chevron-down' : 'chevron-right';
    },
    codeOwnersPath() {
      return this.project?.repository?.codeOwnersPath;
    },
    codeOwners() {
      return this.blobInfo?.codeOwners || [];
    },
    codeOwnersTotal() {
      return this.blobInfo?.codeOwners?.length;
    },
    toggleText() {
      return this.isCodeOwnersExpanded ? this.$options.i18n.hideAll : this.$options.i18n.showAll;
    },
    hasCodeOwners() {
      return this.filePath && Boolean(this.codeOwners.length);
    },
    codeOwnersSprintfMessage() {
      return toNounSeriesText(
        this.codeOwners.map((codeOwner, index) => `%{linkStart}${index}%{linkEnd}`),
      );
    },
    isLoading() {
      return this.$apollo.queries.project.loading;
    },
  },
  methods: {
    toggleCodeOwners() {
      this.isCodeOwnersExpanded = !this.isCodeOwnersExpanded;
    },
    getCodeOwner(idx) {
      // what: idx could be a str coming from sprintf so we transform it to a number
      return this.codeOwners[Number(idx)];
    },
  },
};
</script>

<template>
  <div
    v-if="filePath"
    class="blob-auxiliary-viewer file-owner-content gl-border-t gl-px-4 gl-py-3"
    data-testid="codeowners-container"
  >
    <div class="gl-flex gl-items-baseline gl-gap-3">
      <div class="gl-flex gl-min-w-0 gl-grow gl-flex-wrap gl-items-center gl-gap-x-3">
        <div>
          <gl-icon name="users" class="gl-mr-2" />
          <component
            :is="hasCodeOwners ? 'gl-link' : 'span'"
            class="gl-font-bold !gl-text-default"
            :href="codeOwnersPath"
            data-testid="codeowners-file-link"
            >{{ $options.i18n.title }}
          </component>
        </div>
        <div v-if="!hasCodeOwners && !isLoading">
          <span data-testid="no-codeowners-text">{{ $options.i18n.noCodeOwnersText }}</span>
          <gl-link
            data-testid="codeowners-docs-link"
            target="_blank"
            :href="$options.codeOwnersHelpPath"
            >{{ $options.i18n.learnMore }}</gl-link
          >
        </div>

        <template v-if="hasCodeOwners && !isLoading">
          <gl-badge class="gl-self-center">{{ codeOwnersTotal }}</gl-badge>
          <gl-button
            variant="link"
            size="small"
            data-testid="collapse-toggle"
            class="gl-mr-3"
            :icon="collapseIcon"
            @click="toggleCodeOwners"
          >
            {{ toggleText }}
          </gl-button>
        </template>
      </div>

      <div
        v-if="canViewBranchRules || hasCodeOwners"
        data-testid="code-owners-actions"
        class="gl-ml-auto gl-flex gl-shrink-0 gl-items-baseline gl-gap-3"
      >
        <help-icon
          v-if="hasCodeOwners"
          :id="$options.helpPopoverId"
          :aria-label="$options.i18n.helpText"
          class="gl-self-center"
          data-testid="help-popover-trigger"
        />
        <gl-popover
          v-if="hasCodeOwners"
          :target="$options.helpPopoverId"
          placement="top"
          triggers="hover focus"
        >
          {{ $options.i18n.helpText }}
          <gl-link :href="$options.codeOwnersHelpPath">
            {{ $options.i18n.learnMore }}
          </gl-link>
        </gl-popover>

        <gl-button
          v-if="canViewBranchRules"
          size="small"
          :href="branchRulesPath"
          data-testid="branch-rules-link"
        >
          {{ $options.i18n.manageBranchRules }}
        </gl-button>
      </div>
    </div>

    <gl-collapse
      v-if="hasCodeOwners && !isLoading"
      :visible="isCodeOwnersExpanded"
      data-testid="code-owners-list"
    >
      <div class="gl-pt-3">
        <gl-sprintf :message="codeOwnersSprintfMessage">
          <template #link="{ content }">
            <gl-link :href="getCodeOwner(content).webPath" target="_blank">{{
              getCodeOwner(content).name
            }}</gl-link>
          </template>
        </gl-sprintf>
      </div>
    </gl-collapse>
  </div>
</template>
