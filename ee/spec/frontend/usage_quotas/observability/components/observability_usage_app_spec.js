import ObservabilityUsageApp from 'ee/usage_quotas/observability/components/observability_usage_app.vue';
import ObservabilityUsage from 'ee/usage_quotas/observability/components/observability_usage.vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import * as observabilityClient from '~/observability/client';
import { createMockClient, mockApiConfig } from 'helpers/mock_observability_client';

describe('ObservabilityUsageApp', () => {
  let wrapper;

  const observabilityClientMock = createMockClient();

  const mountComponent = () => {
    wrapper = shallowMountExtended(ObservabilityUsageApp, {
      provide: {
        apiConfig: { ...mockApiConfig },
      },
    });
  };

  beforeEach(() => {
    jest.spyOn(observabilityClient, 'buildClient').mockReturnValue(observabilityClientMock);

    mountComponent();
  });

  it('renders the ObservabilityUsage', () => {
    expect(wrapper.findComponent(ObservabilityUsage).exists()).toBe(true);
  });

  it('builds the observability client', () => {
    expect(observabilityClient.buildClient).toHaveBeenCalledWith(mockApiConfig);
  });
});
