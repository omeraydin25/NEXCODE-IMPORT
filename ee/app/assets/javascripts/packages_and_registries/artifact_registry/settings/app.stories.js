import createMockApollo from 'helpers/mock_apollo_helper';
import {
  CLIENT_BASE_URL,
  ORGANIZATION_GID,
  mockArtifactRegistry,
  mockArtifactRegistryResponse,
} from 'ee_jest/packages_and_registries/artifact_registry/mock_data';
import getArtifactRegistryQuery from '../graphql/queries/get_artifact_registry.query.graphql';
import App from './app.vue';
// The page loads this bundle; it spaces and divides the settings blocks.
import '../../../../../../../app/assets/stylesheets/page_bundles/settings.scss';

export default {
  component: App,
  title: 'ee/packages_and_registries/artifact_registry/settings/app',
};

const createTemplate =
  (status) =>
  (_, { argTypes }) => ({
    components: { App },
    props: Object.keys(argTypes),
    apolloProvider: createMockApollo([
      [
        getArtifactRegistryQuery,
        () => Promise.resolve(mockArtifactRegistryResponse(mockArtifactRegistry({ status }))),
      ],
    ]),
    provide: {
      organizationGid: ORGANIZATION_GID,
      organizationId: '1',
      clientBaseUrl: CLIENT_BASE_URL,
    },
    template: '<app v-bind="$props" />',
  });

const defaultArgs = {
  gitlabComSubscriptions: false,
  subscriptionsUrl: 'https://customers.gitlab.com',
  supportUrl: 'https://support.gitlab.com',
};

export const Default = createTemplate('active');
Default.args = defaultArgs;

export const Suspended = createTemplate('suspended');
Suspended.args = defaultArgs;

export const LimitBlockedGitLabCom = createTemplate('limit_blocked');
LimitBlockedGitLabCom.args = { ...defaultArgs, gitlabComSubscriptions: true };
