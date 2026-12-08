import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import DuoGroupPlatformStep from 'ee/ai/settings/readiness/components/duo_group_platform_step.vue';
import { AVAILABILITY_OPTIONS } from 'ee/ai/settings/constants';
import { LOCKED_BY_INSTANCE } from 'ee/ai/settings/readiness/group_readiness';
import DuoReadinessRow from '~/ai/settings/readiness/components/duo_readiness_row.vue';
import CascadingLockIcon from '~/namespaces/cascading_settings/components/cascading_lock_icon.vue';

const LOCKED_BY_GROUP = {
  lockedByAncestor: true,
  lockedByApplicationSetting: false,
  ancestorNamespace: { fullName: 'my-group', path: '/my-group' },
};

const UNLOCKED = {
  lockedByAncestor: false,
  lockedByApplicationSetting: false,
};

const ROOT_GROUP = {
  isSaaS: true,
  onGeneralSettingsPage: false,
  showDuoAgentPlatformEnablementSetting: true,
  duoAgentPlatformOwnerEnabled: true,
  rootAncestorName: 'my-group',
};

const SUBGROUP = {
  isSaaS: true,
  onGeneralSettingsPage: true,
  duoAgentPlatformOwnerEnabled: true,
  rootAncestorName: 'my-group',
  rootAncestorCascadingSettings: LOCKED_BY_GROUP,
};

const SELF_MANAGED = {
  ...SUBGROUP,
  isSaaS: false,
  rootAncestorCascadingSettings: null,
};

const ALL_ON = {
  duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_ON,
  duoAgentPlatformEnabled: true,
  duoCoreFeaturesEnabled: true,
  toolApprovalForSessionAvailability: AVAILABILITY_OPTIONS.DEFAULT_ON,
};

