<script>
import {
  GlButton,
  GlDisclosureDropdown,
  GlDisclosureDropdownGroup,
  GlDisclosureDropdownItem,
  GlLink,
  GlModal,
  GlModalDirective,
  GlTooltipDirective,
} from '@gitlab/ui';
import { mapActions, mapState } from 'pinia';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { createAlert, VARIANT_SUCCESS } from '~/alert';
import { EVENT_ISSUABLE_VUE_APP_CHANGE } from '~/issuable/constants';
import { keysFor, ISSUABLE_EDIT_DESCRIPTION } from '~/behaviors/shortcuts/keybindings';
import { keyboardShortcutsDisabled } from '~/behaviors/shortcuts/shortcuts_disabled';
import { sanitize } from '~/lib/dompurify';
import {
  STATUS_CLOSED,
  TYPE_ISSUE,
  TYPE_INCIDENT,
  TYPE_TICKET,
  issuableTypeText,
} from '~/issues/constants';
import { ISSUE_STATE_EVENT_CLOSE, ISSUE_STATE_EVENT_REOPEN } from '~/issues/show/constants';
import { TYPENAME_PROJECT, TYPENAME_WORK_ITEM } from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { capitalizeFirstCharacter } from '~/lib/utils/text_utility';
import { isLoggedIn } from '~/lib/utils/common_utils';
import { visitUrl } from '~/lib/utils/url_utility';
import { __, sprintf } from '~/locale';
import eventHub from '~/notes/event_hub';
import { useNotes } from '~/notes/store/legacy_notes';
import Tracking from '~/tracking';
import toast from '~/vue_shared/plugins/global_toast';
import AbuseCategorySelector from '~/abuse_reports/components/abuse_category_selector.vue';
import IssuableLockForm from '~/sidebar/components/lock/issuable_lock_form.vue';
import MoveWorkItemModal from '~/work_items/components/move_work_item_modal.vue';
import issueReferenceQuery from '~/sidebar/queries/issue_reference.query.graphql';
import issuesEventHub from '../event_hub';
import promoteToEpicMutation from '../queries/promote_to_epic.mutation.graphql';
import updateIssueMutation from '../queries/update_issue.mutation.graphql';
import DeleteIssueModal from './delete_issue_modal.vue';
import HeaderActionsConfidentialityToggle from './header_actions_confidentiality_toggle.vue';

const trackingMixin = Tracking.mixin({ label: 'delete_issue' });

