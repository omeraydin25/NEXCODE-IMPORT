import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { parseBoolean } from '@gitlab/frontend-utils';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { TYPENAME_ISSUE, TYPENAME_MERGE_REQUEST } from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import { TYPE_ISSUE, TYPE_MERGE_REQUEST, NAMESPACE_PROJECT } from '~/issues/constants';
import { isInDesignPage, isInIncidentPage, isInIssuePage } from '~/lib/utils/common_utils';
import { __ } from '~/locale';
import { apolloProvider, defaultClient } from '~/graphql_shared/issuable_client';
import { currentReviewers } from '~/graphql_shared/issuable_client_state';
import Translate from '~/vue_shared/translate';
import SubmitReviewButton from '~/batch_comments/components/submit_review_button.vue';
import { pinia } from '~/pinia/instance';
import { ISSUE_MR_CHANGE_MILESTONE } from '~/behaviors/shortcuts/keybindings';
import BulkAssigneesDropdown from './components/assignees/bulk_assignees_dropdown.vue';
import SidebarAssigneesWidget from './components/assignees/sidebar_assignees_widget.vue';
import CopyEmailToClipboard from './components/copy/copy_email_to_clipboard.vue';
import SidebarDueDateWidget from './components/date/sidebar_date_widget.vue';
import SidebarEscalationStatus from './components/incidents/sidebar_escalation_status.vue';
import LabelsSelectWidget from './components/labels/labels_select_widget/labels_select_root.vue';
import IssuableLockForm from './components/lock/issuable_lock_form.vue';
import MilestoneDropdown from './components/milestone/milestone_dropdown.vue';
import SidebarParticipantsWidget from './components/participants/sidebar_participants_widget.vue';
import SidebarReferenceWidget from './components/copy/sidebar_reference_widget.vue';
import SidebarReviewers from './components/reviewers/sidebar_reviewers.vue';
import SidebarRelatedWorkItems from './components/related_work_items/related_work_items.vue';
import SidebarReviewersInputs from './components/reviewers/sidebar_reviewers_inputs.vue';
import SidebarSeverityWidget from './components/severity/sidebar_severity_widget.vue';
import SidebarDropdownWidget from './components/sidebar_dropdown_widget.vue';
import StatusDropdown from './components/status/status_dropdown.vue';
import SidebarSubscriptionsWidget from './components/subscriptions/sidebar_subscriptions_widget.vue';
import SubscriptionsDropdown from './components/subscriptions/subscriptions_dropdown.vue';
import SidebarTimeTracking from './components/time_tracking/sidebar_time_tracking.vue';
import SidebarTodoWidget from './components/todo_toggle/sidebar_todo_widget.vue';
import { IssuableAttributeType } from './constants';
import CrmContacts from './components/crm_contacts/crm_contacts.vue';
import trackShowInviteMemberLink from './track_invite_members';
import MoveIssueButton from './components/move/move_issue_button.vue';

Vue.use(Translate);
Vue.use(VueApollo);

defaultClient.cache.policies.addTypePolicies({
  MergeRequest: {
    fields: {
      reviewers: {
        merge(existing, incoming, context) {
          const nodes = incoming?.nodes || [];
          currentReviewers(
            // eslint-disable-next-line no-underscore-dangle
            nodes.map((node) => context.cache.extract()[node.__ref] || node),
          );
          return incoming;
        },
      },
    },
  },
});

function getSidebarOptions(sidebarOptEl = document.querySelector('.js-sidebar-options')) {
  return JSON.parse(sidebarOptEl.innerHTML);
}

function mountSubmitReviewButton() {
  const el = document.querySelector('#js-submit-review-button');

  initVueApp({ el, name: 'SubmitReviewButtonRoot', pinia, component: SubmitReviewButton });
}

function mountSidebarTodoWidget() {
  const el = document.querySelector('.js-sidebar-todo-widget-root');

  if (!el) {
    return null;
  }

  const { projectPath, iid, id } = el.dataset;

  return initVueApp({
    el,
    name: 'SidebarTodoWidgetRoot',
    apolloProvider,
    provide: {
      isClassicSidebar: true,
    },
    component: SidebarTodoWidget,
    props: {
      fullPath: projectPath,
      issuableId:
        isInIssuePage() || isInIncidentPage() || isInDesignPage()
          ? convertToGraphQLId(TYPENAME_ISSUE, id)
          : convertToGraphQLId(TYPENAME_MERGE_REQUEST, id),
      issuableIid: iid,
      issuableType:
        isInIssuePage() || isInIncidentPage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
    },
  });
}