describe('DuoGroupPlatformStep', () => {
  let wrapper;

  const createComponent = ({ props = {}, provide = ROOT_GROUP } = {}) => {
    wrapper = shallowMountExtended(DuoGroupPlatformStep, {
      propsData: { ...ALL_ON, ...props },
      provide,
      stubs: { DuoReadinessRow },
    });
  };

  const findRow = (testId) =>
    wrapper
      .findAllComponents(DuoReadinessRow)
      .wrappers.find((row) => row.attributes('data-testid') === testId);
  const findSeatlessAccessToggle = () => wrapper.findComponentByTestId('seatless-access-toggle');
  const findToggleDescription = (toggle) => wrapper.find(`#${toggle.props('ariaDescribedby')}`);

  describe('GitLab Duo row', () => {
    it('shows the selected option and its help text', () => {
      createComponent({ props: { duoAvailability: AVAILABILITY_OPTIONS.DEFAULT_OFF } });

      expect(findRow('duo-row').props('status')).toBe('done');
      expect(wrapper.findComponentByTestId('duo-availability-listbox').props()).toMatchObject({
        selected: AVAILABILITY_OPTIONS.DEFAULT_OFF,
        toggleText: 'Off by default',
        disabled: false,
      });
      expect(findRow('duo-row').props('description')).toBe(
        'AI-native features are off for every project in this group. Subgroups and projects can opt in individually.',
      );
      expect(findRow('duo-row').find('[data-testid="readiness-row-note"]').exists()).toBe(false);
    });

    it('is todo while GitLab Duo is always off', () => {
      createComponent({ props: { duoAvailability: AVAILABILITY_OPTIONS.NEVER_ON } });

      expect(findRow('duo-row').props('status')).toBe('todo');
    });

    it('emits the new availability', () => {
      createComponent();

      wrapper
        .findComponentByTestId('duo-availability-listbox')
        .vm.$emit('select', AVAILABILITY_OPTIONS.NEVER_ON);

      expect(wrapper.emitted('change-duo-availability')).toEqual([[AVAILABILITY_OPTIONS.NEVER_ON]]);
    });

    it.each`
      provide         | lock                  | adminLocked | lockedByInstance
      ${SUBGROUP}     | ${LOCKED_BY_GROUP}    | ${false}    | ${false}
      ${SELF_MANAGED} | ${LOCKED_BY_INSTANCE} | ${false}    | ${true}
      ${ROOT_GROUP}   | ${UNLOCKED}           | ${true}     | ${true}
    `(
      'locks the listbox and leaves who set it to the lock popover',
      ({ provide, lock, adminLocked, lockedByInstance }) => {
        createComponent({
          provide: {
            ...provide,
            duoAvailabilityCascadingSettings: lock,
            duoAvailabilityAdminLocked: adminLocked,
          },
        });

        expect(findRow('duo-row').findComponent(CascadingLockIcon).props()).toMatchObject({
          isLockedByGroupAncestor: !lockedByInstance,
          isLockedByApplicationSettings: lockedByInstance,
        });
        expect(findRow('duo-row').find('[data-testid="readiness-row-note"]').exists()).toBe(false);
        expect(wrapper.findComponentByTestId('duo-availability-listbox').props('disabled')).toBe(
          true,
        );
      },
    );
  });

  describe('Agent Platform row', () => {
    it('renders a toggle for the owning root group', () => {
      createComponent();

      expect(wrapper.findComponentByTestId('platform-toggle').props()).toMatchObject({
        value: true,
        disabled: false,
      });
      expect(findRow('platform-row').findComponent(CascadingLockIcon).exists()).toBe(false);
      expect(findRow('platform-row').props('description')).toBe(
        'Projects in this group can run agents and flows.',
      );
      expect(findRow('platform-row').find('[data-testid="readiness-row-note"]').exists()).toBe(
        false,
      );

      wrapper.findComponentByTestId('platform-toggle').vm.$emit('change', false);

      expect(wrapper.emitted('change-duo-agent-platform-enabled')).toEqual([[false]]);
    });

    it('asks the owning group to turn the platform on while it is off', () => {
      createComponent({ props: { duoAgentPlatformEnabled: false } });

      expect(findRow('platform-row').props('status')).toBe('todo');
      expect(findRow('platform-row').find('[data-testid="readiness-row-note"]').text()).toBe(
        'Turn on Agent Platform to change the settings below.',
      );
    });

    it.each`
      namespace         | provide         | lock
      ${'subgroup'}     | ${SUBGROUP}     | ${{ isLockedByGroupAncestor: true, ancestorNamespace: LOCKED_BY_GROUP.ancestorNamespace }}
      ${'self-managed'} | ${SELF_MANAGED} | ${{ isLockedByApplicationSettings: true }}
    `('locks the owner value on a $namespace', ({ provide, lock }) => {
      createComponent({ provide });

      expect(findRow('platform-row').findComponent(CascadingLockIcon).props()).toMatchObject(lock);
      expect(wrapper.findComponentByTestId('platform-toggle').props()).toMatchObject({
        value: true,
        disabled: true,
      });
      expect(findRow('platform-row').props('description')).toBe(
        'Projects in this group can run agents and flows.',
      );
    });

    it('reads the owner value without a note when the owner has it off', () => {
      createComponent({ provide: { ...SUBGROUP, duoAgentPlatformOwnerEnabled: false } });

      expect(findRow('platform-row').props('status')).toBe('todo');
      expect(wrapper.findComponentByTestId('platform-toggle').props()).toMatchObject({
        value: false,
        disabled: true,
      });
      expect(findRow('platform-row').props('description')).toBe(
        'Projects in this group can run agents and flows.',
      );
      expect(findRow('platform-row').find('[data-testid="readiness-row-note"]').exists()).toBe(
        false,
      );
    });
  });

  describe('settings nested under the Agent Platform', () => {
    it('shows Seatless access only on the configuration page', () => {
      createComponent();
      expect(findRow('seatless-access-row').exists()).toBe(true);

      createComponent({ provide: SUBGROUP });
      expect(findRow('seatless-access-row')).toBeUndefined();
    });

    it('keeps the values but disables the controls while the platform is off', () => {
      createComponent({ props: { duoAgentPlatformEnabled: false } });

      expect(findRow('seatless-access-row').props('disabled')).toBe(true);
      expect(findSeatlessAccessToggle().props()).toMatchObject({
        value: true,
        disabled: true,
        accessibleDisabled: true,
      });
      expect(findToggleDescription(findSeatlessAccessToggle()).text()).toBe(
        'Turn on Agent Platform to change the settings below.',
      );
      expect(findRow('tool-approval-row').props('disabled')).toBe(true);
      expect(wrapper.findComponentByTestId('tool-approval-listbox').props()).toMatchObject({
        selected: AVAILABILITY_OPTIONS.DEFAULT_ON,
        toggleText: 'On by default',
        disabled: true,
      });
    });

    it.each`
      state                               | provide
      ${'the platform is on'}             | ${ROOT_GROUP}
      ${'the owner has the platform off'} | ${{ ...SUBGROUP, onGeneralSettingsPage: false, duoAgentPlatformOwnerEnabled: false }}
    `('leaves Seatless access without a description when $state', ({ provide }) => {
      createComponent({ provide });

      expect(findSeatlessAccessToggle().props('ariaDescribedby')).toBeUndefined();
    });

    it('keeps the step and its nested rows enabled while GitLab Duo is always off', () => {
      createComponent({ props: { duoAvailability: AVAILABILITY_OPTIONS.NEVER_ON } });

      expect(findRow('platform-row').props('disabled')).toBe(false);
      expect(wrapper.findComponentByTestId('platform-toggle').props('disabled')).toBe(false);
      expect(findRow('seatless-access-row').props('disabled')).toBe(false);
      expect(wrapper.findComponentByTestId('tool-approval-listbox').props('disabled')).toBe(false);
    });

    it('emits the seatless access change', () => {
      createComponent();

      wrapper.findComponentByTestId('seatless-access-toggle').vm.$emit('change', false);

      expect(wrapper.emitted('change-duo-core-features-enabled')).toEqual([[false]]);
    });

    it.each`
      availability                        | status
      ${AVAILABILITY_OPTIONS.DEFAULT_ON}  | ${'done'}
      ${AVAILABILITY_OPTIONS.DEFAULT_OFF} | ${'done'}
      ${AVAILABILITY_OPTIONS.NEVER_ON}    | ${'todo'}
    `('marks tool approval $status when it is $availability', ({ availability, status }) => {
      createComponent({ props: { toolApprovalForSessionAvailability: availability } });

      expect(findRow('tool-approval-row').props('status')).toBe(status);
    });

    it('emits tool approval changes', () => {
      createComponent();

      wrapper
        .findComponentByTestId('tool-approval-listbox')
        .vm.$emit('select', AVAILABILITY_OPTIONS.NEVER_ON);

      expect(wrapper.emitted('change-tool-approval-for-session')).toEqual([
        [AVAILABILITY_OPTIONS.NEVER_ON],
      ]);
    });

    it('locks tool approval when an ancestor locked the setting', () => {
      createComponent({
        provide: { ...SUBGROUP, toolApprovalForSessionCascadingSettings: LOCKED_BY_GROUP },
      });

      expect(findRow('tool-approval-row').findComponent(CascadingLockIcon).props()).toMatchObject({
        isLockedByGroupAncestor: true,
        ancestorNamespace: LOCKED_BY_GROUP.ancestorNamespace,
      });
      expect(wrapper.findComponentByTestId('tool-approval-listbox').props('disabled')).toBe(true);
    });
  });
});
