import { createAsyncTabContentWrapper } from '~/usage_quotas/components/async_tab_content_wrapper';
import { getTransferTabMetadata } from './utils';

export const getGroupTransferTabMetadata = () => {
  const GroupTransferUsageApp = () => {
    const component = import(
      /* webpackChunkName: 'uq_transfer_group' */ './components/group_transfer_usage_app.vue'
    );
    return createAsyncTabContentWrapper(component);
  };
  return getTransferTabMetadata({ vueComponent: GroupTransferUsageApp });
};
