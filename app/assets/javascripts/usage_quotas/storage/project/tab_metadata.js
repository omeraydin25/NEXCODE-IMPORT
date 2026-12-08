import { createAsyncTabContentWrapper } from '~/usage_quotas/components/async_tab_content_wrapper';
import { getStorageTabMetadata } from '../utils';
import { parseProjectProvideData } from './utils';

export const getProjectStorageTabMetadata = () => {
  const ProjectStorageUsageApp = () => {
    const component = import(
      /* webpackChunkName: 'uq_storage_project' */ './components/project_storage_usage_app.vue'
    );
    return createAsyncTabContentWrapper(component);
  };

  return getStorageTabMetadata({
    vueComponent: ProjectStorageUsageApp,
    parseProvideData: parseProjectProvideData,
  });
};