function mountSidebarAssigneesWidget() {
  const el = document.querySelector('.js-sidebar-assignees-root');

  if (!el) {
    return;
  }

  const { id, iid, fullPath, editable } = getSidebarOptions();
  const isIssuablePage = isInIssuePage() || isInIncidentPage() || isInDesignPage();
  const issuableType = isIssuablePage ? TYPE_ISSUE : TYPE_MERGE_REQUEST;

  initVueApp({
    el,
    name: 'SidebarAssigneesRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(editable),
      directlyInviteMembers: Object.prototype.hasOwnProperty.call(
        el.dataset,
        'directlyInviteMembers',
      ),
      showUserAvailability: !parseBoolean(el.dataset.hideAvailability),
    },
    component: SidebarAssigneesWidget,
    props: {
      iid: String(iid),
      fullPath,
      issuableType,
      issuableId: id,
      allowMultipleAssignees: !el.dataset.maxAssignees || el.dataset.maxAssignees > 1,
      editable: parseBoolean(editable),
    },
  });
}

function mountSidebarReviewers(mediator) {
  const el = document.querySelector('.js-sidebar-reviewers-root');

  if (!el) {
    return;
  }

  const {
    id,
    iid,
    fullPath,
    multipleApprovalRulesAvailable = false,
    directlyInviteMembers = false,
    aiSuggestedReviewersAvailable = false,
  } = getSidebarOptions();

  initVueApp({
    el,
    name: 'SidebarReviewersRoot',
    apolloProvider,
    pinia,
    provide: {
      issuableIid: String(iid),
      issuableId: String(id),
      projectPath: fullPath,
      multipleApprovalRulesAvailable: parseBoolean(multipleApprovalRulesAvailable),
      directlyInviteMembers: parseBoolean(directlyInviteMembers),
      aiSuggestedReviewersAvailable: parseBoolean(aiSuggestedReviewersAvailable),
    },
    component: SidebarReviewers,
    props: {
      mediator,
      issuableIid: String(iid),
      projectPath: fullPath,
      field: el.dataset.field,
      issuableType: isInIssuePage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
    },
  });

  const reviewersInputEl = document.querySelector('.js-reviewers-inputs');

  if (reviewersInputEl) {
    initVueApp({
      el: reviewersInputEl,
      name: 'SidebarReviewersInputsRoot',
      apolloProvider,
      provide: {
        issuableIid: String(iid),
        projectPath: fullPath,
      },
      component: SidebarReviewersInputs,
    });
  }

  const reviewerDropdown = document.querySelector('.js-sidebar-reviewer-dropdown');

  if (reviewerDropdown) {
    trackShowInviteMemberLink(reviewerDropdown);
  }
}

function mountSidebarCrmContacts() {
  const el = document.querySelector('.js-sidebar-crm-contacts-root');

  if (!el) {
    return null;
  }

  const { issueId, groupFullPath } = el.dataset;

  return initVueApp({
    el,
    name: 'SidebarCrmContactsRoot',
    apolloProvider,
    component: CrmContacts,
    props: {
      issueId,
      groupFullPath,
    },
  });
}

function mountSidebarMilestoneWidget() {
  const el = document.querySelector('.js-sidebar-milestone-widget-root');

  if (!el) {
    return null;
  }

  const { canEdit, projectPath, iid } = el.dataset;

  return initVueApp({
    el,
    name: 'SidebarMilestoneWidgetRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(canEdit),
      isClassicSidebar: isInIssuePage() || isInIncidentPage(),
      keybinding: ISSUE_MR_CHANGE_MILESTONE,
    },
    component: SidebarDropdownWidget,
    props: {
      attrWorkspacePath: projectPath,
      workspacePath: projectPath,
      iid,
      issuableType: isInIssuePage() || isInIncidentPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
      issuableAttribute: IssuableAttributeType.Milestone,
      icon: 'milestone',
    },
  });
}

export function mountMilestoneDropdown() {
  const el = document.querySelector('.js-milestone-dropdown-root');

  if (!el) {
    return null;
  }

  Vue.use(VueApollo);

  const {
    canAdminMilestone,
    fullPath,
    inputName,
    milestoneId,
    milestoneTitle,
    projectMilestonesPath,
    workspaceType,
  } = el.dataset;

  return initVueApp({
    el,
    name: 'MilestoneDropdownRoot',
    apolloProvider,
    component: MilestoneDropdown,
    props: {
      attrWorkspacePath: fullPath,
      canAdminMilestone,
      inputName,
      issuableType: isInIssuePage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
      milestoneId,
      milestoneTitle,
      projectMilestonesPath,
      workspaceType,
    },
  });
}

