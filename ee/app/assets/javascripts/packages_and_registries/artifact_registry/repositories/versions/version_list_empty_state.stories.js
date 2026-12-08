import { BASE_PATH } from 'ee_jest/packages_and_registries/artifact_registry/mock_data';
import { createRouter } from '../../router';
import VersionListEmptyState from './version_list_empty_state.vue';

export default {
  component: VersionListEmptyState,
  title:
    'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_empty_state',
};

const Template = (format) => () => ({
  components: { VersionListEmptyState },
  router: createRouter(BASE_PATH),
  data() {
    return { format };
  },
  template: '<version-list-empty-state name="my-repository" :format="format" />',
});

export const Maven = Template('MAVEN');

export const Npm = Template('NPM');

export const Docker = Template('DOCKER');

export const Oci = Template('OCI');