export default {
  name: 'HeaderActions',
  actionCancel: {
    text: __('Cancel'),
  },
  actionPrimary: {
    text: __('Yes, close issue'),
  },
  deleteModalId: 'delete-modal-id',
  moveItem: { text: __('Move') },
  i18n: {
    edit: __('Edit'),
    editTitleAndDescription: __('Edit title and description'),
  },
  components: {
    DeleteIssueModal,
    GlButton,
    GlDisclosureDropdown,
    GlDisclosureDropdownGroup,
    GlDisclosureDropdownItem,
    GlLink,
    GlModal,
    AbuseCategorySelector,
    IssuableLockForm,
    MoveWorkItemModal,
    HeaderActionsConfidentialityToggle,
  },
  directives: {
    GlModal: GlModalDirective,
    GlTooltip: GlTooltipDirective,
  },
  mixins: [trackingMixin],
  inject: [
    'canCreateIssue',
    'canDestroyIssue',
    'canPromoteToEpic',
    'canReopenIssue',
    'canReportSpam',
    'canUpdateIssue',
    'iid',
    'isIssueAuthor',
    'issuePath',
    'issueType',
    'newIssuePath',
    'projectPath',
    'submitAsSpamPath',
    'reportedUserId',
    'reportedFromUrl',
    'issuableEmailAddress',
    'fullPath',
    'canMoveIssue',
    'issuableId',
    'projectId',
  ],
  props: {
    inPanelHeader: {
      type: Boolean,
      required: false,
      default: false,
    },
    hideEditButton: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  data() {
    return {
      issuableReference: undefined,
      isReportAbuseDrawerOpen: false,
      isUserSignedIn: isLoggedIn(),
      isDesktopDropdownVisible: false,
      isMoveModalVisible: false,
    };
  },
  apollo: {
    issuableReference: {
      query: issueReferenceQuery,
      variables() {
        return {
          fullPath: this.fullPath,
          iid: String(this.iid),
        };
      },
      update(data) {
        return data.namespace?.issuable?.reference || '';
      },
      error(error) {
        createAlert({ message: __('An error occurred while fetching reference') });
        Sentry.captureException(error);
      },
    },
  },
  computed: {
    ...mapState(useNotes, ['isToggleStateButtonLoading', 'openState', 'getBlockedByIssues']),
    isClosed() {
      return this.openState === STATUS_CLOSED;
    },
    issueTypeText() {
      const { issueType } = this;

      return issuableTypeText[issueType] ?? issueType;
    },
    buttonText() {
      return this.isClosed
        ? sprintf(__('Reopen %{issueType}'), { issueType: this.issueTypeText })
        : sprintf(__('Close %{issueType}'), { issueType: this.issueTypeText });
    },
    deleteButtonText() {
      return sprintf(__('Delete %{issuableType}'), { issuableType: this.issueTypeText });
    },
    mobileToggleStateTestId() {
      return this.isClosed ? 'mobile-reopen-issue-button' : 'mobile-close-issue-button';
    },
    dropdownText() {
      return sprintf(__('%{issueType} actions'), {
        issueType: capitalizeFirstCharacter(this.issueTypeText),
      });
    },
    desktopDropdownText() {
      return this.inPanelHeader ? __('More actions') : this.dropdownText;
    },
    showToggleIssueStateButton() {
      const canClose = !this.isClosed && this.canUpdateIssue;
      const canReopen = this.isClosed && this.canReopenIssue;
      return canClose || canReopen;
    },
    hasDesktopDropdown() {
      return (
        this.canCreateIssue ||
        this.canPromoteToEpic ||
        !this.isIssueAuthor ||
        this.canReportSpam ||
        this.issuableReference
      );
    },
    hasMobileDropdown() {
      return this.hasDesktopDropdown || this.showToggleIssueStateButton;
    },
    copyMailAddressText() {
      return sprintf(__('Copy %{issueType} email address'), {
        issueType: this.issueTypeText,
      });
    },
    showLockIssueOption() {
      return (
        [TYPE_ISSUE, TYPE_TICKET].includes(this.issueType) &&
        this.isUserSignedIn &&
        this.canUpdateIssue
      );
    },
    showMovedSidebarOptions() {
      return this.isUserSignedIn;
    },
    newIssueItem() {
      return {
        text: __('New related item'),
        href: this.newIssuePath,
      };
    },
    submitSpamItem() {
      return {
        text: __('Submit as spam'),
        href: this.submitAsSpamPath,
      };
    },
    editShortcutKey() {
      return keyboardShortcutsDisabled() ? null : keysFor(ISSUABLE_EDIT_DESCRIPTION)[0];
    },
    editTooltip() {
      const description = this.$options.i18n.editTitleAndDescription;
      const key = this.editShortcutKey;
      return keyboardShortcutsDisabled()
        ? description
        : sanitize(`${description} <kbd class="flat gl-ml-1" aria-hidden=true>${key}</kbd>`);
    },
    showDropdownTooltip() {
      return !this.isDesktopDropdownVisible ? this.desktopDropdownText : '';
    },
    editItem() {
      return { text: this.$options.i18n.edit, icon: 'pencil' };
    },
    toggleIssueStateItem() {
      return { text: this.buttonText, icon: this.isClosed ? 'issue-open-m' : 'issue-close' };
    },
    copyReferenceItem() {
      return { text: __('Copy reference'), icon: 'copy-to-clipboard' };
    },
    copyEmailItem() {
      return { text: this.copyMailAddressText, icon: 'copy-to-clipboard' };
    },
    reportAbuseItem() {
      return { text: __('Report abuse'), icon: 'abuse' };
    },
    deleteItem() {
      return { text: this.deleteButtonText, icon: 'remove' };
    },
    showMoveItem() {
      return this.inPanelHeader && this.canMoveIssue;
    },
    workItemId() {
      return convertToGraphQLId(TYPENAME_WORK_ITEM, this.issuableId);
    },
    projectGraphQLId() {
      return convertToGraphQLId(TYPENAME_PROJECT, this.projectId);
    },
    tooltipPlacement() {
      return this.inPanelHeader ? 'bottom' : 'top';
    },
    promoteToEpicItem() {
      return {
        text: __('Promote to epic'),
        extraAttrs: {
          disabled: this.isToggleStateButtonLoading,
        },
      };
    },
    showConfidentialityToggle() {
      return (
        [TYPE_ISSUE, TYPE_INCIDENT, TYPE_TICKET].includes(this.issueType) && this.canUpdateIssue
      );
    },
  },
  created() {
    eventHub.$on('toggle-issuable-state', this.toggleIssueState);
  },
  beforeUnmount() {
    eventHub.$off('toggle-issuable-state', this.toggleIssueState);
  },
  methods: {
    ...mapActions(useNotes, ['toggleStateButtonLoading']),
    toggleIssueState() {
      if (!this.isClosed && this.getBlockedByIssues?.length) {
        this.$refs.blockedByIssuesModal.show();
        this.closeActionsDropdown();
        return;
      }

      this.invokeUpdateIssueMutation();
    },
    openMoveModal() {
      this.isMoveModalVisible = true;
      this.closeActionsDropdown();
    },
    toggleReportAbuseDrawer(isOpen) {
      this.isReportAbuseDrawerOpen = isOpen;
      this.closeActionsDropdown();
    },
    invokeUpdateIssueMutation() {
      this.toggleStateButtonLoading(true);

      this.$apollo
        .mutate({
          mutation: updateIssueMutation,
          variables: {
            input: {
              iid: String(this.iid),
              projectPath: this.projectPath,
              stateEvent: this.isClosed ? ISSUE_STATE_EVENT_REOPEN : ISSUE_STATE_EVENT_CLOSE,
            },
          },
        })
        .then(({ data }) => {
          if (data.updateIssue.errors.length) {
            throw new Error();
          }

          const payload = {
            detail: {
              data: { id: this.iid },
              isClosed: !this.isClosed,
            },
          };

          // Dispatch event which updates open/close state, shared among the issue show page
          document.dispatchEvent(new CustomEvent(EVENT_ISSUABLE_VUE_APP_CHANGE, payload));
        })
        .catch(() => createAlert({ message: __('Error occurred while updating the issue status') }))
        .finally(() => {
          this.toggleStateButtonLoading(false);
          this.closeActionsDropdown();
        });
    },
    promoteToEpic() {
      this.toggleStateButtonLoading(true);

      this.$apollo
        .mutate({
          mutation: promoteToEpicMutation,
          variables: {
            input: {
              iid: String(this.iid),
              projectPath: this.projectPath,
            },
          },
        })
        .then(({ data }) => {
          if (data.promoteToEpic.errors.length) {
            throw new Error();
          }

          createAlert({
            message: __('The issue was successfully promoted to an epic. Redirecting to epic…'),
            variant: VARIANT_SUCCESS,
          });

          visitUrl(data.promoteToEpic.epic.webPath);
        })
        .catch(() =>
          createAlert({
            message: __(
              'Something went wrong while promoting the issue to an epic. Please try again.',
            ),
          }),
        )
        .finally(() => {
          this.toggleStateButtonLoading(false);
          this.closeActionsDropdown();
        });
    },
    edit() {
      issuesEventHub.$emit('open-form');
      this.closeActionsDropdown();
    },
    copyReference() {
      toast(__('Reference copied'));
      this.closeActionsDropdown();
    },
    copyEmailAddress() {
      toast(__('Email address copied'));
      this.closeActionsDropdown();
    },
    closeActionsDropdown() {
      this.$refs.issuableActionsDropdownMobile?.close();
      this.$refs.issuableActionsDropdownDesktop?.close();
    },
    showDesktopDropdown() {
      this.isDesktopDropdownVisible = true;
    },
    hideDesktopDropdown() {
      this.isDesktopDropdownVisible = false;
    },
  },
  TYPE_ISSUE,
};
</script>

<template>
  <div
    class="gl-flex"
    :class="
      inPanelHeader
        ? 'gl-items-center gl-gap-3'
        : 'detail-page-header-actions gl-mt-1 gl-w-full gl-self-start @sm/panel:gl-gap-3 @md/panel:gl-w-auto'
    "
    data-testid="issue-header"
  >
    <div v-if="!inPanelHeader" class="gl-w-full @md/panel:!gl-hidden">
      <gl-disclosure-dropdown
        v-if="hasMobileDropdown"
        ref="issuableActionsDropdownMobile"
        toggle-class="gl-w-full"
        block
        :toggle-text="dropdownText"
        :auto-close="false"
        data-testid="mobile-dropdown"
        :loading="isToggleStateButtonLoading"
        placement="bottom-end"
      >
        <gl-disclosure-dropdown-item v-if="canUpdateIssue" :item="editItem" @action="edit" />
        <gl-disclosure-dropdown-item
          v-if="showToggleIssueStateButton"
          :item="toggleIssueStateItem"
          :data-testid="mobileToggleStateTestId"
          @action="toggleIssueState"
        />
        <gl-disclosure-dropdown-item v-if="canCreateIssue" :item="newIssueItem" icon="plus" />
        <gl-disclosure-dropdown-item
          v-if="canPromoteToEpic"
          :item="promoteToEpicItem"
          icon="level-up"
          @action="promoteToEpic"
        />
        <template v-if="showLockIssueOption">
          <issuable-lock-form :is-editable="false" data-testid="lock-issue-toggle" />
        </template>
        <header-actions-confidentiality-toggle
          v-if="showConfidentialityToggle"
          @close-actions-dropdown="closeActionsDropdown"
        />
        <gl-disclosure-dropdown-item
          :item="copyReferenceItem"
          :data-clipboard-text="issuableReference"
          class="js-copy-reference"
          data-testid="copy-reference"
          @action="copyReference"
        />
        <gl-disclosure-dropdown-item
          v-if="issuableEmailAddress && showMovedSidebarOptions"
          :item="copyEmailItem"
          :data-clipboard-text="issuableEmailAddress"
          data-testid="copy-email"
          @action="copyEmailAddress"
        />
        <gl-disclosure-dropdown-item
          v-if="canReportSpam"
          :item="submitSpamItem"
          icon="spam"
          data-method="post"
          rel="nofollow"
        />
        <gl-disclosure-dropdown-group
          v-if="canDestroyIssue || (!isIssueAuthor && isUserSignedIn)"
          :bordered="canDestroyIssue"
        >
          <gl-disclosure-dropdown-item
            v-if="canDestroyIssue"
            v-gl-modal="$options.deleteModalId"
            :item="deleteItem"
            variant="danger"
            @action="track('click_dropdown')"
          />
          <gl-disclosure-dropdown-item
            v-if="!isIssueAuthor && isUserSignedIn"
            :item="reportAbuseItem"
            data-testid="report-abuse-item"
            @action="toggleReportAbuseDrawer(true)"
          />
        </gl-disclosure-dropdown-group>
      </gl-disclosure-dropdown>
    </div>

    <gl-button
      v-if="canUpdateIssue && !hideEditButton"
      v-gl-tooltip.html="{ placement: tooltipPlacement }"
      :title="editTooltip"
      :aria-label="$options.i18n.editTitleAndDescription"
      :aria-keyshortcuts="editShortcutKey"
      :category="inPanelHeader ? 'tertiary' : 'primary'"
      :size="inPanelHeader ? 'small' : 'medium'"
      class="js-issuable-edit"
      :class="{ '!gl-hidden @md/panel:!gl-block': !inPanelHeader }"
      data-testid="edit-button"
      @click="edit"
    >
      {{ $options.i18n.edit }}
    </gl-button>

    <slot name="extra-actions" />

    <gl-disclosure-dropdown
      v-if="hasDesktopDropdown"
      id="new-actions-header-dropdown"
      ref="issuableActionsDropdownDesktop"
      v-gl-tooltip="{ title: showDropdownTooltip, placement: tooltipPlacement }"
      :class="{ 'gl-hidden @md/panel:!gl-inline-flex': !inPanelHeader }"
      :size="inPanelHeader ? 'small' : 'medium'"
      :icon="inPanelHeader ? 'ellipsis_h' : 'ellipsis_v'"
      category="tertiary"
      :toggle-text="desktopDropdownText"
      text-sr-only
      :title="desktopDropdownText"
      :aria-label="desktopDropdownText"
      :auto-close="false"
      data-testid="desktop-dropdown"
      no-caret
      @shown="showDesktopDropdown"
      @hidden="hideDesktopDropdown"
    >
      <gl-disclosure-dropdown-item
        v-if="showToggleIssueStateButton"
        :item="toggleIssueStateItem"
        data-testid="toggle-issue-state-button"
        @action="toggleIssueState"
      />
      <gl-disclosure-dropdown-item
        v-if="canCreateIssue && isUserSignedIn"
        :item="newIssueItem"
        icon="plus"
      />
      <gl-disclosure-dropdown-item
        v-if="canPromoteToEpic"
        :item="promoteToEpicItem"
        icon="level-up"
        data-testid="promote-button"
        @action="promoteToEpic"
      />
      <gl-disclosure-dropdown-item
        v-if="showMoveItem"
        :item="$options.moveItem"
        icon="long-arrow"
        data-testid="move-action"
        @action="openMoveModal"
      />
      <template v-if="showLockIssueOption">
        <issuable-lock-form :is-editable="false" data-testid="lock-issue-toggle" />
      </template>
      <header-actions-confidentiality-toggle
        v-if="showConfidentialityToggle"
        @close-actions-dropdown="closeActionsDropdown"
      />
      <gl-disclosure-dropdown-item
        :item="copyReferenceItem"
        :data-clipboard-text="issuableReference"
        class="js-copy-reference"
        data-testid="copy-reference"
        @action="copyReference"
      />
      <gl-disclosure-dropdown-item
        v-if="issuableEmailAddress && showMovedSidebarOptions"
        :item="copyEmailItem"
        :data-clipboard-text="issuableEmailAddress"
        data-testid="copy-email"
        @action="copyEmailAddress"
      />
      <gl-disclosure-dropdown-group
        v-if="canDestroyIssue || canReportSpam || (!isIssueAuthor && isUserSignedIn)"
        bordered
      >
        <gl-disclosure-dropdown-item
          v-if="canReportSpam"
          :item="submitSpamItem"
          icon="spam"
          data-method="post"
          rel="nofollow"
        />
        <gl-disclosure-dropdown-item
          v-if="!isIssueAuthor && isUserSignedIn"
          :item="reportAbuseItem"
          data-testid="report-abuse-item"
          @action="toggleReportAbuseDrawer(true)"
        />
        <gl-disclosure-dropdown-item
          v-if="canDestroyIssue"
          v-gl-modal="$options.deleteModalId"
          :item="deleteItem"
          variant="danger"
          data-testid="delete-issue-button"
          @action="track('click_dropdown')"
        />
      </gl-disclosure-dropdown-group>
    </gl-disclosure-dropdown>

    <move-work-item-modal
      v-if="showMoveItem"
      :visible="isMoveModalVisible"
      :work-item-id="workItemId"
      :work-item-iid="String(iid)"
      :full-path="fullPath"
      :project-id="projectGraphQLId"
      @hide-modal="isMoveModalVisible = false"
    />

    <gl-modal
      ref="blockedByIssuesModal"
      modal-id="blocked-by-issues-modal"
      :action-cancel="$options.actionCancel"
      :action-primary="$options.actionPrimary"
      :title="__('Are you sure you want to close this blocked issue?')"
      @primary="invokeUpdateIssueMutation"
    >
      <p>{{ __('This issue is currently blocked by the following issues:') }}</p>
      <ul>
        <li v-for="issue in getBlockedByIssues" :key="issue.iid">
          <gl-link :href="issue.web_url">#{{ issue.iid }}</gl-link>
        </li>
      </ul>
    </gl-modal>

    <delete-issue-modal
      :issue-path="issuePath"
      :issue-type="issueType"
      :modal-id="$options.deleteModalId"
      :title="deleteButtonText"
    />

    <!-- IMPORTANT: show this component lazily because it causes layout thrashing -->
    <!-- https://gitlab.com/gitlab-org/gitlab/-/issues/331172#note_1269378396 -->
    <abuse-category-selector
      v-if="isReportAbuseDrawerOpen"
      :reported-user-id="reportedUserId"
      :reported-from-url="reportedFromUrl"
      :show-drawer="isReportAbuseDrawerOpen"
      @close-drawer="toggleReportAbuseDrawer(false)"
    />
  </div>
</template>
