import { mount } from '@vue/test-utils';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import WorkItemMetadataProvider from '~/work_items/components/work_item_metadata_provider.vue';
import workItemMetadataQuery from 'ee/work_items/graphql/work_item_metadata.query.graphql';
import workItemTypesConfigurationQuery from '~/work_items/graphql/work_item_types_configuration.query.graphql';
import {
  mockMetadataQueryResponse,
  mockWorkItemTypesConfigurationResponse,
} from 'jest/work_items/mock_data';

Vue.use(VueApollo);

describe('WorkItemMetadataProvider', () => {
  let wrapper;

  const SlottedStub = {
    name: 'SlottedStub',
    inject: ['canCreateTestCase'],
    template: `<span class="can-create-test-case">{{ canCreateTestCase }}</span>`,
  };

  const createComponent = () => {
    wrapper = mount(WorkItemMetadataProvider, {
      apolloProvider: createMockApollo([
        [workItemMetadataQuery, jest.fn().mockResolvedValue(mockMetadataQueryResponse)],
        [
          workItemTypesConfigurationQuery,
          jest.fn().mockResolvedValue(mockWorkItemTypesConfigurationResponse),
        ],
      ]),
      propsData: {
        fullPath: 'my-group',
      },
      slots: {
        default: SlottedStub,
      },
    });

    return waitForPromises();
  };

  it('provides canCreateTestCase from the createTestCase user permission', async () => {
    await createComponent();

    expect(wrapper.find('.can-create-test-case').text()).toBe('true');
  });
});
