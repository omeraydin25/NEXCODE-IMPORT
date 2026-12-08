import RegistryReadOnlyAlert from './registry_read_only_alert.vue';

export default {
  component: RegistryReadOnlyAlert,
  title: 'ee/packages_and_registries/artifact_registry/components/registry_read_only_alert',
};

const Template = (_, { argTypes }) => ({
  components: { RegistryReadOnlyAlert },
  props: Object.keys(argTypes),
  template: '<registry-read-only-alert v-bind="$props" />',
});

const defaultArgs = {
  gitlabComSubscriptions: false,
  subscriptionsUrl: 'https://customers.gitlab.com',
  supportUrl: 'https://support.gitlab.com',
};

export const Suspended = Template.bind({});
Suspended.args = { ...defaultArgs, registryStatus: 'suspended' };

export const LimitBlockedGitLabCom = Template.bind({});
LimitBlockedGitLabCom.args = {
  ...defaultArgs,
  registryStatus: 'limit_blocked',
  gitlabComSubscriptions: true,
};

export const LimitBlockedSelfManaged = Template.bind({});
LimitBlockedSelfManaged.args = { ...defaultArgs, registryStatus: 'limit_blocked' };
