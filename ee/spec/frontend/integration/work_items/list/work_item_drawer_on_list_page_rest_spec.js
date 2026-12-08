import Vue from 'vue';
import VueApollo from 'vue-apollo';
import WorkItemsRoot from '~/work_items/components/app.vue';
import { createRouter } from '~/work_items/router';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import { findIssueToEdit, createPortalElement } from 'ee_jest/integration/work_items/test_helpers';
import { capturedRequests } from 'ee_jest/integration/core/operation_helpers';
import { assignRouter, fullMount, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import { describeDrawerInteractions } from '../drawer_shared_test_helpers';

Vue.use(VueApollo);

describe('WorkItem integration test (REST API)', () => {
  const router = assignRouter(createRouter, {
    fullPath: 'gitlab-org/gitlab',
    routerPath: 'work_items',
  });

  const createComponent = () => {
    fullMount(WorkItemsRoot, {
      router,
      propsData: {
        rootPageFullPath: 'gitlab-org/gitlab',
      },
      apolloProvider,
      provide: {
        isGroup: false,
        fullPath: 'gitlab-org/gitlab',
        groupPath: 'gitlab-org',
        workItemType: undefined,
        isSignedIn: true,
        initialSort: 'created_desc',
        isServiceDeskSupported: false,
      },
    });
  };

  const mountAndWaitForList = async () => {
    createComponent();
    await waitForElement(findIssueToEdit);
  };

  beforeAll(() => {
    createPortalElement();
  });

  beforeEach(async () => {
    window.gon = { ...window.gon, api_version: 'v4' };
    await apolloProvider.defaultClient.cache.reset();
  });

  describe('when the list is mounted', () => {
    setupBeforeEach(mountAndWaitForList);

    it('renders the work item list fetched via the REST API', () => {
      const requests = capturedRequests.getWorkItemsRest;

      expect(requests).toHaveLength(1);
      expect(requests[0].url).toContain('/api/v4/namespaces/gitlab-org%2Fgitlab/-/work_items');
      expect(requests[0].method).toBe('GET');
      expect(requests[0].params.fields).toContain('id');
      expect(requests[0].params.fields).toContain('iid');
      expect(requests[0].params.fields).toContain('global_id');
      expect(requests[0].params.features).toBe(
        'labels,assignees,milestone,start_and_due_date,status,health_status,weight,iteration,hierarchy,linked_items,award_emoji,development',
      );
    });
  });

  describe('with mounted list', () => {
    describeDrawerInteractions({ mountList: mountAndWaitForList });
  });
});
