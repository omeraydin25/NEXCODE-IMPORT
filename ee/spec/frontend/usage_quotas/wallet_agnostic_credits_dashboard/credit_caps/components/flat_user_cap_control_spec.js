import { GlBadge, GlButton, GlFormGroup, GlFormInputGroup, GlToggle } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import FlatUserCapControl from 'ee/usage_quotas/wallet_agnostic_credits_dashboard/credit_caps/components/flat_user_cap_control.vue';

describe('CreditCapsFlatUserCapControl', () => {
  /** @type {import('helpers/vue_test_utils_helper').ExtendedWrapper} */
  let wrapper;

  const createComponent = ({ propsData = {} } = {}) => {
    wrapper = shallowMountExtended(FlatUserCapControl, { propsData });
  };

  const findRoot = () => wrapper.findByTestId('flat-user-cap-control');
  const findTitle = () => wrapper.findByRole('heading');
  const findFormGroupLabels = () =>
    wrapper.findAllComponents(GlFormGroup).wrappers.map((group) => group.attributes('label'));
  const findBadges = () => wrapper.findAllComponents(GlBadge).wrappers.map((badge) => badge.text());
  const findDailyRow = () => wrapper.findByTestId('daily-cap-row');
  const findDailyInput = () => wrapper.findComponentByTestId('daily-cap-amount-input');
  const findDailyToggle = () => wrapper.findComponentByTestId('daily-cap-enabled-toggle');
  const findInputLabel = (inputId) => wrapper.find(`label[for="${inputId}"]`);
  const findBadge = () => wrapper.findComponent(GlBadge);
  const findToggle = () => wrapper.findComponent(GlToggle);
  const findInput = () => wrapper.findComponent(GlFormInputGroup);
  const findSaveButton = () => wrapper.findComponent(GlButton);
  const findForm = () => wrapper.find('form');

  describe('root element', () => {
    beforeEach(() => {
      createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
    });

    it('renders root with correct data-testid', () => {
      expect(findRoot().exists()).toBe(true);
    });
  });

  describe('badge', () => {
    describe('when flatUserCapEnabled is true', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
      });

      it('renders info badge', () => {
        expect(findBadge().attributes('variant')).toBe('info');
      });
    });

    describe('when flatUserCapEnabled is false', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: false } });
      });

      it('renders neutral badge', () => {
        expect(findBadge().attributes('variant')).toBe('neutral');
      });
    });
  });

  describe('toggle', () => {
    describe('when flatUserCapEnabled is true', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
      });

      it('has value true', () => {
        expect(findToggle().props('value')).toBe(true);
      });
    });

    describe('when flatUserCapEnabled is false', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: false } });
      });

      it('has value false', () => {
        expect(findToggle().props('value')).toBe(false);
      });
    });
  });

  describe('input', () => {
    describe('when flatUserCap is a positive number', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
      });

      it('displays the correct value', () => {
        expect(findInput().attributes('value')).toBe('500');
      });
    });

    describe('when flatUserCap is 0', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 0, flatUserCapEnabled: true } });
      });

      it('displays zero', () => {
        expect(findInput().attributes('value')).toBe('0');
      });
    });
  });

  describe('save button', () => {
    describe('when isSaving is false (default)', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
      });

      it('renders save button', () => {
        expect(findSaveButton().exists()).toBe(true);
      });

      it('is not in loading state', () => {
        expect(findSaveButton().props('loading')).toBe(false);
      });
    });

    describe('when isSaving is true', () => {
      beforeEach(() => {
        createComponent({
          propsData: { flatUserCap: 500, flatUserCapEnabled: true, isSaving: true },
        });
      });

      it('puts button in loading state', () => {
        expect(findSaveButton().props('loading')).toBe(true);
      });

      it('disables the input', () => {
        // Vue 3: disabled=false removes the attribute entirely (undefined); disabled=true renders as "disabled"
        expect(findInput().attributes('disabled')).toBeDefined();
        // Vue 2: disabled=false renders as the string "false"; disabled=true renders as "true"
        expect(findInput().attributes('disabled')).not.toBe('false');
      });

      it('disables the toggle', () => {
        expect(findToggle().props('disabled')).toBe(true);
      });
    });

    describe('when submitted', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
      });

      it('emits save with current draft values', async () => {
        await findForm().trigger('submit');

        expect(wrapper.emitted('save')).toEqual([[{ flatUserCap: 500, flatUserCapEnabled: true }]]);
      });
    });
  });

  describe('draft state', () => {
    describe('initialisation', () => {
      beforeEach(() => {
        createComponent({ propsData: { flatUserCap: 300, flatUserCapEnabled: false } });
      });

      it('initialises draft cap from prop', () => {
        expect(findInput().attributes('value')).toBe('300');
      });

      it('initialises draft enabled from prop', () => {
        expect(findToggle().props('value')).toBe(false);
      });
    });

    describe('when props update after a successful save', () => {
      beforeEach(async () => {
        createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
        await wrapper.setProps({ flatUserCap: 200, flatUserCapEnabled: false });
        await nextTick();
      });

      it('syncs draft cap to updated prop', () => {
        expect(findInput().attributes('value')).toBe('200');
      });

      it('syncs draft enabled to updated prop', () => {
        expect(findToggle().props('value')).toBe(false);
      });
    });
  });

  describe('save emit payload', () => {
    beforeEach(() => {
      createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
    });

    it('emits save with flatUserCap and flatUserCapEnabled', async () => {
      await findForm().trigger('submit');

      const [payload] = wrapper.emitted('save')[0];
      expect(payload).toEqual({ flatUserCap: 500, flatUserCapEnabled: true });
    });
  });

  describe('rendered text', () => {
    beforeEach(() => {
      createComponent({ propsData: { flatUserCap: 500, flatUserCapEnabled: true } });
    });

    it('renders the title and description', () => {
      expect(findTitle().text()).toBe('Default caps');
      expect(
        wrapper.findByText('Apply to all users unless an override replaces them.').exists(),
      ).toBe(true);
    });

    it('renders only the monthly badge', () => {
      expect(findBadges()).toEqual(['Monthly cap enabled']);
    });

    it('renders the monthly row labels', () => {
      expect(findFormGroupLabels()).toEqual(['Monthly cap', 'Monthly status']);
      expect(findInputLabel('flat-user-cap-input').text()).toBe('Monthly cap amount in credits');
      expect(findToggle().props('label')).toBe('Enforce monthly cap');
    });

    it('renders the monthly hints', () => {
      expect(wrapper.findByText('Per user, per month. Resets on the 1st.').exists()).toBe(true);
      expect(wrapper.findByText('When off, usage is tracked but not blocked.').exists()).toBe(true);
    });

    it('requires the monthly amount', () => {
      expect(findInput().attributes('required')).toBeDefined();
      expect(findInput().attributes('placeholder')).toBeUndefined();
    });

    it('does not render the daily row', () => {
      expect(findDailyRow().exists()).toBe(false);
    });
  });

  describe('when daily caps are shown', () => {
    const dailyProps = {
      flatUserCap: 500,
      flatUserCapEnabled: true,
      dailyCap: 50,
      dailyCapEnabled: false,
      showDailyCap: true,
    };

    describe('with both caps set', () => {
      beforeEach(() => {
        createComponent({ propsData: dailyProps });
      });

      it('mentions the daily cap in the description', () => {
        expect(
          wrapper
            .findByText(
              'Apply to all users unless an override replaces them. Daily caps count all usage, including usage covered by included credits. Usage is recorded with a short delay, so users might slightly exceed a cap.',
            )
            .exists(),
        ).toBe(true);
      });

      it('renders a badge for each cap', () => {
        expect(findBadges()).toEqual(['Monthly cap enabled', 'Daily cap disabled']);
      });

      it('renders the daily row', () => {
        expect(findFormGroupLabels()).toEqual([
          'Monthly cap',
          'Monthly status',
          'Daily cap',
          'Daily status',
        ]);
        expect(findInputLabel('daily-user-cap-input').text()).toBe('Daily cap amount in credits');
        expect(findDailyInput().attributes('value')).toBe('50');
        expect(findDailyToggle().props('label')).toBe('Enforce daily cap');
      });

      it('renders the daily hints', () => {
        expect(wrapper.findByText('Per user, per day. Resets at 00:00 UTC.').exists()).toBe(true);
        expect(
          wrapper
            .findByText(
              'When off, usage is tracked but no daily caps are enforced, including overrides.',
            )
            .exists(),
        ).toBe(true);
      });

      it('requires each amount only while its cap is enforced', async () => {
        expect(findInput().attributes('required')).toBeDefined();
        expect(findDailyInput().attributes('required')).toBeUndefined();

        await findToggle().vm.$emit('change', false);
        await findDailyToggle().vm.$emit('change', true);

        expect(findInput().attributes('required')).toBeUndefined();
        expect(findDailyInput().attributes('required')).toBeDefined();
      });

      it('emits save with both caps', async () => {
        await findForm().trigger('submit');

        expect(wrapper.emitted('save')).toEqual([
          [{ flatUserCap: 500, flatUserCapEnabled: true, dailyCap: 50, dailyCapEnabled: false }],
        ]);
      });

      describe('when the monthly amount is cleared and enforcement turned off', () => {
        beforeEach(async () => {
          await findInput().vm.$emit('input', '');
          await findToggle().vm.$emit('change', false);
          await findForm().trigger('submit');
        });

        it('keeps the saved monthly amount and turns enforcement off', () => {
          expect(wrapper.emitted('save')).toEqual([
            [{ flatUserCap: 500, flatUserCapEnabled: false, dailyCap: 50, dailyCapEnabled: false }],
          ]);
        });

        it('shows the saved monthly amount again', () => {
          expect(findInput().attributes('value')).toBe('500');
        });
      });

      it('syncs the daily draft when the props update after a save', async () => {
        await wrapper.setProps({ dailyCap: 40, dailyCapEnabled: true });

        expect(findDailyInput().attributes('value')).toBe('40');
        expect(findDailyToggle().props('value')).toBe(true);
      });
    });

    describe('with only a daily cap', () => {
      beforeEach(() => {
        createComponent({
          propsData: { ...dailyProps, flatUserCap: null, flatUserCapEnabled: false },
        });
      });

      it('shows the monthly amount as not set', () => {
        expect(findInput().attributes('placeholder')).toBe('Not set');
      });

      it('emits save with only the daily cap', async () => {
        await findForm().trigger('submit');

        expect(wrapper.emitted('save')).toEqual([[{ dailyCap: 50, dailyCapEnabled: false }]]);
      });
    });

    describe('with no cap set', () => {
      beforeEach(() => {
        createComponent({
          propsData: {
            showDailyCap: true,
            flatUserCap: null,
            flatUserCapEnabled: null,
            dailyCap: null,
            dailyCapEnabled: null,
          },
        });
      });

      it('requires the monthly amount, so saving asks for an amount', () => {
        expect(findInput().attributes('required')).toBeDefined();
      });

      it('does not emit save', async () => {
        await findForm().trigger('submit');

        expect(wrapper.emitted('save')).toBeUndefined();
      });
    });
  });
});
