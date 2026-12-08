import { GlAlert, GlModal } from '@gitlab/ui';
import { stubComponent } from 'helpers/stub_component';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import BulkDeleteModal from 'ee/packages_and_registries/artifact_registry/repositories/versions/bulk_delete_modal.vue';

describe('ArtifactRegistryBulkDeleteModal', () => {
  let wrapper;

  const findModal = () => wrapper.findComponent(GlModal);
  const findBody = () => wrapper.findByTestId('confirm-danger-warning');
  const findWarning = () => wrapper.findComponent(GlAlert);
  const findPhraseLabel = () => wrapper.findByTestId('confirm-danger-phrase');
  const findConfirmationInput = () => wrapper.findComponentByTestId('confirm-danger-field');
  const findPrimaryAction = () => findModal().props('actionPrimary');

  const createComponent = (props = {}) => {
    wrapper = mountExtended(BulkDeleteModal, {
      propsData: { visible: true, family: 'packages', count: 1000, ...props },
      // The real GlModal renders its content only once shown; the stub renders it and keeps
      // `actionPrimary`, where the confirm button's state lives, readable.
      stubs: { GlModal: stubComponent(GlModal) },
    });
  };

  const typePhrase = (phrase) => findConfirmationInput().vm.$emit('input', phrase);

  const confirm = () => {
    const event = { preventDefault: jest.fn() };
    findModal().vm.$emit('primary', event);

    return event;
  };

  describe.each`
    family          | title                  | body                                                                                                      | actionText
    ${'packages'}   | ${'Delete versions?'}  | ${'This action permanently deletes 1,000 versions and all of their files. This action cannot be undone.'} | ${'Delete versions'}
    ${'containers'} | ${'Delete manifests?'} | ${'This action permanently deletes 1,000 manifests and all of their tags. This action cannot be undone.'} | ${'Delete manifests'}
  `('on the $family list', ({ family, title, body, actionText }) => {
    beforeEach(() => {
      createComponent({ family });
    });

    it('opens on the count it was given', () => {
      expect(findModal().props('visible')).toBe(true);
    });

    it('names the target in its title', () => {
      expect(findModal().props('title')).toBe(title);
    });

    it('says how many go, what goes with them, and that the delete is permanent', () => {
      expect(findBody().text()).toBe(body);
    });

    it('mentions no trash or recovery', () => {
      expect(wrapper.text()).not.toMatch(/trash|recover|restore/i);
    });

    it('keeps the destructive styling on a confirm button named after the delete', () => {
      expect(findPrimaryAction()).toMatchObject({
        text: actionText,
        attributes: { variant: 'danger' },
      });
    });

    it('shows no skipped-manifest warning', () => {
      expect(findWarning().exists()).toBe(false);
    });
  });

  describe.each`
    family          | body
    ${'packages'}   | ${'This action permanently deletes 1 version and all of its files. This action cannot be undone.'}
    ${'containers'} | ${'This action permanently deletes 1 manifest and all of its tags. This action cannot be undone.'}
  `('when one $family entry is selected', ({ family, body }) => {
    beforeEach(() => {
      createComponent({ family, count: 1 });
    });

    it('names it in the singular', () => {
      expect(findBody().text()).toBe(body);
    });
  });

  describe('when a selected manifest names a parent outside the selection', () => {
    beforeEach(() => {
      createComponent({ family: 'containers', count: 16, skipsManifests: true });
    });

    it('warns that some manifests will be skipped', () => {
      expect(findWarning().props()).toMatchObject({
        variant: 'warning',
        title: "Some manifests won't be deleted",
        dismissible: false,
      });
      expect(findWarning().text()).toContain(
        'Manifests that belong to an unselected index will be skipped. To delete them, select or delete their parent index first.',
      );
    });

    it('names no count', () => {
      expect(findBody().text()).toBe(
        'This action permanently deletes the selected manifests and all of their tags. This action cannot be undone.',
      );
    });
  });

  describe('when the warning flag reaches the versions list', () => {
    beforeEach(() => {
      createComponent({ family: 'packages', count: 3, skipsManifests: true });
    });

    it('keeps the counted body and shows no warning', () => {
      expect(findWarning().exists()).toBe(false);
      expect(findBody().text()).toBe(
        'This action permanently deletes 3 versions and all of their files. This action cannot be undone.',
      );
    });
  });

  describe('the typed phrase', () => {
    beforeEach(() => {
      createComponent();
    });

    it('asks for delete', () => {
      expect(findPhraseLabel().text()).toBe('Enter the following to confirm: delete');
    });

    it('keeps confirm disabled until the phrase matches', async () => {
      expect(findPrimaryAction().attributes.disabled).toBe(true);

      await typePhrase('delet');

      expect(findPrimaryAction().attributes.disabled).toBe(true);

      await typePhrase('delete');

      expect(findPrimaryAction().attributes.disabled).toBe(false);
    });

    it('ignores case and surrounding spaces', async () => {
      await typePhrase('  DeLeTe ');

      expect(findPrimaryAction().attributes.disabled).toBe(false);
    });
  });

  describe('when confirmed', () => {
    let event;

    beforeEach(async () => {
      createComponent();
      await typePhrase('delete');

      event = confirm();
    });

    it('emits confirm once', () => {
      expect(wrapper.emitted('confirm')).toEqual([[]]);
    });

    it('keeps the dialog open rather than closing on the click', () => {
      expect(event.preventDefault).toHaveBeenCalledTimes(1);
      expect(wrapper.emitted('change')).toBeUndefined();
    });
  });

  describe('while the mutation runs', () => {
    beforeEach(async () => {
      createComponent({ loading: true });
      await typePhrase('delete');
    });

    it('shows the confirm button loading', () => {
      expect(findPrimaryAction().attributes.loading).toBe(true);
    });

    it('keeps Cancel enabled', () => {
      expect(findModal().props('actionCancel')).toEqual({ text: 'Cancel' });
    });

    it('sends no second confirm', () => {
      const event = confirm();

      expect(event.preventDefault).toHaveBeenCalledTimes(1);
      expect(wrapper.emitted('confirm')).toBeUndefined();
    });

    describe('when the mutation settles', () => {
      beforeEach(async () => {
        await wrapper.setProps({ loading: false });
      });

      it('closes', () => {
        expect(wrapper.emitted('change')).toEqual([[false]]);
      });
    });

    describe('when the dialog is closed first', () => {
      beforeEach(() => {
        findModal().vm.$emit('change', false);
      });

      it('closes without sending anything', () => {
        expect(wrapper.emitted('change')).toEqual([[false]]);
        expect(wrapper.emitted('confirm')).toBeUndefined();
      });
    });
  });

  describe('when cancelled', () => {
    beforeEach(() => {
      createComponent();
      findModal().vm.$emit('change', false);
    });

    it('closes and sends nothing', () => {
      expect(wrapper.emitted('change')).toEqual([[false]]);
      expect(wrapper.emitted('confirm')).toBeUndefined();
    });
  });

  describe('when it closes on a cleared selection', () => {
    beforeEach(async () => {
      createComponent({ family: 'containers', count: 16 });

      await wrapper.setProps({ visible: false, count: 0 });
    });

    it('keeps the count it opened on, so the copy survives the fade', () => {
      expect(findModal().props('visible')).toBe(false);
      expect(findBody().text()).toBe(
        'This action permanently deletes 16 manifests and all of their tags. This action cannot be undone.',
      );
    });
  });

  describe('when it reopens on a new selection', () => {
    beforeEach(async () => {
      createComponent({ count: 16, visible: false });

      await wrapper.setProps({ visible: true, count: 3 });
    });

    it('names the new count', () => {
      expect(findBody().text()).toBe(
        'This action permanently deletes 3 versions and all of their files. This action cannot be undone.',
      );
    });
  });
});
