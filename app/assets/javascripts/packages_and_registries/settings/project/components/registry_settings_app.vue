<script>
import PackageRegistrySection from '~/packages_and_registries/settings/project/components/package_registry_section.vue';
import ContainerRegistrySection from '~/packages_and_registries/settings/project/components/container_registry_section.vue';

export default {
  name: 'RegistrySettingsApp',
  components: {
    ContainerRegistrySection,
    PackageRegistrySection,
  },
  inject: ['showContainerRegistrySettings', 'showPackageRegistrySettings'],
};
</script>

<template>
  <div
    data-testid="packages-and-registries-project-settings"
    class="js-hide-when-nothing-matches-search"
  >
    <package-registry-section v-if="showPackageRegistrySettings" />
    <container-registry-section v-if="showContainerRegistrySettings" />
  </div>
</template>