export function mountSidebarLabelsWidget() {
  const el = document.querySelector('.js-sidebar-labels-widget-root');

  if (!el) {
    return null;
  }

  return initVueApp({
    el,
    name: 'SidebarLabelsWidgetRoot',
    apolloProvider,
    provide: {
      ...el.dataset,
      canUpdate: parseBoolean(el.dataset.canEdit),
      allowLabelCreate: parseBoolean(el.dataset.allowLabelCreate),
      allowLabelEdit: parseBoolean(el.dataset.canEdit),
      allowScopedLabels: parseBoolean(el.dataset.allowScopedLabels),
      isClassicSidebar: true,
    },
    component: LabelsSelectWidget,
    props: {
      iid: String(el.dataset.iid),
      fullPath: el.dataset.projectPath,
      allowLabelRemove: parseBoolean(el.dataset.canEdit),
      allowMultiselect: true,
      footerCreateLabelTitle: __('Create project label'),
      footerManageLabelTitle: __('Manage project labels'),
      labelsCreateTitle: __('Create project label'),
      labelsFilterBasePath: el.dataset.projectIssuesPath,
      issuableType:
        isInIssuePage() || isInIncidentPage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
      workspaceType: NAMESPACE_PROJECT,
      attrWorkspacePath: el.dataset.projectPath,
      labelCreateType: NAMESPACE_PROJECT,
    },
    attrs: {
      class: 'block gl-detail-layout-sidebar-item labels js-labels-block',
    },
  });
}

function mountSidebarDueDateWidget() {
  const el = document.querySelector('.js-sidebar-due-date-widget-root');

  if (!el) {
    return null;
  }

  const { fullPath, iid, editable } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarDueDateWidgetRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(editable),
    },
    component: SidebarDueDateWidget,
    props: {
      iid: String(iid),
      fullPath,
      issuableType: TYPE_ISSUE,
    },
  });
}

function mountSidebarReferenceWidget() {
  const el = document.querySelector('.js-sidebar-reference-widget-root');

  if (!el) {
    return null;
  }

  const { fullPath, iid } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarReferenceWidgetRoot',
    apolloProvider,
    provide: {
      iid: String(iid),
      fullPath,
    },
    component: SidebarReferenceWidget,
    props: {
      issuableType:
        isInIssuePage() || isInIncidentPage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
    },
  });
}

function mountIssuableLockForm() {
  const el = document.querySelector('.js-sidebar-lock-root');

  if (!el) {
    return null;
  }

  const { fullPath, editable } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarLockRoot',
    pinia,
    provide: {
      fullPath,
    },
    component: IssuableLockForm,
    props: {
      isEditable: parseBoolean(editable),
    },
  });
}

function mountSidebarParticipantsWidget() {
  const el = document.querySelector('.js-sidebar-participants-widget-root');

  if (!el) {
    return null;
  }

  const { fullPath, iid } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarParticipantsWidgetRoot',
    apolloProvider,
    component: SidebarParticipantsWidget,
    props: {
      iid: String(iid),
      fullPath,
      issuableType:
        isInIssuePage() || isInIncidentPage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
    },
  });
}

function mountSidebarSubscriptionsWidget() {
  const el = document.querySelector('.js-sidebar-subscriptions-widget-root');

  if (!el) {
    return null;
  }

  const { fullPath, iid, editable } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarSubscriptionsWidgetRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(editable),
    },
    component: SidebarSubscriptionsWidget,
    props: {
      iid: String(iid),
      fullPath,
      issuableType:
        isInIssuePage() || isInIncidentPage() || isInDesignPage() ? TYPE_ISSUE : TYPE_MERGE_REQUEST,
    },
  });
}

function mountSidebarTimeTracking() {
  const el = document.querySelector('.js-sidebar-time-tracking-root');

  const { id, iid, fullPath, issuableType, timeTrackingLimitToHours, canCreateTimelogs, editable } =
    getSidebarOptions();

  if (!el) {
    return null;
  }

  return initVueApp({
    el,
    name: 'SidebarTimeTrackingRoot',
    apolloProvider,
    provide: { issuableType },
    component: SidebarTimeTracking,
    props: {
      fullPath,
      issuableId: id.toString(),
      issuableIid: iid.toString(),
      limitToHours: timeTrackingLimitToHours,
      canAddTimeEntries: canCreateTimelogs,
      canSetTimeEstimate: parseBoolean(editable),
    },
  });
}

