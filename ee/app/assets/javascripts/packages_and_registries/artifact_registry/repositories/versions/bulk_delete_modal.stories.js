import BulkDeleteModal from './bulk_delete_modal.vue';

export default {
  component: BulkDeleteModal,
  title: 'ee/packages_and_registries/artifact_registry/repositories/versions/bulk_delete_modal',
};

const Template = (args, { argTypes }) => ({
  components: { BulkDeleteModal },
  props: Object.keys(argTypes),
  template: '<bulk-delete-modal :key="family" v-bind="$props" />',
});

export const Versions = Template.bind({});
Versions.args = { visible: true, family: 'packages', count: 1000 };

export const Manifests = Template.bind({});
Manifests.args = { visible: true, family: 'containers', count: 16 };

export const ManifestsWithSkippedWarning = Template.bind({});
ManifestsWithSkippedWarning.args = { ...Manifests.args, skipsManifests: true };

export const Deleting = Template.bind({});
Deleting.args = { ...Versions.args, loading: true };
