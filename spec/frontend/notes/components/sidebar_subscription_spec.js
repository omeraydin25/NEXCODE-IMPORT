import Vue from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import { shallowMount } from '@vue/test-utils';
import SidebarSubscription from '~/notes/components/sidebar_subscription.vue';
import { defaultClient as gqlClient } from '~/graphql_shared/issuable_client';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { useNotes } from '~/notes/store/legacy_notes';
import { globalAccessorPlugin } from '~/pinia/plugins';

Vue.use(PiniaVuePlugin);

jest.mock('~/graphql_shared/issuable_client', () => ({
  defaultClient: { watchQuery: jest.fn() },
}));

describe('SidebarSubscription component', () => {
  let pinia;

  const createComponent = (noteableData) => {
    shallowMount(SidebarSubscription, {
      global: { plugins: [pinia] },
      propsData: {
        noteableData,
        iid: 1,
      },
    });
  };

  const watchQueryVariables = () => gqlClient.watchQuery.mock.calls[0][0].variables;

  beforeEach(() => {
    pinia = createTestingPinia({ plugins: [globalAccessorPlugin] });
    useLegacyDiffs();
    useNotes();
    gqlClient.watchQuery.mockReturnValue({
      subscribe: (callback) =>
        callback({ data: { namespace: { issuable: { confidential: true } } } }),
    });
  });

  it.each`
    noteableType | webUrl                                | fullPath
    ${'Issue'}   | ${'/group/project/-/issues/1'}        | ${'group/project'}
    ${'Epic'}    | ${'/groups/my-group/-/epics/1'}       | ${'my-group'}
    ${'Issue'}   | ${'/acme/subgroups/app/-/issues/1'}   | ${'acme/subgroups/app'}
    ${'Issue'}   | ${'/dev-groups/proj/-/issues/1'}      | ${'dev-groups/proj'}
    ${'Epic'}    | ${'/groups/acme/subgroups/-/epics/1'} | ${'acme/subgroups'}
  `(
    'queries confidentiality with fullPath=$fullPath for a $noteableType',
    ({ noteableType, webUrl, fullPath }) => {
      createComponent({ noteableType, web_url: webUrl });

      expect(watchQueryVariables()).toEqual({ iid: '1', fullPath });
    },
  );

  it('sets the confidentiality from the query result', () => {
    createComponent({ noteableType: 'Issue', web_url: '/group/project/-/issues/1' });

    expect(useNotes().setConfidentiality).toHaveBeenCalledWith(true);
  });

  it('does not query confidentiality for other noteable types', () => {
    createComponent({ noteableType: 'MergeRequest', web_url: '/group/project/-/merge_requests/1' });

    expect(gqlClient.watchQuery).not.toHaveBeenCalled();
  });

  describe('with a relative URL root', () => {
    beforeEach(() => {
      gon.relative_url_root = '/gitlab';
    });

    it.each`
      noteableType | webUrl                                 | fullPath
      ${'Issue'}   | ${'/gitlab/group/project/-/issues/1'}  | ${'group/project'}
      ${'Epic'}    | ${'/gitlab/groups/my-group/-/epics/1'} | ${'my-group'}
    `(
      'removes the relative URL root from fullPath for a $noteableType',
      ({ noteableType, webUrl, fullPath }) => {
        createComponent({ noteableType, web_url: webUrl });

        expect(watchQueryVariables().fullPath).toBe(fullPath);
      },
    );
  });
});
