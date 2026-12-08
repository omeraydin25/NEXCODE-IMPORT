import { mapState } from 'pinia';
import { parseBoolean } from '@gitlab/frontend-utils';
import errorTrackingStore from '~/error_tracking/store';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import { TYPE_INCIDENT, TYPE_ISSUE } from '~/issues/constants';
import { convertObjectPropsToCamelCase } from '~/lib/utils/common_utils';
import initLinkedResources from '~/linked_resources';
import { pinia } from '~/pinia/instance';
import { useNotes } from '~/notes/store/legacy_notes';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import IssueApp from './components/app.vue';
import DescriptionComponent from './components/description.vue';
import IncidentTabs from './components/incidents/incident_tabs.vue';
import SentryErrorStackTrace from './components/sentry_error_stack_trace.vue';
import { issueState } from './constants';
import getIssueStateQuery from './queries/get_issue_state.query.graphql';
import createRouter from './components/incidents/router';
import { parseIssuableData } from './utils/parse_data';

const bootstrapApollo = (state = {}) => {
  return apolloProvider.clients.defaultClient.cache.writeQuery({
    query: getIssueStateQuery,
    data: {
      issueState: state,
    },
  });
};

export function initIssuableApp() {
  const el = document.getElementById('js-issuable-app');

  if (!el) {
    return undefined;
  }

  const issuableData = parseIssuableData(el);
  const headerActionsData = convertObjectPropsToCamelCase(JSON.parse(el.dataset.headerActionsData));
  const inDetailLayout = parseBoolean(el.dataset.detailLayout);

  const {
    authorId,
    authorName,
    authorUsername,
    authorWebUrl,
    canCreateIncident,
    fullPath,
    iid,
    issuableId,
    issueType,
    hasIterationsFeature,
    imported,
    // for issue
    registerPath,
    signInPath,
    // for incident
    canUpdate,
    canCreateTimelineEvent,
    canUpdateTimelineEvent,
    canDeleteTimelineEvent,
    currentPath,
    currentTab,
    hasLinkedAlerts,
    projectId,
    slaFeatureAvailable,
    uploadMetricsFeatureAvailable,
  } = issuableData;

  const issueProvideData = { registerPath, signInPath };
  const incidentProvideData = {
    canUpdate,
    canCreateTimelineEvent,
    canUpdateTimelineEvent,
    canDeleteTimelineEvent,
    hasLinkedAlerts: parseBoolean(hasLinkedAlerts),
    slaFeatureAvailable: parseBoolean(slaFeatureAvailable),
    uploadMetricsFeatureAvailable: parseBoolean(uploadMetricsFeatureAvailable),
  };

  bootstrapApollo({ ...issueState, issueType });

  if (issueType === TYPE_INCIDENT) {
    initLinkedResources();
  }

  return initVueApp({
    el,
    name: 'DescriptionRoot',
    apolloProvider,
    pinia,
    router: issueType === TYPE_INCIDENT ? createRouter(currentPath, currentTab) : undefined,
    provide: {
      canCreateIncident,
      fullPath,
      iid,
      issuableId,
      issueType,
      hasIterationsFeature,
      projectId,
      ...(issueType === TYPE_ISSUE && issueProvideData),
      ...(issueType === TYPE_INCIDENT && incidentProvideData),
      // for HeaderActions component
      canCreateIssue:
        issueType === TYPE_INCIDENT
          ? parseBoolean(headerActionsData.canCreateIncident)
          : parseBoolean(headerActionsData.canCreateIssue),
      canDestroyIssue: parseBoolean(headerActionsData.canDestroyIssue),
      canMoveIssue: parseBoolean(headerActionsData.canMoveIssue),
      canPromoteToEpic: parseBoolean(headerActionsData.canPromoteToEpic),
      canReopenIssue: parseBoolean(headerActionsData.canReopenIssue),
      canReportSpam: parseBoolean(headerActionsData.canReportSpam),
      canUpdateIssue: parseBoolean(headerActionsData.canUpdateIssue),
      isIssueAuthor: parseBoolean(headerActionsData.isIssueAuthor),
      issuePath: headerActionsData.issuePath,
      newIssuePath: headerActionsData.newIssuePath,
      projectPath: headerActionsData.projectPath,
      reportAbusePath: headerActionsData.reportAbusePath,
      reportedUserId: headerActionsData.reportedUserId,
      reportedFromUrl: headerActionsData.reportedFromUrl,
      submitAsSpamPath: headerActionsData.submitAsSpamPath,
      issuableEmailAddress: headerActionsData.issuableEmailAddress,
    },
    component: {
      name: 'DescriptionApp',
      computed: {
        ...mapState(useNotes, ['getNoteableData']),
      },
      render(createElement) {
        return createElement(IssueApp, {
          props: {
            ...issuableData,
            author: {
              id: authorId,
              name: authorName,
              username: authorUsername,
              webUrl: authorWebUrl,
            },
            descriptionComponent: issueType === TYPE_INCIDENT ? IncidentTabs : DescriptionComponent,
            isConfidential: this.getNoteableData?.confidential,
            isLocked: this.getNoteableData?.discussion_locked,
            isImported: imported,
            issuableStatus: this.getNoteableData?.state,
            issuableType: issueType,
            issueId: this.getNoteableData?.id?.toString(),
            issueIid: this.getNoteableData?.iid?.toString(),
            showTitleBorder: issueType !== TYPE_INCIDENT,
            inDetailLayout,
          },
        });
      },
    },
  });
}

export function initSentryErrorStackTrace() {
  const el = document.querySelector('#js-sentry-error-stack-trace');

  if (!el) {
    return undefined;
  }

  const { issueStackTracePath } = el.dataset;

  return initVueApp({
    el,
    name: 'SentryErrorStackTraceRoot',
    store: errorTrackingStore,
    component: SentryErrorStackTrace,
    props: { issueStackTracePath },
  });
}
