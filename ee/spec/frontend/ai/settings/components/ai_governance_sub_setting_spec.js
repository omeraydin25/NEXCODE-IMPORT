import { GlFormCheckbox, GlToggle } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';
import AiGovernanceSubSetting from 'ee/ai/settings/components/ai_governance_sub_setting.vue';

describe('AiGovernanceSubSetting', () => {
  let wrapper;

  const createComponent = ({ props = {} } = {}) => {
    wrapper = shallowMountExtended(AiGovernanceSubSetting, {
      propsData: {
        label: 'Enable MCP auditing',
        helpText: 'Store audit events from MCP tool calls.',
        value: false,
        lockLabel: 'Enforce for all subgroups',
        lockHelpText: 'Subgroups cannot change this setting.',
        ...props,
      },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
      stubs: { GlToggle, GlFormCheckbox },
    });
  };

  const findToggle = () => wrapper.findComponent(GlToggle);
  const findLabel = () => wrapper.findByTestId('sub-setting-label');
  const findHelpText = () => wrapper.findByTestId('sub-setting-help-text');
  const findLockCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findLockIcon = () => wrapper.findComponent(CascadingLockIcon);

  describe('toggle', () => {
    it('renders the value, label and help text', () => {
      createComponent({ props: { value: true } });

      expect(findToggle().props()).toMatchObject({ value: true, disabled: false });
      expect(findLabel().text()).toBe('Enable MCP auditing');
      expect(findHelpText().text()).toBe('Store audit events from MCP tool calls.');
    });

    it('keeps the toggle labelled and described for assistive technology', () => {
      createComponent();

      expect(findToggle().props()).toMatchObject({
        label: 'Enable MCP auditing',
        labelPosition: 'hidden',
        ariaDescribedby: findHelpText().attributes('id'),
      });
      expect(findHelpText().attributes('id')).toMatch(/^ai-governance-sub-setting-help-/);
    });

    it('emits change with the new value', () => {
      createComponent();

      findToggle().vm.$emit('change', true);

      expect(wrapper.emitted('change')).toEqual([[true]]);
    });

    it('is disabled and shows the tooltip when disabled', () => {
      createComponent({
        props: { disabled: true, disabledTooltip: 'Turn on AI Governance to change this setting.' },
      });

      expect(findToggle().props('disabled')).toBe(true);
      expect(getBinding(findLabel().element, 'gl-tooltip').value).toBe(
        'Turn on AI Governance to change this setting.',
      );
    });

    it('does not show the tooltip when enabled', () => {
      createComponent({
        props: { disabledTooltip: 'Turn on AI Governance to change this setting.' },
      });

      expect(getBinding(findLabel().element, 'gl-tooltip').value).toBe('');
    });
  });

  describe('lock checkbox', () => {
    it('renders the lock value and strings', () => {
      createComponent({ props: { lockValue: true } });

      expect(findLockCheckbox().props('checked')).toBe(true);
      expect(findLockCheckbox().text()).toContain('Enforce for all subgroups');
      expect(findLockCheckbox().text()).toContain('Subgroups cannot change this setting.');
    });

    it('emits lock-change with the new value', () => {
      createComponent();

      findLockCheckbox().vm.$emit('change', true);

      expect(wrapper.emitted('lock-change')).toEqual([[true]]);
    });

    it('is disabled when the setting is disabled', () => {
      createComponent({ props: { disabled: true } });

      expect(findLockCheckbox().props('disabled')).toBe(true);
    });

    it('is not rendered when locking is not allowed', () => {
      createComponent({ props: { canLock: false } });

      expect(findLockCheckbox().exists()).toBe(false);
    });
  });

  describe('when not locked', () => {
    it('does not render the lock icon', () => {
      createComponent({
        props: {
          cascadingSettings: { lockedByAncestor: false, lockedByApplicationSetting: false },
        },
      });

      expect(findLockIcon().exists()).toBe(false);
    });
  });

  describe.each`
    description                  | cascadingSettings
    ${'by an ancestor'}          | ${{ lockedByAncestor: true, lockedByApplicationSetting: false, ancestorNamespace: { fullName: 'Root', path: '/groups/root/-/edit' } }}
    ${'by the instance setting'} | ${{ lockedByAncestor: false, lockedByApplicationSetting: true }}
  `('when locked $description', ({ cascadingSettings }) => {
    beforeEach(() => {
      createComponent({ props: { cascadingSettings } });
    });

    it('disables the toggle', () => {
      expect(findToggle().props('disabled')).toBe(true);
    });

    it('renders the lock icon', () => {
      expect(findLockIcon().props()).toEqual({
        isLockedByGroupAncestor: cascadingSettings.lockedByAncestor,
        isLockedByApplicationSettings: cascadingSettings.lockedByApplicationSetting,
        ancestorNamespace: cascadingSettings.ancestorNamespace ?? null,
        iconSize: 16,
      });
    });

    it('does not render the lock checkbox', () => {
      expect(findLockCheckbox().exists()).toBe(false);
    });
  });
});
