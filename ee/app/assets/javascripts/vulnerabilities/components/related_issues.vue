<script>
import { GlButton } from '@gitlab/ui';
import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import { TYPE_ISSUE } from '~/issues/constants';
import { joinPaths, visitUrl } from '~/lib/utils/url_utility';
import { sprintf, __, s__ } from '~/locale';
import RelatedIssuesBlock from '~/related_issues/components/related_issues_block.vue';
import { PathIdSeparator } from '~/related_issues/constants';
import RelatedIssuesStore from '~/related_issues/stores/related_issues_store';
import { RELATED_ISSUES_ERRORS } from '../constants';
import { getFormattedIssue, getAddRelatedIssueRequestParams } from '../helpers';

export default {
  name: 'VulnerabilityRelatedIssues',
  components: {
    RelatedIssuesBlock,
    GlButton,
  },
  inject: {
    newIssueUrl: {
      default: '',
    },
  },
  props: {
    endpoint: {
      type: String,
      required: true,
    },
    canModifyRelatedIssues: {
      type: Boolean,
      required: false,
      default: false,
    },
    helpPath: {
      type: String,
      required: false,
      default: '',
    },
    projectPath: {
      type: String,
      required: true,
    },
  },
  emits: ['issues-count-change'],
  data() {
    const store = new RelatedIssuesStore();

    return {
      isProcessingAction: false,
      state: store.state,
      isFetching: false,
      isSubmitting: false,
      isFormVisible: false,
      errorMessage: null,
      inputValue: '',
      store,
    };
  },
  computed: {
    vulnerabilityProjectId() {
      return this.projectPath.replace(/^\//, ''); // Remove the leading slash, i.e. '/root/test' -> 'root/test'.
    },
    isIssueAlreadyCreated() {
      return Boolean(this.state.relatedIssues.find((i) => i.lockIssueRemoval));
    },
    canCreateIssue() {
      return !this.isIssueAlreadyCreated && !this.isFetching && Boolean(this.newIssueUrl);
    },
  },
  watch: {
    'state.relatedIssues.length': function emitIssuesCount(count) {
      this.$emit('issues-count-change', count);
    },
  },
  created() {
    this.fetchRelatedIssues();
  },
  methods: {
    createIssue() {
      this.isProcessingAction = true;
      visitUrl(this.newIssueUrl);
    },
    resetForm() {
      this.errorMessage = null;
      this.isFormVisible = false;
      this.store.setPendingReferences([]);
      this.inputValue = '';
    },
    addRelatedIssue({ pendingReferences }) {
      this.processAllReferences(pendingReferences);
      this.errorMessage = null;
      this.isSubmitting = true;
      const errors = [];

      // The endpoint can only accept one issue, so we need to do a separate call for each pending reference.
      const requests = this.state.pendingReferences.map((reference) => {
        // note: this direct API call will be replaced when migrating the vulnerability details page to GraphQL
        // related epic: https://gitlab.com/groups/gitlab-org/-/epics/3657
        return axios
          .post(
            this.endpoint,
            getAddRelatedIssueRequestParams(reference, this.vulnerabilityProjectId),
          )
          .then(({ data }) => {
            const issue = getFormattedIssue(data.issue);
            // When adding an issue, the issue returned by the API doesn't have the vulnerabilityLinkId property; it's
            // instead in a separate ID property. We need to add it back in, or else the issue can't be deleted until
            // the page is refreshed.
            issue.vulnerabilityLinkId = issue.vulnerabilityLinkId ?? data.id;
            const index = this.state.pendingReferences.indexOf(reference);
            this.removePendingReference(index);
            this.store.addRelatedIssues(issue);
          })
          .catch(({ response }) => {
            errors.push({
              issueReference: reference,
              errorMessage: response.data?.message ?? RELATED_ISSUES_ERRORS.ISSUE_ID_ERROR,
            });
          });
      });

      return Promise.all(requests).then(() => {
        this.isSubmitting = false;
        const hasErrors = Boolean(errors.length);
        this.isFormVisible = hasErrors;

        if (hasErrors) {
          const messages = errors.map((error) => sprintf(RELATED_ISSUES_ERRORS.LINK_ERROR, error));
          this.errorMessage = messages.join(' ');
        }
      });
    },
    removeRelatedIssue(idToRemove) {
      const issue = this.state.relatedIssues.find(({ id }) => id === idToRemove);

      // note: this direct API call will be replaced when migrating the vulnerability details page to GraphQL
      // related epic: https://gitlab.com/groups/gitlab-org/-/epics/3657
      axios
        .delete(joinPaths(this.endpoint, issue.vulnerabilityLinkId.toString()))
        .then(() => {
          this.store.removeRelatedIssue(issue);
        })
        .catch(() => {
          createAlert({
            message: RELATED_ISSUES_ERRORS.UNLINK_ERROR,
          });
        });
    },
    fetchRelatedIssues() {
      this.isFetching = true;

      // note: this direct API call will be replaced when migrating the vulnerability details page to GraphQL
      // related epic: https://gitlab.com/groups/gitlab-org/-/epics/3657
      axios
        .get(this.endpoint)
        .then(({ data }) => {
          const issues = data.map(getFormattedIssue);
          this.store.setRelatedIssues(
            issues.map((i) => {
              const lockIssueRemoval = i.vulnerability_link_type === 'created';

              return {
                ...i,
                lockIssueRemoval,
                lockedMessage: lockIssueRemoval
                  ? s__('SecurityReports|Issues created from a vulnerability cannot be removed.')
                  : undefined,
              };
            }),
          );
        })
        .catch(() => {
          createAlert({
            message: __('An error occurred while fetching issues.'),
          });
        })
        .finally(() => {
          this.isFetching = false;
        });
    },
    addPendingReferences({ untouchedRawReferences, touchedReference = '' }) {
      this.store.addPendingReferences(untouchedRawReferences);
      this.inputValue = touchedReference;
    },
    removePendingReference(indexToRemove) {
      this.store.removePendingRelatedIssue(indexToRemove);
    },
    processAllReferences(value = '') {
      const rawReferences = value.split(/\s+/).filter((reference) => reference.trim().length > 0);
      this.addPendingReferences({ untouchedRawReferences: rawReferences });
    },
  },
  autoCompleteSources: gl?.GfmAutoComplete?.dataSources,
  issuableType: TYPE_ISSUE,
  pathIdSeparator: PathIdSeparator.Issue,
};
</script>

<template>
  <div>
    <related-issues-block
      :header-text="__('Related issues')"
      :add-button-text="__('Add existing issue')"
      :help-path="helpPath"
      :is-fetching="isFetching"
      :is-submitting="isSubmitting"
      :related-issues="state.relatedIssues"
      :can-admin="canModifyRelatedIssues"
      :pending-references="state.pendingReferences"
      :is-form-visible="isFormVisible"
      :input-value="inputValue"
      :auto-complete-sources="$options.autoCompleteSources"
      :issuable-type="$options.issuableType"
      :path-id-separator="$options.pathIdSeparator"
      :show-categorized-issues="false"
      :has-error="Boolean(errorMessage)"
      :item-add-failure-message="errorMessage"
      @add-issuable-form-input="addPendingReferences"
      @add-issuable-form-blur="processAllReferences"
      @add-issuable-form-submit="addRelatedIssue"
      @add-issuable-form-cancel="resetForm"
      @pending-issuable-remove-request="removePendingReference"
      @related-issue-remove-request="removeRelatedIssue"
      @show-form="isFormVisible = true"
      @hide-form="isFormVisible = false"
    >
      <template v-if="canCreateIssue" #header-actions>
        <gl-button
          ref="createIssue"
          size="small"
          data-testid="create-issue-button"
          :loading="isProcessingAction"
          @click="createIssue"
        >
          {{ __('Create issue') }}
        </gl-button>
      </template>
    </related-issues-block>
  </div>
</template>
