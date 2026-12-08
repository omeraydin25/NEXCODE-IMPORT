import { GlFormCheckbox, GlToggle } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DuoCodeSuggestionsSettings from 'ee/ai/settings/components/duo_code_suggestions_settings.vue';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import DuoReadinessSection from '~/ai/settings/readiness/components/duo_readiness_section.vue';

describe('DuoCodeSuggestionsSettings', () => {
  let wrapper;

  const unlocked = { lockedByAncestor: false, lockedByApplicationSetting: false };
  const lockedByAncestor = {
    lockedByAncestor: true,
    lockedByApplicationSetting: false,
    ancestorNamespace: { fullName: 'Parent group', path: '/parent' },
  };

  const createWrapper = ({ props = {}, provide = {} } = {}) => {
    wrapper = mountExtended(DuoCodeSuggestionsSettings, {
      propsData: {
        duoCodeSuggestionsAvailability: true,
        disabledCheckbox: false,
        ...props,
      },
      provide: {
        isGroupSettings: true,
        duoCodeSuggestionsCascadingSettings: unlocked,
        ...provide,
      },
    });
  };

  const findCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findInput = () => wrapper.find('input[type="checkbox"]');
  const findLockIcon = () => wrapper.findComponent(CascadingLockIcon);

  it('renders the checkbox from the availability prop', () => {
    createWrapper();

    expect(findInput().element.checked).toBe(true);
    expect(findInput().element.disabled).toBe(false);
    expect(findLockIcon().exists()).toBe(false);
  });

  it('emits change when the checkbox is toggled', async () => {
    createWrapper();

    await findCheckbox().vm.$emit('input', false);

    expect(wrapper.emitted('change')).toEqual([[false]]);
  });

  it('disables the checkbox when GitLab Duo is not available', () => {
    createWrapper({ props: { disabledCheckbox: true } });

    expect(findInput().element.disabled).toBe(true);
  });

  it('shows the lock icon and disables the checkbox when an ancestor locks the setting', () => {
    createWrapper({ provide: { duoCodeSuggestionsCascadingSettings: lockedByAncestor } });

    expect(findLockIcon().exists()).toBe(true);
    expect(findInput().element.disabled).toBe(true);
  });

  it('explains the group scope on group settings', () => {
    createWrapper();

    expect(wrapper.text()).toContain('for this group and its subgroups and projects');
  });

  it('explains the instance scope on admin settings', () => {
    createWrapper({ provide: { isGroupSettings: false } });

    expect(wrapper.text()).toContain('in the IDE for the instance');
  });

  describe('on group settings of GitLab Self-Managed', () => {
    beforeEach(() => {
      createWrapper({ provide: { isSaaS: false } });
    });

    it('says that only IDE extensions apply the setting', () => {
      expect(wrapper.text()).toContain('Only IDE extensions that check this setting apply it.');
    });
  });

  describe('on group settings of GitLab.com', () => {
    beforeEach(() => {
      createWrapper({ provide: { isSaaS: true } });
    });

    it('explains the group scope without the IDE extensions sentence', () => {
      expect(wrapper.text()).toContain('for this group and its subgroups and projects');
      expect(wrapper.text()).not.toContain('Only IDE extensions');
    });
  });

  describe('when sectioned', () => {
    const findSection = () => wrapper.findComponent(DuoReadinessSection);
    const findToggle = () => wrapper.findComponent(GlToggle);

    it('renders a readiness section with a heading and a toggle instead of the form group', () => {
      createWrapper({ props: { sectioned: true, headingTag: 'h4' } });

      expect(findSection().props()).toMatchObject({ title: 'Code Suggestions', headingTag: 'h4' });
      expect(wrapper.find('h4').text()).toBe('Code Suggestions');
      expect(findCheckbox().exists()).toBe(false);
      expect(findToggle().props('value')).toBe(true);
      expect(findToggle().props('disabled')).toBe(false);
    });

    it('emits change when the toggle changes', async () => {
      createWrapper({ props: { sectioned: true } });

      await findToggle().vm.$emit('change', false);

      expect(wrapper.emitted('change')).toEqual([[false]]);
    });

    it('disables the toggle and explains why when GitLab Duo is not available', () => {
      createWrapper({ props: { sectioned: true, disabledCheckbox: true } });

      expect(findToggle().props('disabled')).toBe(true);
      expect(wrapper.findComponent(DuoReadinessRow).props('disabled')).toBe(true);
      expect(wrapper.text()).toContain('This setting only applies when GitLab Duo is available.');
      expect(wrapper.text()).not.toContain('for this group and its subgroups and projects');
    });

    it('disables the toggle and shows the lock icon when an ancestor locks the setting', () => {
      createWrapper({
        props: { sectioned: true },
        provide: { duoCodeSuggestionsCascadingSettings: lockedByAncestor },
      });

      expect(findToggle().props('disabled')).toBe(true);
      expect(findLockIcon().exists()).toBe(true);
    });
  });
});
