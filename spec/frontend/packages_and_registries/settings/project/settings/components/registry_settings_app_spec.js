import { shallowMount } from '@vue/test-utils';
import RegistrySettingsApp from '~/packages_and_registries/settings/project/components/registry_settings_app.vue';
import PackageRegistrySection from '~/packages_and_registries/settings/project/components/package_registry_section.vue';
import ContainerRegistrySection from '~/packages_and_registries/settings/project/components/container_registry_section.vue';

describe('Registry Settings app', () => {
  let wrapper;

  const findContainerRegistrySection = () => wrapper.findComponent(ContainerRegistrySection);
  const findPackageRegistrySection = () => wrapper.findComponent(PackageRegistrySection);

  const defaultProvide = {
    showContainerRegistrySettings: true,
    showPackageRegistrySettings: true,
  };

  const mountComponent = (provide = defaultProvide) => {
    wrapper = shallowMount(RegistrySettingsApp, {
      provide,
    });
  };

  describe('settings', () => {
    it.each`
      showContainerRegistrySettings | showPackageRegistrySettings
      ${true}                       | ${false}
      ${true}                       | ${true}
      ${false}                      | ${true}
      ${false}                      | ${false}
    `(
      'container registry section $showContainerRegistrySettings and package registry section is $showPackageRegistrySettings',
      ({ showContainerRegistrySettings, showPackageRegistrySettings }) => {
        mountComponent({
          ...defaultProvide,
          showContainerRegistrySettings,
          showPackageRegistrySettings,
        });

        expect(findContainerRegistrySection().exists()).toBe(showContainerRegistrySettings);
        expect(findPackageRegistrySection().exists()).toBe(showPackageRegistrySettings);
      },
    );
  });
});
