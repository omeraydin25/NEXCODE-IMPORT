import { nextTick } from 'vue';
import { GlCollapsibleListbox, GlModal, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ModeSwitch from 'ee/policy_store/components/detail/mode_switch.vue';

describe('PolicyStoreModeSwitch', () => {
  let wrapper;

  const createComponent = ({ props = {} } = {}) => {
    wrapper = shallowMountExtended(ModeSwitch, {
      propsData: { mode: 'audit', ...props },
      stubs: { GlSprintf },
    });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findModal = () => wrapper.findComponent(GlModal);

  const select = async (mode) => {
    findListbox().vm.$emit('select', mode);
    await nextTick();
  };

  describe('by default', () => {
    beforeEach(() => {
      createComponent();
    });

    it('offers the modes in order, selecting the current one', () => {
      expect(findListbox().props('selected')).toBe('audit');
      expect(
        findListbox()
          .props('items')
          .map(({ value }) => value),
      ).toEqual(['enforce', 'warn', 'audit']);
    });

    it('is named by its visible Mode label', () => {
      const labelId = findListbox().props('toggleAriaLabelledBy');

      expect(wrapper.find(`#${labelId}`).text()).toBe('Mode');
    });

    it('keeps the confirmation closed', () => {
      expect(findModal().props('visible')).toBe(false);
    });
  });

  describe('when another mode is chosen', () => {
    beforeEach(async () => {
      createComponent();
      await select('warn');
    });

    it('asks for confirmation naming the change and what it means', () => {
      expect(findModal().props()).toMatchObject({
        visible: true,
        title: 'Switch this policy to Warn?',
        actionPrimary: { text: 'Switch to Warn' },
        actionCancel: { text: 'Cancel' },
      });
      expect(wrapper.findByTestId('mode-switch-change').text()).toBe('Mode: Audit → Warn');
      expect(wrapper.findByTestId('mode-switch-body').text()).toBe(
        'People see a warning when they break this policy. Nothing is blocked or changed, and nothing already corrected is undone.',
      );
    });

    it('emits the new mode on confirm', () => {
      findModal().vm.$emit('primary');

      expect(wrapper.emitted('change')).toEqual([['warn']]);
    });

    it('emits nothing and closes on cancel', async () => {
      findModal().vm.$emit('hidden');
      await nextTick();

      expect(wrapper.emitted('change')).toBeUndefined();
      expect(findModal().props('visible')).toBe(false);
    });
  });

  describe('when demoting to Audit', () => {
    beforeEach(async () => {
      createComponent({ props: { mode: 'enforce' } });
      await select('audit');
    });

    it('says nothing already corrected is undone', () => {
      expect(wrapper.findByTestId('mode-switch-change').text()).toBe('Mode: Enforce → Audit');
      expect(wrapper.findByTestId('mode-switch-demotion').text()).toBe(
        'Nothing already corrected is undone.',
      );
    });
  });

  describe('when promoting to Enforce', () => {
    beforeEach(async () => {
      createComponent();
      await select('enforce');
    });

    it('shows the Enforce copy without a demotion note', () => {
      expect(findModal().props('title')).toBe('Switch this policy to Enforce?');
      expect(wrapper.findByTestId('mode-switch-demotion').exists()).toBe(false);
    });
  });

  describe('while a change is saving', () => {
    beforeEach(() => {
      createComponent({ props: { loading: true } });
    });

    it('marks the control busy', () => {
      expect(findListbox().props('loading')).toBe(true);
    });
  });
});
