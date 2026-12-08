import { GlAlert, GlModal } from '@gitlab/ui';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RevokeAccessModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/revoke_access_modal.vue';

describe('ArtifactRegistryRevokeAccessModal', () => {
  let wrapper;

  const findModal = () => wrapper.findComponent(GlModal);
  const findBody = () => wrapper.findByTestId('body');
  const findErrors = () => wrapper.findComponent(GlAlert);

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(RevokeAccessModal, {
      propsData: { visible: true, title: 'Remove member', actionText: 'Remove', ...props },
      slots: { default: '<p data-testid="body">Are you sure?</p>' },
      stubs: {
        GlModal: stubComponent(GlModal, { template: RENDER_ALL_SLOTS_TEMPLATE }),
      },
    });
  };

  const hide = () => {
    const event = { preventDefault: jest.fn() };
    findModal().vm.$emit('hide', event);

    return event;
  };

  it('is a medium modal with the given title that an overlay click does not close', () => {
    createComponent();

    expect(findModal().props()).toMatchObject({
      visible: true,
      title: 'Remove member',
      size: 'md',
    });
    expect(findModal().attributes()).toHaveProperty('no-close-on-backdrop');
  });

  it('offers Cancel and a danger action with the given text', () => {
    createComponent();

    expect(findModal().props('actionCancel')).toEqual({ text: 'Cancel' });
    expect(findModal().props('actionPrimary')).toEqual({
      text: 'Remove',
      attributes: { variant: 'danger', loading: false },
    });
  });

  it('renders the body it is given', () => {
    createComponent();

    expect(findBody().text()).toBe('Are you sure?');
  });

  it('renders no alert without errors', () => {
    createComponent();

    expect(findErrors().exists()).toBe(false);
  });

  it('shows one error as plain text in a danger alert that cannot be dismissed', () => {
    createComponent({ errors: ['Assignee not found.'] });

    expect(findErrors().props()).toMatchObject({ variant: 'danger', dismissible: false });
    expect(findErrors().text()).toBe('Assignee not found.');
    expect(findErrors().find('li').exists()).toBe(false);
    expect(findBody().exists()).toBe(true);
  });

  it('lists several errors', () => {
    createComponent({ errors: ['Assignee not found.', 'Try again later.'] });

    expect(
      findErrors()
        .findAll('li')
        .wrappers.map((li) => li.text()),
    ).toEqual(['Assignee not found.', 'Try again later.']);
  });

  it('returns focus to the control that opened it', () => {
    const returnFocus = '#member-actions-1-901';
    createComponent({ returnFocus });

    expect(findModal().vm.$attrs['return-focus']).toBe(returnFocus);
  });

  it('asks to revoke only when confirmed, and stays open for the result', () => {
    createComponent();
    const event = { preventDefault: jest.fn() };

    expect(wrapper.emitted('confirm')).toBeUndefined();

    findModal().vm.$emit('primary', event);

    expect(wrapper.emitted('confirm')).toEqual([[]]);
    expect(event.preventDefault).toHaveBeenCalled();
  });

  it('reports a close and the end of its closing', () => {
    createComponent();

    findModal().vm.$emit('change', false);
    findModal().vm.$emit('hidden');

    expect(wrapper.emitted('change')).toEqual([[false]]);
    expect(wrapper.emitted('hidden')).toEqual([[]]);
  });

  describe('while the revoke is in flight', () => {
    beforeEach(() => {
      createComponent({ loading: true });
    });

    it('shows the action as loading', () => {
      expect(findModal().props('actionPrimary').attributes.loading).toBe(true);
    });

    it('stays open', () => {
      expect(hide().preventDefault).toHaveBeenCalled();
    });
  });

  it('can close when no revoke is in flight', () => {
    createComponent();

    expect(hide().preventDefault).not.toHaveBeenCalled();
  });
});
