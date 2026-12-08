import { GlModal } from '@gitlab/ui';
import { nextTick } from 'vue';
import { stubComponent } from 'helpers/stub_component';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DeleteArtifactModal from 'ee/packages_and_registries/artifact_registry/repositories/components/delete_artifact_modal.vue';

describe('ArtifactRegistryDeleteArtifactModal', () => {
  let wrapper;

  const IMAGE = { id: 'img-1', name: 'payment-service' };
  const MAVEN_PACKAGE = { id: 'pkg-1', groupId: 'com.company.payment', artifactId: 'core' };
  const NPM_PACKAGE = { id: 'pkg-2', name: '@acme/ui-components' };

  const findModal = () => wrapper.findComponent(GlModal);
  const findPhraseLabel = () => wrapper.findByTestId('confirm-danger-phrase');
  const findConsequenceCopy = () => wrapper.findByTestId('confirm-danger-warning');
  const findConfirmationInput = () => wrapper.findComponentByTestId('confirm-danger-field');
  const findPrimaryAction = () => findModal().props('actionPrimary');

  const createComponent = (props = {}) => {
    wrapper = mountExtended(DeleteArtifactModal, {
      propsData: { target: MAVEN_PACKAGE, format: 'MAVEN', ...props },
      stubs: { GlModal: stubComponent(GlModal) },
    });
  };

  const typeName = async (name) => {
    await findConfirmationInput().vm.$emit('input', name);
  };

  it('stays closed while no target is set', () => {
    createComponent({ target: null });

    expect(findModal().props('visible')).toBe(false);
  });

  it('opens once a target is set', () => {
    createComponent();

    expect(findModal().props('visible')).toBe(true);
  });

  describe('the copy', () => {
    it.each`
      format      | target           | title                | phraseLabel                                                           | consequence                                                                                                                  | actionText
      ${'DOCKER'} | ${IMAGE}         | ${'Delete image?'}   | ${'Type the image name below to confirm: payment-service'}            | ${'This action permanently deletes image payment-service and all of its manifests. This action cannot be undone.'}           | ${'Delete image'}
      ${'OCI'}    | ${IMAGE}         | ${'Delete image?'}   | ${'Type the image name below to confirm: payment-service'}            | ${'This action permanently deletes image payment-service and all of its manifests. This action cannot be undone.'}           | ${'Delete image'}
      ${'MAVEN'}  | ${MAVEN_PACKAGE} | ${'Delete package?'} | ${'Type the package name below to confirm: com.company.payment:core'} | ${'This action permanently deletes package com.company.payment:core and all of its versions. This action cannot be undone.'} | ${'Delete package'}
      ${'NPM'}    | ${NPM_PACKAGE}   | ${'Delete package?'} | ${'Type the package name below to confirm: @acme/ui-components'}      | ${'This action permanently deletes package @acme/ui-components and all of its versions. This action cannot be undone.'}      | ${'Delete package'}
    `(
      'names a $format deletion the way its family is named',
      ({ format, target, title, phraseLabel, consequence, actionText }) => {
        createComponent({ format, target });

        expect(findModal().props('title')).toBe(title);
        expect(findPhraseLabel().text()).toBe(phraseLabel);
        expect(findConsequenceCopy().text()).toBe(consequence);
        expect(findPrimaryAction().text).toBe(actionText);
        expect(findPrimaryAction().attributes.variant).toBe('danger');
      },
    );

    it('shows the name in bold in the warning', () => {
      createComponent();

      expect(findConsequenceCopy().find('strong').text()).toBe('com.company.payment:core');
    });

    it('carries an accessible name before it has ever opened', () => {
      createComponent({ target: null });

      expect(findModal().props('visible')).toBe(false);
      expect(findModal().props('title')).toBe('Delete package?');
    });

    it('holds the name after the target is cleared, so the copy survives the fade', async () => {
      createComponent();

      await wrapper.setProps({ target: null });

      expect(findModal().props('visible')).toBe(false);
      expect(findPhraseLabel().text()).toBe(
        'Type the package name below to confirm: com.company.payment:core',
      );
    });

    describe('when it opens on a different target', () => {
      beforeEach(async () => {
        createComponent({ format: 'NPM', target: NPM_PACKAGE });

        await wrapper.setProps({ target: null });
        await wrapper.setProps({ target: { id: 'pkg-3', name: 'left-pad' } });
      });

      it('names the new artifact', () => {
        expect(findPhraseLabel().text()).toBe('Type the package name below to confirm: left-pad');
      });
    });
  });

  describe('the confirmation gate', () => {
    beforeEach(() => {
      createComponent();
    });

    it('keeps the confirm action disabled until the typed name matches', async () => {
      expect(findPrimaryAction().attributes.disabled).toBe(true);

      await typeName('com.company.payment');

      expect(findPrimaryAction().attributes.disabled).toBe(true);

      await typeName('com.company.payment:core');

      expect(findPrimaryAction().attributes.disabled).toBe(false);
    });

    it('asks for the name of the artifact it opened on, not an earlier one', async () => {
      await wrapper.setProps({ target: null });
      await wrapper.setProps({ target: { id: 'pkg-3', groupId: 'org.acme', artifactId: 'ui' } });
      await nextTick();

      await typeName('com.company.payment:core');

      expect(findPrimaryAction().attributes.disabled).toBe(true);

      await typeName('org.acme:ui');

      expect(findPrimaryAction().attributes.disabled).toBe(false);
    });
  });

  describe('what it emits', () => {
    beforeEach(() => {
      createComponent();
    });

    it('emits the target on confirm', () => {
      findModal().vm.$emit('primary');

      expect(wrapper.emitted('confirm')).toEqual([[MAVEN_PACKAGE]]);
    });

    it('clears the target when it closes', () => {
      findModal().vm.$emit('change', false);

      expect(wrapper.emitted('change')).toEqual([[null]]);
    });

    it('emits nothing when it opens', () => {
      findModal().vm.$emit('change', true);

      expect(wrapper.emitted('change')).toBeUndefined();
      expect(wrapper.emitted('confirm')).toBeUndefined();
    });
  });
});
