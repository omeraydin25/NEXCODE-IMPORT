import VersionListNoMatchState from './version_list_no_match_state.vue';

export default {
  component: VersionListNoMatchState,
  title:
    'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_no_match_state',
};

const Template = (format) => () => ({
  components: { VersionListNoMatchState },
  data() {
    return { format };
  },
  template: '<version-list-no-match-state :format="format" />',
});

export const Versions = Template('MAVEN');

export const Manifests = Template('DOCKER');
