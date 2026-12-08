import { nextTick } from 'vue';
import { GlFormCheckbox, GlPopover } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DuoModelRoutingSettings from 'ee/ai/settings/components/duo_model_routing_settings.vue';

describe('DuoModelRoutingSettings', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(DuoModelRoutingSettings, {
      propsData: {
        experimentFeaturesEnabled: true,
        ...props,
      },
      stubs: { GlFormCheckbox },
    });
  };

  const findCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findFeaturePreviewHint = () =>
    wrapper.findByTestId('auto-model-routing-feature-preview-hint');
  const findPopover = () => wrapper.findComponent(GlPopover);

  it('renders the section heading', () => {
    createComponent();

    expect(wrapper.find('h2').text()).toBe('Model routing');
  });

  it('renders the heading with the sectioned heading tag', () => {
    createComponent({ sectioned: true, sectionedHeadingTag: 'h5' });

    expect(wrapper.find('h5').text()).toBe('Model routing');
  });

  it('renders the checkbox label', () => {
    createComponent();

    expect(findCheckbox().text()).toContain('Allow auto model routing for GitLab Duo Developer');
  });

  it('renders the popover', () => {
    createComponent();

    expect(findPopover().text()).toBe(
      'Allow GitLab to select and change models automatically for GitLab Duo Developer.',
    );
  });

  describe('when Feature preview is off', () => {
    beforeEach(() => {
      createComponent({ experimentFeaturesEnabled: false, autoModelRoutingEnabled: true });
    });

    it('disables the checkbox', () => {
      expect(findCheckbox().props('disabled')).toBe(true);
    });

    it('unchecks the checkbox even when Auto is saved as on', () => {
      expect(findCheckbox().props('checked')).toBe(false);
    });

    it('shows the Feature preview hint', () => {
      expect(findFeaturePreviewHint().exists()).toBe(true);
    });
  });

  describe('when Feature preview is on', () => {
    it('enables the checkbox', () => {
      createComponent();

      expect(findCheckbox().props('disabled')).toBe(false);
    });

    it('hides the Feature preview hint', () => {
      createComponent();

      expect(findFeaturePreviewHint().exists()).toBe(false);
    });

    it.each`
      autoModelRoutingEnabled | checked
      ${null}                 | ${false}
      ${true}                 | ${true}
      ${false}                | ${false}
    `(
      'renders checked as $checked when Auto is saved as $autoModelRoutingEnabled',
      ({ autoModelRoutingEnabled, checked }) => {
        createComponent({ autoModelRoutingEnabled });

        expect(findCheckbox().props('checked')).toBe(checked);
      },
    );
  });

  describe('when Feature preview is turned on in the form', () => {
    it.each`
      autoModelRoutingEnabled | checked
      ${null}                 | ${true}
      ${true}                 | ${true}
      ${false}                | ${false}
    `(
      'renders checked as $checked when Auto is saved as $autoModelRoutingEnabled',
      async ({ autoModelRoutingEnabled, checked }) => {
        createComponent({ experimentFeaturesEnabled: false, autoModelRoutingEnabled });

        await wrapper.setProps({ experimentFeaturesEnabled: true });

        expect(findCheckbox().props('checked')).toBe(checked);
      },
    );
  });

  describe('when Feature preview is turned off and on again in the form', () => {
    it.each`
      autoModelRoutingEnabled | checked
      ${null}                 | ${true}
      ${true}                 | ${true}
      ${false}                | ${false}
    `(
      'renders checked as $checked when Auto is saved as $autoModelRoutingEnabled',
      async ({ autoModelRoutingEnabled, checked }) => {
        createComponent({ autoModelRoutingEnabled });

        await wrapper.setProps({ experimentFeaturesEnabled: false });
        await wrapper.setProps({ experimentFeaturesEnabled: true });

        expect(findCheckbox().props('checked')).toBe(checked);
      },
    );
  });

  describe('when the checkbox changes', () => {
    beforeEach(async () => {
      createComponent({ autoModelRoutingEnabled: null });

      findCheckbox().vm.$emit('change', true);
      await nextTick();
    });

    it('emits the new value', () => {
      expect(wrapper.emitted('change')).toEqual([[true]]);
    });

    it('renders the new value', () => {
      expect(findCheckbox().props('checked')).toBe(true);
    });

    it('unchecks the checkbox when Feature preview is turned off', async () => {
      await wrapper.setProps({ experimentFeaturesEnabled: false });

      expect(findCheckbox().props('checked')).toBe(false);
    });
  });

  describe('value to save', () => {
    const clickCheckbox = async (values) => {
      for (const value of values) {
        findCheckbox().vm.$emit('change', value);
        // eslint-disable-next-line no-await-in-loop
        await nextTick();
      }
    };
    const lastEmitted = () => wrapper.emitted('change')?.at(-1)[0] ?? null;

    it.each`
      autoModelRoutingEnabled | turnedOnInForm | values           | expected
      ${null}                 | ${false}       | ${[true]}        | ${true}
      ${null}                 | ${false}       | ${[true, false]} | ${null}
      ${null}                 | ${true}        | ${[false]}       | ${false}
      ${null}                 | ${true}        | ${[false, true]} | ${null}
      ${true}                 | ${false}       | ${[false]}       | ${false}
      ${true}                 | ${false}       | ${[false, true]} | ${null}
      ${false}                | ${false}       | ${[true]}        | ${true}
      ${false}                | ${false}       | ${[true, false]} | ${null}
    `(
      'emits $expected when Auto is saved as $autoModelRoutingEnabled, Feature preview is turned on in the form: $turnedOnInForm, and the checkbox changes to $values',
      async ({ autoModelRoutingEnabled, turnedOnInForm, values, expected }) => {
        createComponent({ autoModelRoutingEnabled, experimentFeaturesEnabled: !turnedOnInForm });
        if (turnedOnInForm) await wrapper.setProps({ experimentFeaturesEnabled: true });

        await clickCheckbox(values);

        expect(lastEmitted()).toBe(expected);
      },
    );

    it('emits null when Feature preview is turned off again after a change', async () => {
      createComponent({ autoModelRoutingEnabled: null, experimentFeaturesEnabled: false });
      await wrapper.setProps({ experimentFeaturesEnabled: true });
      await clickCheckbox([false]);

      await wrapper.setProps({ experimentFeaturesEnabled: false });

      expect(wrapper.emitted('change')).toEqual([[false], [null]]);
    });

    it('emits nothing when Feature preview is turned on in the form and the checkbox does not change', async () => {
      createComponent({ autoModelRoutingEnabled: null, experimentFeaturesEnabled: false });

      await wrapper.setProps({ experimentFeaturesEnabled: true });

      expect(wrapper.emitted('change')).toBeUndefined();
    });

    it('emits null when Feature preview is turned off after a change', async () => {
      createComponent({ autoModelRoutingEnabled: null, experimentFeaturesEnabled: true });
      await clickCheckbox([true]);

      await wrapper.setProps({ experimentFeaturesEnabled: false });

      expect(wrapper.emitted('change')).toEqual([[true], [null]]);
    });

    describe('when Feature preview is saved as on and turned off and on again in the form', () => {
      const toggleFeaturePreview = async () => {
        await wrapper.setProps({ experimentFeaturesEnabled: false });
        await wrapper.setProps({ experimentFeaturesEnabled: true });
      };

      it('emits true when Auto was never set', async () => {
        createComponent({ autoModelRoutingEnabled: null });

        await toggleFeaturePreview();

        expect(wrapper.emitted('change')).toEqual([[true]]);
      });

      it('emits null when Auto was never set and the checkbox is unchecked', async () => {
        createComponent({ autoModelRoutingEnabled: null });
        await toggleFeaturePreview();

        await clickCheckbox([false]);

        expect(lastEmitted()).toBe(null);
      });

      it('checks Auto when the checkbox was checked and unchecked before', async () => {
        createComponent({ autoModelRoutingEnabled: null });
        await clickCheckbox([true, false]);

        await toggleFeaturePreview();

        expect(findCheckbox().props('checked')).toBe(true);
        expect(lastEmitted()).toBe(true);
      });

      it('keeps Auto unchecked when it was unchecked after Feature preview checked it', async () => {
        createComponent({ autoModelRoutingEnabled: null });
        await toggleFeaturePreview();
        await clickCheckbox([false]);

        await toggleFeaturePreview();

        expect(findCheckbox().props('checked')).toBe(false);
        expect(lastEmitted()).toBe(null);
      });

      it.each([true, false])('emits nothing when Auto is saved as %s', async (saved) => {
        createComponent({ autoModelRoutingEnabled: saved });

        await toggleFeaturePreview();

        expect(wrapper.emitted('change')).toBeUndefined();
      });
    });
  });
});