function mountSidebarSeverityWidget() {
  const el = document.querySelector('.js-sidebar-severity-widget-root');

  if (!el) {
    return null;
  }

  const { fullPath, iid, severity, editable } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarSeverityWidgetRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(editable),
    },
    component: SidebarSeverityWidget,
    props: {
      projectPath: fullPath,
      iid: String(iid),
      initialSeverity: severity.toUpperCase(),
    },
  });
}

function mountSidebarEscalationStatus() {
  const el = document.querySelector('.js-sidebar-escalation-status-root');

  if (!el) {
    return null;
  }

  const { issuableType } = getSidebarOptions();
  const { canUpdate, issueIid, projectPath } = el.dataset;

  return initVueApp({
    el,
    name: 'SidebarEscalationStatusRoot',
    apolloProvider,
    provide: {
      canUpdate: parseBoolean(canUpdate),
    },
    component: SidebarEscalationStatus,
    props: {
      iid: issueIid,
      issuableType,
      projectPath,
    },
  });
}

function mountCopyEmailToClipboard() {
  const el = document.querySelector('.js-sidebar-copy-email-root');

  if (!el) {
    return null;
  }

  const { createNoteEmail } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarCopyEmailRoot',
    component: CopyEmailToClipboard,
    props: { issueEmailAddress: createNoteEmail },
  });
}

export function mountStatusDropdown() {
  const el = document.querySelector('.js-status-dropdown');

  if (!el) {
    return null;
  }

  return initVueApp({ el, name: 'StatusDropdownRoot', component: StatusDropdown });
}

export function mountSubscriptionsDropdown() {
  const el = document.querySelector('.js-subscriptions-dropdown');

  if (!el) {
    return null;
  }

  return initVueApp({ el, name: 'SubscriptionsDropdownRoot', component: SubscriptionsDropdown });
}

export function mountMoveIssueButton() {
  const el = document.querySelector('.js-sidebar-move-issue-block');

  if (!el) {
    return null;
  }

  const { projectsAutocompleteEndpoint } = getSidebarOptions();
  const { projectFullPath, issueIid, issueType } = el.dataset;

  Vue.use(VueApollo);

  return initVueApp({
    el,
    name: 'MoveIssueDropdownRoot',
    apolloProvider,
    provide: {
      projectsAutocompleteEndpoint,
      projectFullPath,
      issueIid,
      issueType,
    },
    component: MoveIssueButton,
  });
}

export function mountAssigneesDropdown() {
  const el = document.querySelector('.js-assignee-dropdown');

  if (!el) {
    return null;
  }

  const { fullPath } = el.dataset;
  const currentUser = {
    id: gon?.current_user_id,
    username: gon?.current_username,
    name: gon?.current_user_fullname,
    avatarUrl: gon?.current_user_avatar_url,
  };

  return initVueApp({
    el,
    name: 'BulkAssigneesDropdownRoot',
    apolloProvider,
    component: BulkAssigneesDropdown,
    props: {
      fullPath,
      currentUser,
    },
  });
}

function mountRelatedWorkItems() {
  const el = document.querySelector('.js-sidebar-related-work-items-root');

  if (!el) {
    return null;
  }

  const { fullPath, id } = getSidebarOptions();

  return initVueApp({
    el,
    name: 'SidebarRelatedWorkItemsRoot',
    apolloProvider,
    provide: {
      fullPath,
      id,
      isGroup: false,
      preventRouterNav: true,
    },
    component: SidebarRelatedWorkItems,
  });
}

export function mountSidebar(mediator) {
  mountSidebarTodoWidget();
  mountSidebarAssigneesWidget();
  mountSidebarReviewers(mediator);
  mountSidebarCrmContacts();
  mountSidebarLabelsWidget();
  mountSidebarMilestoneWidget();
  mountSidebarDueDateWidget();
  mountSidebarReferenceWidget();
  mountIssuableLockForm();
  mountSidebarParticipantsWidget();
  mountSidebarSubscriptionsWidget();
  mountCopyEmailToClipboard();
  mountSidebarTimeTracking();
  mountSidebarSeverityWidget();
  mountSidebarEscalationStatus();
  mountMoveIssueButton();
  mountSubmitReviewButton();
  mountRelatedWorkItems();
}

export { getSidebarOptions };
