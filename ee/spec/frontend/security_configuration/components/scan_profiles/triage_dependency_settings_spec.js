import { mountExtended } from 'helpers/vue_test_utils_helper';
import StringListTokenSelector from 'ee/security_configuration/components/scan_profiles/string_list_token_selector.vue';
import TriageDependencySettings from 'ee/security_configuration/components/scan_profiles/triage_dependency_settings.vue';

describe('TriageDependencySettings', () => {
  let wrapper;

  const settings = {
    severityLevel: 'HIGH',
    upgradePolicy: 'MINOR',
    openMergeRequestsLimit: 30,
    cooldown: 7,
    runnerTags: ['docker', 'linux'],
  };

  const createComponent = ({ errors = {}, disabled = false } = {}) => {
    wrapper = mountExtended(TriageDependencySettings, {
      propsData: { settings, errors, disabled },
    });
  };

  const findUpgradePolicy = () => wrapper.findComponentByTestId('upgrade-policy-radios');
  const findCooldown = () => wrapper.findComponentByTestId('cooldown-input');
  const findOpenMergeRequests = () => wrapper.findComponentByTestId('open-merge-requests-input');
  const findRunnerTags = () => wrapper.findComponent(StringListTokenSelector);
  const lastChange = () => wrapper.emitted('change').at(-1)[0];

  describe('with the stored settings', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the upgrade policy options and the current one', () => {
      expect(findUpgradePolicy().props('checked')).toBe('MINOR');
      expect(findUpgradePolicy().props('options')).toEqual([
        { value: 'PATCH', text: 'Patch versions' },
        { value: 'MINOR', text: 'Minor and patch versions' },
        { value: 'MAJOR', text: 'Major, minor and patch versions' },
      ]);
    });

    it('shows the cooldown and the merge request limit', () => {
      expect(findCooldown().props('value')).toBe(7);
      expect(findOpenMergeRequests().props('value')).toBe(30);
    });

    it('bounds the numbers', () => {
      expect(findCooldown().attributes()).toMatchObject({ min: '0', max: '100' });
      expect(findOpenMergeRequests().attributes()).toMatchObject({ min: '0', max: '30' });
    });

    it('shows the runner tags as tokens', () => {
      expect(findRunnerTags().props()).toMatchObject({
        value: ['docker', 'linux'],
        ariaLabel: 'Runner tags',
      });
    });

    it('has no invalid field', () => {
      expect(findCooldown().props('state')).toBeNull();
      expect(findOpenMergeRequests().props('state')).toBeNull();
    });
  });

  describe('changes', () => {
    beforeEach(() => {
      createComponent();
    });

    it('emits the upgrade policy', () => {
      findUpgradePolicy().vm.$emit('change', 'MAJOR');

      expect(lastChange()).toEqual({ key: 'upgradePolicy', value: 'MAJOR' });
    });

    it.each`
      field                    | find                             | key
      ${'cooldown'}            | ${() => findCooldown()}          | ${'cooldown'}
      ${'open merge requests'} | ${() => findOpenMergeRequests()} | ${'openMergeRequestsLimit'}
    `('emits the number typed in $field', async ({ find, key }) => {
      await find().setValue('12');

      expect(lastChange()).toEqual({ key, value: 12 });
    });

    it('emits an empty string when a number is cleared', async () => {
      await findCooldown().setValue('');

      expect(lastChange()).toEqual({ key: 'cooldown', value: '' });
    });

    it('emits the runner tags as a list', () => {
      findRunnerTags().vm.$emit('input', ['docker', 'linux', 'gpu']);

      expect(lastChange()).toEqual({ key: 'runnerTags', value: ['docker', 'linux', 'gpu'] });
    });

    it('emits no tags when the last one is removed', () => {
      findRunnerTags().vm.$emit('input', []);

      expect(lastChange()).toEqual({ key: 'runnerTags', value: [] });
    });
  });

  describe('with errors', () => {
    beforeEach(() => {
      createComponent({
        errors: {
          cooldown: 'Enter a whole number of days from 0 to 100.',
          openMergeRequestsLimit: 'Enter a whole number from 0 to 30.',
          runnerTags: 'Remove the duplicate tags.',
        },
      });
    });

    it('outlines the invalid fields', () => {
      expect(findCooldown().props('state')).toBe(false);
      expect(findOpenMergeRequests().props('state')).toBe(false);
    });

    it('shows each message under its field', () => {
      expect(wrapper.text()).toContain('Enter a whole number of days from 0 to 100.');
      expect(wrapper.text()).toContain('Enter a whole number from 0 to 30.');
      expect(wrapper.text()).toContain('Remove the duplicate tags.');
    });
  });

  describe('when disabled', () => {
    beforeEach(() => {
      createComponent({ disabled: true });
    });

    it('disables every field', () => {
      expect(findUpgradePolicy().props('disabled')).toBe(true);
      expect(findCooldown().attributes('disabled')).toBeDefined();
      expect(findOpenMergeRequests().attributes('disabled')).toBeDefined();
      expect(findRunnerTags().props('disabled')).toBe(true);
    });
  });
});
