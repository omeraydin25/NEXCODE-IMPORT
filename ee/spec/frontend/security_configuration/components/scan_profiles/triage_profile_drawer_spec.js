import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlDrawer, GlTab } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { createAlert } from '~/alert';
import { confirmAction } from '~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import TriageProfileDrawer from 'ee/security_configuration/components/scan_profiles/triage_profile_drawer.vue';
import ProfileListDrawer from 'ee/security_configuration/components/scan_profiles/profile_list_drawer.vue';
import InsufficientPermissionsPopover from 'ee/security_configuration/components/scan_profiles/insufficient_permissions_popover.vue';
import TriageProfileForm from 'ee/security_configuration/components/scan_profiles/triage_profile_form.vue';
import TriagePresetCapabilities from 'ee/security_configuration/components/scan_profiles/triage_preset_capabilities.vue';
import groupAvailableSecurityScanProfilesQuery from 'ee/security_configuration/graphql/scan_profiles/group_available_security_scan_profiles.query.graphql';
import attachMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_attach.mutation.graphql';
import detachMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_detach.mutation.graphql';
import createMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_create.mutation.graphql';
import updateMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_update.mutation.graphql';
import {
  SCAN_PROFILE_TYPE_SECRET_DETECTION,
  SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
} from '~/security_configuration/constants';

Vue.use(VueApollo);

jest.mock('~/alert');
jest.mock('~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal');

const GROUP_FULL_PATH = 'my-group';

describe('TriageProfileDrawer', () => {
  let wrapper;
  let resolver;
  let attachHandler;
  let detachHandler;
  let createHandler;
  let updateHandler;

  const buildPreset = (preset, name, overrides = {}) => ({
    id: `gid://gitlab/Security::ScanProfile/triage_and_remediation_${preset}`,
    name,
    description: `The ${preset} preset`,
    scanType: SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
    gitlabRecommended: true,
    triggers: [],
    triggerSettings: [],
    projectCount: 0,
    projectCountInNamespace: null,
    __typename: 'ScanProfileType',
    ...overrides,
  });

  const conservative = buildPreset('conservative', 'Triage and Remediation (Conservative)');
  const standard = buildPreset('standard', 'Triage and Remediation (Standard)', {
    triggers: ['SAST_FALSE_POSITIVE', 'SAST_VULNERABILITY_RESOLUTION'],
    triggerSettings: [
      {
        triggerType: 'SAST_FALSE_POSITIVE',
        configuration: {
          severityLevel: 'MEDIUM',
          runMode: 'AUTO',
          cweClasses: [],
          __typename: 'SastFalsePositiveConfiguration',
        },
        __typename: 'ScanProfileTriggerSetting',
      },
    ],
  });
  const proactive = buildPreset('proactive', 'Triage and Remediation (Proactive)', {
    triggers: ['SBOM_INGESTED'],
  });
  const secretDetection = buildPreset('secret', 'Secret Detection (default)', {
    id: 'gid://gitlab/Security::ScanProfile/secret_detection',
    scanType: SCAN_PROFILE_TYPE_SECRET_DETECTION,
  });

  const createResolver = (
    profiles = [conservative, secretDetection, standard, proactive],
    { canCreate = false, canUpdate = false } = {},
  ) =>
    jest.fn().mockResolvedValue({
      data: {
        group: {
          id: 'gid://gitlab/Group/1',
          name: GROUP_FULL_PATH,
          userPermissions: {
            createSecurityScanProfiles: canCreate,
            updateSecurityScanProfiles: canUpdate,
            deleteSecurityScanProfiles: false,
            __typename: 'GroupPermissions',
          },
          availableSecurityScanProfiles: profiles,
          __typename: 'Group',
        },
      },
    });

  const createAttachHandler = (errors = []) =>
    jest.fn().mockResolvedValue({
      data: { securityScanProfileAttach: { clientMutationId: null, errors } },
    });

  const createDetachHandler = (errors = []) =>
    jest.fn().mockResolvedValue({
      data: { securityScanProfileDetach: { clientMutationId: null, errors } },
    });

  const createCreateHandler = (
    errors = [],
    scanProfile = { id: 'gid://gitlab/Security::ScanProfile/99' },
  ) =>
    jest.fn().mockResolvedValue({
      data: { securityScanProfileCreate: { clientMutationId: null, errors, scanProfile } },
    });

  const createUpdateHandler = (
    errors = [],
    scanProfile = { id: 'gid://gitlab/Security::ScanProfile/custom' },
  ) =>
    jest.fn().mockResolvedValue({
      data: { securityScanProfileUpdate: { clientMutationId: null, errors, scanProfile } },
    });

  const createComponent = ({
    props = {},
    queryResolver = createResolver(),
    mutationHandler = createAttachHandler(),
    detachMutationHandler = createDetachHandler(),
    createMutationHandler = createCreateHandler(),
    updateMutationHandler = createUpdateHandler(),
    glFeatures = {},
    rootGroupId = '',
  } = {}) => {
    resolver = queryResolver;
    attachHandler = mutationHandler;
    detachHandler = detachMutationHandler;
    createHandler = createMutationHandler;
    updateHandler = updateMutationHandler;

    wrapper = shallowMountExtended(TriageProfileDrawer, {
      apolloProvider: createMockApollo([
        [groupAvailableSecurityScanProfilesQuery, resolver],
        [attachMutation, attachHandler],
        [detachMutation, detachHandler],
        [createMutation, createHandler],
        [updateMutation, updateHandler],
      ]),
      propsData: {
        open: true,
        entryPoint: 'project_tab',
        ...props,
      },
      provide: {
        groupFullPath: GROUP_FULL_PATH,
        rootGroupId,
        glFeatures,
      },
      mocks: {
        $toast: { show: jest.fn() },
      },
      stubs: {
        CrudComponent,
        ProfileListDrawer,
        GlDrawer: stubComponent(GlDrawer, {
          template: '<div><slot name="title" /><slot /></div>',
        }),
      },
    });
  };

  const findListItems = () => wrapper.findAllByTestId('triage-profile-list-item');
  const findSelectedItem = () => wrapper.find('[aria-current="true"]');
  const findSearchInput = () => wrapper.findComponentByTestId('triage-profile-search');
  const findNoResults = () => wrapper.findByTestId('triage-profile-list-no-results');
  const setSearchTerm = async (term) => {
    findSearchInput().vm.$emit('input', term);
    await nextTick();
  };
  const findDetail = () => wrapper.findByTestId('triage-profile-detail');
  const findItemByName = (name) =>
    findListItems().wrappers.find((item) => item.text().includes(name));

  const findBadge = (name, testId) => findItemByName(name).find(`[data-testid="${testId}"]`);
  const findAppliedBadges = () => wrapper.findAllByTestId('applied-badge');
  const findDetailValues = () =>
    findDetail()
      .findAll('dd')
      .wrappers.map((cell) => cell.text());
  const findApplyButton = () => wrapper.findComponentByTestId('apply-profile-button');
  const findApplyButtonWrapper = () => wrapper.findByTestId('apply-profile-button-wrapper');
  const findCreateButton = () => wrapper.findComponentByTestId('create-triage-profile-button');
  const findActions = () => wrapper.findComponentByTestId('triage-profile-actions');
  const findDuplicateItem = () => wrapper.findComponentByTestId('duplicate-triage-profile-button');
  const findTurnOffItem = () => wrapper.findComponentByTestId('turn-off-triage-profile-button');
  const duplicate = () => findDuplicateItem().vm.$emit('action');
  const findForm = () => wrapper.findComponent(TriageProfileForm);
  const findCapabilities = () => wrapper.findComponent(TriagePresetCapabilities);
  const project = { id: 'gid://gitlab/Project/1' };

  it('fetches the recommended profiles of the group', async () => {
    createComponent();
    await waitForPromises();

    expect(resolver).toHaveBeenCalledWith({ fullPath: GROUP_FULL_PATH, gitlabRecommended: true });
  });

  it('renders the triage and remediation presets', async () => {
    createComponent();
    await waitForPromises();

    expect(findListItems()).toHaveLength(3);
    expect(wrapper.text()).not.toContain(secretDetection.name);
  });

  describe('with no preset passed', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders Standard as current', () => {
      expect(findSelectedItem().text()).toContain(standard.name);
    });

    it('shows the details of Standard', () => {
      expect(findDetail().text()).toContain(standard.description);
    });

    it('renders the general details of Standard', () => {
      expect(findDetailValues()).toEqual([
        'The standard preset',
        'Automated Triage and Remediation',
        'GitLab',
      ]);
    });

    it('shows the Recommended badge beside the heading', () => {
      expect(wrapper.findByTestId('detail-recommended-badge').text()).toBe('Recommended');
      expect(wrapper.findByTestId('detail-applied-badge').exists()).toBe(false);
    });

    it('passes the triggers of Standard', () => {
      expect(wrapper.findComponent(TriagePresetCapabilities).props()).toEqual({
        triggers: standard.triggers,
        triggerSettings: standard.triggerSettings,
        editable: false,
      });
    });

    it('renders the tab titled Configuration', () => {
      expect(wrapper.findComponent(GlTab).attributes('title')).toBe('Configuration');
    });

    it('renders General details as a collapsible section', () => {
      expect(wrapper.findComponentByTestId('general-details-section').props()).toMatchObject({
        title: 'General details',
        isCollapsible: true,
      });
    });

    it('shows the Recommended badge on Standard', () => {
      expect(wrapper.findAllByTestId('recommended-badge')).toHaveLength(1);
      expect(findBadge(standard.name, 'recommended-badge').exists()).toBe(true);
    });

    it('hides the Applied badge', () => {
      expect(findAppliedBadges()).toHaveLength(0);
    });

    describe('and a preset clicked', () => {
      beforeEach(async () => {
        await findItemByName(conservative.name).trigger('click');
      });

      it('renders the clicked preset as current', () => {
        expect(findSelectedItem().text()).toContain(conservative.name);
      });

      it('shows the details of the clicked preset', () => {
        expect(findDetail().text()).toContain(conservative.description);
      });

      it('passes the triggers of the clicked preset', () => {
        expect(wrapper.findComponent(TriagePresetCapabilities).props('triggers')).toEqual(
          conservative.triggers,
        );
      });

      it('hides the badge beside the heading', () => {
        expect(wrapper.findByTestId('detail-recommended-badge').exists()).toBe(false);
        expect(wrapper.findByTestId('detail-applied-badge').exists()).toBe(false);
      });

      it('resets to Standard on reopen', async () => {
        await wrapper.setProps({ open: false });
        await wrapper.setProps({ open: true });
        await waitForPromises();

        expect(findSelectedItem().text()).toContain(standard.name);
      });
    });
  });

  describe('search', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders a search box with the profiles placeholder', () => {
      expect(findSearchInput().attributes('placeholder')).toBe('Search profiles...');
    });

    it('shows every preset while the search box is empty', () => {
      expect(findListItems()).toHaveLength(3);
      expect(findNoResults().exists()).toBe(false);
    });

    it('filters the presets by name, case-insensitively', async () => {
      await setSearchTerm('CONSERVATIVE');

      expect(findListItems()).toHaveLength(1);
      expect(findListItems().at(0).text()).toContain(conservative.name);
    });

    it('filters the presets by description', async () => {
      await setSearchTerm('proactive preset');

      expect(findListItems()).toHaveLength(1);
      expect(findListItems().at(0).text()).toContain(proactive.name);
    });

    it('shows a message when no preset matches', async () => {
      await setSearchTerm('nothing matches');

      expect(findListItems()).toHaveLength(0);
      expect(findNoResults().text()).toBe('No profiles match your search.');
    });

    it('keeps showing the selected preset in the detail when it is filtered out', async () => {
      await setSearchTerm('conservative');

      expect(findDetail().text()).toContain(standard.name);
    });

    it('clears the search term on reopen', async () => {
      await setSearchTerm('conservative');
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(findListItems()).toHaveLength(3);
    });
  });

  describe('with a preset passed', () => {
    beforeEach(async () => {
      createComponent({ props: { presetId: proactive.id } });
      await waitForPromises();
    });

    it('renders the passed preset as current', () => {
      expect(findSelectedItem().text()).toContain(proactive.name);
      expect(findDetail().text()).toContain(proactive.description);
    });

    it('hides the Applied badge', () => {
      expect(findAppliedBadges()).toHaveLength(0);
    });

    it('resets to the passed preset on reopen', async () => {
      await findItemByName(conservative.name).trigger('click');
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(findSelectedItem().text()).toContain(proactive.name);
    });
  });

  describe('with a project passed', () => {
    it('shows the Applied badge on its preset', async () => {
      createComponent({ props: { project, presetId: proactive.id } });
      await waitForPromises();

      expect(findAppliedBadges()).toHaveLength(1);
      expect(findBadge(proactive.name, 'applied-badge').exists()).toBe(true);
    });

    it('shows Applied in place of Recommended', async () => {
      createComponent({ props: { project, presetId: standard.id } });
      await waitForPromises();

      expect(findBadge(standard.name, 'applied-badge').exists()).toBe(true);
      expect(findBadge(standard.name, 'recommended-badge').exists()).toBe(false);
    });

    it('shows Applied beside the heading', async () => {
      createComponent({ props: { project, presetId: standard.id } });
      await waitForPromises();

      expect(wrapper.findByTestId('detail-applied-badge').text()).toBe('Applied');
      expect(wrapper.findByTestId('detail-recommended-badge').exists()).toBe(false);
    });

    it('hides the Applied badge with no preset', async () => {
      createComponent({ props: { project } });
      await waitForPromises();

      expect(findAppliedBadges()).toHaveLength(0);
    });
  });

  describe('with details only', () => {
    beforeEach(async () => {
      createComponent({
        props: { project, presetId: proactive.id, profile: proactive, detailsOnly: true },
      });
      await waitForPromises();
    });

    it('titles the drawer as the profile details', () => {
      expect(wrapper.findComponent(ProfileListDrawer).props('title')).toBe(
        'Automated Triage and Remediation profile details',
      );
    });

    it('hides the profile list and uses the narrow layout', () => {
      expect(wrapper.findComponent(ProfileListDrawer).props()).toMatchObject({
        showList: false,
        narrow: true,
      });
      expect(findListItems()).toHaveLength(0);
    });

    it('shows only the details of the passed profile', () => {
      expect(findDetail().text()).toContain(proactive.name);
      expect(findDetail().text()).toContain(proactive.description);
    });

    it('hides the Apply profile button', () => {
      expect(findApplyButton().exists()).toBe(false);
    });

    it('does not load the group profiles', () => {
      expect(resolver).not.toHaveBeenCalled();
    });

    describe('when the profile is not GitLab-recommended', () => {
      const custom = buildPreset('custom', 'Custom triage profile', { gitlabRecommended: false });

      beforeEach(async () => {
        createComponent({
          props: { project, presetId: custom.id, profile: custom, detailsOnly: true },
        });
        await waitForPromises();
      });

      it('shows that profile instead of another preset', () => {
        expect(findDetail().text()).toContain(custom.name);
        expect(findDetail().text()).not.toContain(standard.name);
      });
    });
  });

  describe('applying a preset', () => {
    const apply = async () => {
      findApplyButton().vm.$emit('click');
      await waitForPromises();
    };

    it('hides the Apply profile button without a project', async () => {
      createComponent();
      await waitForPromises();

      expect(findApplyButton().exists()).toBe(false);
    });

    describe('with no preset applied', () => {
      beforeEach(async () => {
        createComponent({ props: { project } });
        await waitForPromises();
        await findItemByName(proactive.name).trigger('click');
        await apply();
      });

      it('applies the selected preset without confirming', () => {
        expect(confirmAction).not.toHaveBeenCalled();
        expect(attachHandler).toHaveBeenCalledWith({
          input: {
            securityScanProfileId: proactive.id,
            groupIds: [],
            projectIds: [project.id],
          },
        });
      });

      it('shows a toast', () => {
        expect(wrapper.vm.$toast.show).toHaveBeenCalledWith('Profile applied successfully.');
      });

      it('emits applied and close', () => {
        expect(wrapper.emitted('applied')).toEqual([[proactive]]);
        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    it('sets the button loading while applying', async () => {
      createComponent({
        props: { project },
        mutationHandler: jest.fn(() => new Promise(() => {})),
      });
      await waitForPromises();
      await apply();

      expect(findApplyButton().props('loading')).toBe(true);
    });

    it('keeps the drawer open on Esc while applying', async () => {
      createComponent({
        props: { project },
        mutationHandler: jest.fn(() => new Promise(() => {})),
      });
      await waitForPromises();
      await apply();

      wrapper.findComponent(GlDrawer).vm.$emit('close');

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    describe('with the applied preset selected', () => {
      beforeEach(async () => {
        createComponent({ props: { project, presetId: standard.id } });
        await waitForPromises();
      });

      it('disables the Apply profile button', () => {
        expect(findApplyButton().props('disabled')).toBe(true);
      });

      it('shows the already applied tooltip', () => {
        expect(findApplyButtonWrapper().attributes('title')).toBe(
          'This profile is already applied.',
        );
      });
    });

    describe('with another preset applied', () => {
      beforeEach(async () => {
        createComponent({ props: { project, presetId: standard.id } });
        await waitForPromises();
        await findItemByName(proactive.name).trigger('click');
      });

      it('enables the Apply profile button', () => {
        expect(findApplyButton().props('disabled')).toBe(false);
      });

      it('shows no tooltip', () => {
        expect(findApplyButtonWrapper().attributes('title')).toBe('');
      });

      it('shows a switch confirmation', async () => {
        await apply();

        expect(confirmAction).toHaveBeenCalledWith(
          `New vulnerabilities use ${proactive.name}. Existing ones keep what ${standard.name} already did.`,
          { title: `Switch to ${proactive.name}?`, primaryBtnText: 'Switch profile' },
        );
      });

      it('shows one confirmation on a double click', async () => {
        confirmAction.mockReturnValueOnce(new Promise(() => {}));
        findApplyButton().vm.$emit('click');
        findApplyButton().vm.$emit('click');
        await nextTick();

        expect(confirmAction).toHaveBeenCalledTimes(1);
      });

      it('applies the preset on confirm', async () => {
        confirmAction.mockResolvedValueOnce(true);
        await apply();

        expect(attachHandler).toHaveBeenCalledWith({
          input: {
            securityScanProfileId: proactive.id,
            groupIds: [],
            projectIds: [project.id],
          },
        });
      });

      it('applies nothing on cancel', async () => {
        confirmAction.mockResolvedValueOnce(false);
        await apply();

        expect(attachHandler).not.toHaveBeenCalled();
      });

      it('keeps the drawer open on Esc while confirming', async () => {
        confirmAction.mockReturnValueOnce(new Promise(() => {}));
        findApplyButton().vm.$emit('click');
        await nextTick();

        wrapper.findComponent(GlDrawer).vm.$emit('close');

        expect(wrapper.emitted('close')).toBeUndefined();
      });

      it('emits close on Esc after a cancelled switch', async () => {
        confirmAction.mockResolvedValueOnce(false);
        await apply();

        wrapper.findComponent(GlDrawer).vm.$emit('close');

        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    describe('with mutation errors', () => {
      beforeEach(async () => {
        createComponent({
          props: { project },
          mutationHandler: createAttachHandler(['Project is at its limit']),
        });
        await waitForPromises();
        await apply();
      });

      it('shows the errors in an alert', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Project is at its limit',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
      });

      it('keeps the drawer open', () => {
        expect(wrapper.emitted('close')).toBeUndefined();
        expect(wrapper.emitted('applied')).toBeUndefined();
      });
    });

    describe('with a failed mutation', () => {
      const error = new Error('Network error');

      beforeEach(async () => {
        jest.spyOn(Sentry, 'captureException');
        createComponent({
          props: { project },
          mutationHandler: jest.fn().mockRejectedValue(error),
        });
        await waitForPromises();
        await apply();
      });

      it('shows an alert', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Error applying profile. Please try again.',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
      });

      it('passes the error to Sentry', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(
          expect.objectContaining({ networkError: error }),
        );
      });

      it('keeps the drawer open', () => {
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });
  });

  describe('with items passed', () => {
    const group = 'gid://gitlab/Group/2';
    const otherGroup = 'gid://gitlab/Group/3';
    const otherProject = 'gid://gitlab/Project/2';
    const bulkItemIds = [group, project.id, otherProject];

    const findProfileListDrawer = () => wrapper.findComponent(ProfileListDrawer);
    const apply = async () => {
      findApplyButton().vm.$emit('click');
      await waitForPromises();
    };

    it.each`
      ids                    | title
      ${[project.id]}        | ${'Select an Automated Triage and Remediation profile for 1 item'}
      ${[group, project.id]} | ${'Select an Automated Triage and Remediation profile for 2 items'}
    `('titles the drawer "$title"', async ({ ids, title }) => {
      createComponent({ props: { bulkItemIds: ids } });
      await waitForPromises();

      expect(findProfileListDrawer().props('title')).toBe(title);
    });

    it('shows the Apply profile button', async () => {
      createComponent({ props: { bulkItemIds } });
      await waitForPromises();

      expect(findApplyButton().text()).toBe('Apply profile');
      expect(findApplyButton().props('disabled')).toBe(false);
    });

    it.each`
      ids                                  | selection
      ${[project.id]}                      | ${'1 project'}
      ${[project.id, otherProject]}        | ${'2 projects'}
      ${[group]}                           | ${'1 subgroup'}
      ${[group, otherGroup]}               | ${'2 subgroups'}
      ${[group, project.id, otherProject]} | ${'1 subgroup and 2 projects'}
    `('confirms applying to "$selection"', async ({ ids, selection }) => {
      createComponent({ props: { bulkItemIds: ids } });
      await waitForPromises();
      await apply();

      expect(confirmAction).toHaveBeenCalledWith(`${standard.name} uses GitLab Credits.`, {
        title: `Apply ${standard.name} to ${selection}?`,
        primaryBtnText: 'Apply profile',
      });
    });

    it('hides the drawer while confirming', async () => {
      confirmAction.mockReturnValueOnce(new Promise(() => {}));
      createComponent({ props: { bulkItemIds } });
      await waitForPromises();
      await apply();

      expect(findProfileListDrawer().props('open')).toBe(false);
    });

    describe('on cancel', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(false);
        createComponent({ props: { bulkItemIds } });
        await waitForPromises();
        await apply();
      });

      it('applies nothing', () => {
        expect(attachHandler).not.toHaveBeenCalled();
        expect(wrapper.emitted('applied')).toBeUndefined();
      });

      it('emits close', () => {
        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    describe('on confirm', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(true);
        createComponent({ props: { bulkItemIds } });
        await waitForPromises();
        await findItemByName(proactive.name).trigger('click');
        await apply();
      });

      it('applies the preset to the selected items', () => {
        expect(attachHandler).toHaveBeenCalledWith({
          input: {
            securityScanProfileId: proactive.id,
            groupIds: [group],
            projectIds: [project.id, otherProject],
          },
        });
      });

      it('shows a toast naming the preset and the selection', () => {
        expect(wrapper.vm.$toast.show).toHaveBeenCalledWith(
          `${proactive.name} applied to 1 subgroup and 2 projects.`,
        );
      });

      it('emits applied and close', () => {
        expect(wrapper.emitted('applied')).toEqual([[proactive]]);
        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    describe('with mutation errors', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(true);
        createComponent({
          props: { bulkItemIds },
          mutationHandler: createAttachHandler(['Project A is at its limit', 'Project B failed']),
        });
        await waitForPromises();
        await findItemByName(proactive.name).trigger('click');
        await apply();
      });

      it('shows the drawer on the chosen preset', () => {
        expect(findProfileListDrawer().props('open')).toBe(true);
        expect(findSelectedItem().text()).toContain(proactive.name);
      });

      it('shows the errors in an alert', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Project A is at its limit, Project B failed',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
      });

      it('emits neither applied nor close', () => {
        expect(wrapper.emitted('applied')).toBeUndefined();
        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    describe('with a failed mutation', () => {
      beforeEach(async () => {
        confirmAction.mockResolvedValueOnce(true);
        createComponent({
          props: { bulkItemIds },
          mutationHandler: jest.fn().mockRejectedValue(new Error('Network error')),
        });
        await waitForPromises();
        await apply();
      });

      it('shows the drawer with an alert', () => {
        expect(findProfileListDrawer().props('open')).toBe(true);
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Error applying profile. Please try again.',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
      });
    });
  });

  it('fetches nothing while closed', async () => {
    createComponent({ props: { open: false } });
    await waitForPromises();

    expect(resolver).not.toHaveBeenCalled();
  });

  describe('with the authoring feature flag', () => {
    const authoringFlags = { triageAndRemediationProfileAuthoring: true };
    const createAuthoringComponent = (options = {}) =>
      createComponent({
        queryResolver: createResolver(undefined, { canCreate: true }),
        glFeatures: authoringFlags,
        ...options,
      });

    describe('turning off for a project', () => {
      const namedProject = { ...project, name: 'Tanuki project' };
      const createTurnOffComponent = ({ props = {}, ...options } = {}) =>
        createAuthoringComponent({
          queryResolver: createResolver([standard, proactive], { canCreate: true }),
          props: { project: namedProject, presetId: standard.id, ...props },
          ...options,
        });
      const turnOff = async () => {
        findTurnOffItem().vm.$emit('action');
        await waitForPromises();
      };

      it('shows Turn off in the actions of the profile applied to the project', async () => {
        createTurnOffComponent();
        await waitForPromises();

        expect(findTurnOffItem().props('item')).toEqual({ text: 'Turn off', variant: 'danger' });
      });

      it('hides Turn off on a profile that is not applied to the project', async () => {
        createTurnOffComponent();
        await waitForPromises();
        await findItemByName(proactive.name).trigger('click');

        expect(findTurnOffItem().exists()).toBe(false);
      });

      it('hides Turn off without a project', async () => {
        createTurnOffComponent({ props: { project: null } });
        await waitForPromises();

        expect(findTurnOffItem().exists()).toBe(false);
      });

      it('hides Turn off on the details of a profile', async () => {
        createTurnOffComponent({ props: { detailsOnly: true } });
        await waitForPromises();

        expect(findTurnOffItem().exists()).toBe(false);
      });

      it('shows only Turn off when profiles can not be created or updated', async () => {
        createAuthoringComponent({
          queryResolver: createResolver([standard, proactive]),
          props: { project: namedProject, presetId: standard.id },
        });
        await waitForPromises();

        expect(findActions().exists()).toBe(true);
        expect(findTurnOffItem().exists()).toBe(true);
        expect(wrapper.findComponentByTestId('edit-triage-profile-button').exists()).toBe(false);
        expect(wrapper.findComponentByTestId('duplicate-triage-profile-button').exists()).toBe(
          false,
        );
      });

      it('hides the actions when profiles can not be authored', async () => {
        createComponent({ props: { project: namedProject, presetId: standard.id } });
        await waitForPromises();

        expect(findActions().exists()).toBe(false);
      });

      describe('when clicked', () => {
        beforeEach(async () => {
          createTurnOffComponent();
          await waitForPromises();
        });

        it('asks for a confirmation naming the project', async () => {
          confirmAction.mockResolvedValueOnce(false);
          await turnOff();

          expect(confirmAction).toHaveBeenCalledWith(
            null,
            expect.objectContaining({
              title: 'Turn off Automated Triage and Remediation?',
              modalHtmlMessage:
                '<strong>Automated Triage and Remediation</strong> stops running on <strong>Tanuki project</strong>. You can turn it back on at any time.',
              primaryBtnText: 'Turn off',
              primaryBtnVariant: 'danger',
            }),
          );
        });

        it('does nothing when it is not confirmed', async () => {
          confirmAction.mockResolvedValueOnce(false);
          await turnOff();

          expect(detachHandler).not.toHaveBeenCalled();
          expect(wrapper.emitted('turned-off')).toBeUndefined();
          expect(wrapper.emitted('close')).toBeUndefined();
        });

        it('asks only once while the confirmation is open', () => {
          confirmAction.mockReturnValueOnce(new Promise(() => {}));
          findTurnOffItem().vm.$emit('action');
          findTurnOffItem().vm.$emit('action');

          expect(confirmAction).toHaveBeenCalledTimes(1);
        });

        describe('and confirmed', () => {
          beforeEach(async () => {
            confirmAction.mockResolvedValueOnce(true);
            await turnOff();
          });

          it('detaches the profile from the project', () => {
            expect(detachHandler).toHaveBeenCalledWith({
              input: { securityScanProfileId: standard.id, projectIds: [project.id] },
            });
          });

          it('shows a toast naming the project', () => {
            expect(wrapper.vm.$toast.show).toHaveBeenCalledWith(
              'Automated Triage and Remediation turned off for Tanuki project',
            );
          });

          it('emits turned-off with the profile, then closes the drawer', () => {
            expect(wrapper.emitted('turned-off')).toHaveLength(1);
            expect(wrapper.emitted('turned-off')[0][0]).toMatchObject({ id: standard.id });
            expect(wrapper.emitted('close')).toHaveLength(1);
          });
        });
      });

      it('escapes the project name in the confirmation #security', async () => {
        createTurnOffComponent({
          props: { project: { ...project, name: '<img src=x onerror=alert(1)>' } },
        });
        await waitForPromises();
        confirmAction.mockResolvedValueOnce(false);
        await turnOff();

        expect(confirmAction.mock.calls[0][1].modalHtmlMessage).toContain(
          '<strong>&lt;img src=x onerror=alert(1)&gt;</strong>',
        );
      });

      it('keeps the drawer open on Esc while turning off', async () => {
        createTurnOffComponent({
          detachMutationHandler: jest.fn(() => new Promise(() => {})),
        });
        await waitForPromises();
        confirmAction.mockResolvedValueOnce(true);
        await turnOff();

        wrapper.findComponent(GlDrawer).vm.$emit('close');

        expect(wrapper.emitted('close')).toBeUndefined();
      });

      describe('with mutation errors', () => {
        beforeEach(async () => {
          createTurnOffComponent({
            detachMutationHandler: createDetachHandler(['You cannot turn it off']),
          });
          await waitForPromises();
          confirmAction.mockResolvedValueOnce(true);
          await turnOff();
        });

        it('shows the errors in an alert and keeps the drawer open', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message: 'You cannot turn it off',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
          expect(wrapper.emitted('turned-off')).toBeUndefined();
          expect(wrapper.emitted('close')).toBeUndefined();
        });
      });

      describe('with a failed request', () => {
        const error = new Error('Network error');

        beforeEach(async () => {
          jest.spyOn(Sentry, 'captureException');
          createTurnOffComponent({
            detachMutationHandler: jest.fn().mockRejectedValue(error),
          });
          await waitForPromises();
          confirmAction.mockResolvedValueOnce(true);
          await turnOff();
        });

        it('shows a generic alert and reports to Sentry', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message: 'Failed to turn off Automated Triage and Remediation.',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
          expect(Sentry.captureException).toHaveBeenCalledWith(error);
          expect(wrapper.emitted('turned-off')).toBeUndefined();
        });
      });
    });

    it('fetches all the profiles of the group', async () => {
      createAuthoringComponent();
      await waitForPromises();

      expect(resolver).toHaveBeenCalledWith({
        fullPath: GROUP_FULL_PATH,
        gitlabRecommended: undefined,
      });
    });

    it('names the dropdown item Duplicate', async () => {
      createAuthoringComponent();
      await waitForPromises();

      expect(findDuplicateItem().props('item').text).toBe('Duplicate');
    });

    it('shows the create button and the actions dropdown', async () => {
      createAuthoringComponent();
      await waitForPromises();

      expect(findCreateButton().exists()).toBe(true);
      expect(findActions().exists()).toBe(true);
    });

    it('disables the create button and hides the actions without permission to create profiles', async () => {
      createComponent({ glFeatures: authoringFlags });
      await waitForPromises();

      expect(findCreateButton().props('disabled')).toBe(true);
      expect(wrapper.findComponent(InsufficientPermissionsPopover).exists()).toBe(true);
      expect(findActions().exists()).toBe(false);
    });

    it('hides the create button and actions with details only', async () => {
      createAuthoringComponent({ props: { detailsOnly: true, profile: standard } });
      await waitForPromises();

      expect(findActions().exists()).toBe(false);
    });

    it('hides the create button and actions without the feature flag', async () => {
      createComponent({ queryResolver: createResolver(undefined, { canCreate: true }) });
      await waitForPromises();

      expect(findCreateButton().exists()).toBe(false);
      expect(findActions().exists()).toBe(false);
    });

    describe('duplicating a profile', () => {
      beforeEach(async () => {
        createAuthoringComponent({ props: { presetId: standard.id } });
        await waitForPromises();
        duplicate();
        await nextTick();
      });

      it('titles the drawer like a new profile', () => {
        expect(wrapper.findComponent(ProfileListDrawer).props('title')).toBe(
          'Create an Automated Triage and Remediation profile',
        );
      });

      it('opens the form with the copied name and description', () => {
        expect(findForm().props()).toMatchObject({
          profileType: 'Automated Triage and Remediation',
          initialName: `${standard.name} (copy)`,
          initialDescription: standard.description,
          submitText: 'Create profile',
        });
        expect(findDetail().exists()).toBe(false);
      });

      it('creates the profile with the settings of the source', async () => {
        await findForm().vm.$emit('save', { name: 'My copy', description: 'Mine' });

        expect(createHandler).toHaveBeenCalledWith({
          input: {
            namespaceId: 'gid://gitlab/Group/1',
            scanType: SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
            name: 'My copy',
            description: 'Mine',
            stripDefaults: false,
            triggers: [
              {
                triggerType: 'SAST_FALSE_POSITIVE',
                configuration: {
                  triageAndRemediation: {
                    sastFalsePositive: { severityLevel: 'MEDIUM', runMode: 'AUTO', cweClasses: [] },
                  },
                },
              },
              { triggerType: 'SAST_VULNERABILITY_RESOLUTION' },
            ],
          },
        });
      });

      it('refreshes the list, selects the new profile and shows a toast', async () => {
        await findForm().vm.$emit('save', { name: 'My copy', description: 'Mine' });
        await waitForPromises();

        expect(resolver).toHaveBeenCalledTimes(2);
        expect(findForm().exists()).toBe(false);
        expect(wrapper.vm.$toast.show).toHaveBeenCalledWith('Profile My copy created');
      });

      it('closes the form on cancel', async () => {
        await findForm().vm.$emit('cancel');

        expect(findForm().exists()).toBe(false);
        expect(findDetail().exists()).toBe(true);
      });
    });

    describe('on a subgroup page', () => {
      it('creates the profile in the root group', async () => {
        createAuthoringComponent({ rootGroupId: '7' });
        await waitForPromises();
        duplicate();
        await nextTick();
        await findForm().vm.$emit('save', { name: 'Copy', description: '' });

        expect(createHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({ namespaceId: 'gid://gitlab/Group/7' }),
        });
      });
    });

    describe('creating a profile', () => {
      beforeEach(async () => {
        createAuthoringComponent();
        await waitForPromises();
        await findCreateButton().vm.$emit('click');
      });

      it('narrows the drawer and hides the list', () => {
        expect(wrapper.findComponent(ProfileListDrawer).props()).toMatchObject({
          narrow: true,
          showList: false,
        });
      });

      it('restores the list on cancel', async () => {
        await findForm().vm.$emit('cancel');

        expect(wrapper.findComponent(ProfileListDrawer).props()).toMatchObject({
          narrow: false,
          showList: true,
        });
      });

      it('opens an empty form', () => {
        expect(findForm().props()).toMatchObject({
          initialName: '',
          initialDescription: '',
          submitText: 'Create profile',
        });
      });

      it('creates the profile from the recommended preset', async () => {
        await findForm().vm.$emit('save', { name: 'New', description: 'Fresh' });

        expect(createHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({
            name: 'New',
            description: 'Fresh',
            triggers: expect.arrayContaining([
              expect.objectContaining({ triggerType: 'SAST_FALSE_POSITIVE' }),
            ]),
          }),
        });
      });
    });

    describe('with mutation errors', () => {
      beforeEach(async () => {
        createAuthoringComponent({
          createMutationHandler: createCreateHandler(['Name has already been taken'], null),
        });
        await waitForPromises();
        duplicate();
        await nextTick();
        await findForm().vm.$emit('save', { name: 'Dup', description: '' });
        await waitForPromises();
      });

      it('shows the errors in an alert and keeps the form open', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Name has already been taken',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
        expect(findForm().exists()).toBe(true);
      });
    });

    describe('with a failed mutation', () => {
      beforeEach(async () => {
        jest.spyOn(Sentry, 'captureException');
        createAuthoringComponent({
          createMutationHandler: jest.fn().mockRejectedValue(new Error('boom')),
        });
        await waitForPromises();
        duplicate();
        await nextTick();
        await findForm().vm.$emit('save', { name: 'Dup', description: '' });
        await waitForPromises();
      });

      it('shows a generic alert and reports to Sentry', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message: 'Failed to create “Dup”.',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
        expect(Sentry.captureException).toHaveBeenCalledWith(new Error('boom'));
      });
    });

    describe('with a failed refetch after the profile is created', () => {
      const refetchError = new Error('refetch failed');

      beforeEach(async () => {
        jest.spyOn(Sentry, 'captureException');
        const queryResolver = createResolver(undefined, { canCreate: true });
        createAuthoringComponent({ queryResolver });
        await waitForPromises();
        duplicate();
        await nextTick();
        queryResolver.mockRejectedValue(refetchError);
        await findForm().vm.$emit('save', { name: 'Dup', description: '' });
        await waitForPromises();
      });

      it('says the profile was created, closes the form and reports to Sentry', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message:
            '“Dup” was created, but the list could not be refreshed. Please refresh the page.',
          containerSelector: '.js-triage-profile-drawer-flash-container',
        });
        expect(findForm().exists()).toBe(false);
        expect(Sentry.captureException).toHaveBeenCalledWith(refetchError);
      });
    });

    describe('editing a profile', () => {
      const custom = buildPreset('custom', 'My team profile', {
        gitlabRecommended: false,
        description: 'Team rules',
        projectCount: 5,
      });
      const findEditItem = () => wrapper.findComponentByTestId('edit-triage-profile-button');
      const createEditComponent = (options = {}) =>
        createAuthoringComponent({
          queryResolver: createResolver([standard, custom], { canCreate: true, canUpdate: true }),
          ...options,
        });

      it('hides the Edit item without permission to update profiles', async () => {
        createAuthoringComponent();
        await waitForPromises();

        expect(findEditItem().exists()).toBe(false);
      });

      it('shows only Edit with permission to update but not to create profiles', async () => {
        createAuthoringComponent({
          queryResolver: createResolver([standard], { canUpdate: true }),
        });
        await waitForPromises();

        expect(findEditItem().exists()).toBe(true);
        expect(findDuplicateItem().exists()).toBe(false);
      });

      it('disables Edit on a GitLab-managed profile and explains why', async () => {
        createEditComponent();
        await waitForPromises();

        expect(findEditItem().props('disabled')).toBe(true);
        expect(findEditItem().attributes('title')).toBe(
          "GitLab-managed profiles can't be edited. Duplicate to make a customized version.",
        );
      });

      it('does not open the form when Edit is triggered on a GitLab-managed profile', async () => {
        createEditComponent();
        await waitForPromises();

        findEditItem().vm.$emit('action');
        await nextTick();

        expect(findForm().exists()).toBe(false);
      });

      describe('with a custom profile selected', () => {
        beforeEach(async () => {
          createEditComponent({ props: { presetId: custom.id } });
          await waitForPromises();
        });

        it('enables Edit', () => {
          expect(findEditItem().props('disabled')).toBe(false);
          expect(findEditItem().attributes('title')).toBe('');
        });

        describe('and Edit clicked', () => {
          beforeEach(async () => {
            findEditItem().vm.$emit('action');
            await nextTick();
          });

          it('titles the drawer as an edit', () => {
            expect(wrapper.findComponent(ProfileListDrawer).props('title')).toBe(
              'Edit an Automated Triage and Remediation profile',
            );
          });

          it('opens the form with the current name and description', () => {
            expect(findForm().props()).toMatchObject({
              initialName: 'My team profile',
              initialDescription: 'Team rules',
              submitText: 'Save changes',
            });
          });

          it('updates the name and description only', async () => {
            await findForm().vm.$emit('save', { name: 'Renamed', description: 'New rules' });
            await waitForPromises();

            expect(updateHandler).toHaveBeenCalledWith({
              input: { id: custom.id, name: 'Renamed', description: 'New rules' },
            });
            expect(createHandler).not.toHaveBeenCalled();
          });

          it('closes the form, refreshes the list and shows a toast', async () => {
            await findForm().vm.$emit('save', { name: 'Renamed', description: 'New rules' });
            await waitForPromises();

            expect(resolver).toHaveBeenCalledTimes(2);
            expect(findForm().exists()).toBe(false);
            expect(wrapper.vm.$toast.show).toHaveBeenCalledWith(
              'Changes saved and applied to 5 projects',
            );
          });

          it('closes the form on cancel', async () => {
            await findForm().vm.$emit('cancel');

            expect(findForm().exists()).toBe(false);
            expect(updateHandler).not.toHaveBeenCalled();
          });
        });
      });

      it('shows a plain toast when the profile is not applied to any project', async () => {
        const unapplied = buildPreset('unapplied', 'New profile', {
          gitlabRecommended: false,
          projectCount: 0,
        });
        createEditComponent({
          props: { presetId: unapplied.id },
          queryResolver: createResolver([standard, unapplied], {
            canCreate: true,
            canUpdate: true,
          }),
        });
        await waitForPromises();
        findEditItem().vm.$emit('action');
        await nextTick();

        await findForm().vm.$emit('save', { name: 'Renamed', description: '' });
        await waitForPromises();

        expect(wrapper.vm.$toast.show).toHaveBeenCalledWith('Changes saved');
      });

      describe('editing the capabilities', () => {
        const configured = buildPreset('configured', 'Configured profile', {
          gitlabRecommended: false,
          triggers: ['SAST_FALSE_POSITIVE', 'VULNERABILITY_ENRICHMENT'],
          triggerSettings: standard.triggerSettings,
        });
        const toggle = (triggerType, enabled) =>
          findCapabilities().vm.$emit('toggle', { triggerType, enabled });

        beforeEach(async () => {
          createEditComponent({
            props: { presetId: configured.id },
            queryResolver: createResolver([standard, configured], {
              canCreate: true,
              canUpdate: true,
            }),
          });
          await waitForPromises();
          findEditItem().vm.$emit('action');
          await nextTick();
        });

        it('passes the triggers of the profile to editable capabilities', () => {
          expect(findCapabilities().props()).toMatchObject({
            editable: true,
            triggers: configured.triggers,
            triggerSettings: configured.triggerSettings,
          });
        });

        it('sends no triggers when none changed', async () => {
          await findForm().vm.$emit('save', { name: 'Same', description: '' });
          await waitForPromises();

          expect(updateHandler).toHaveBeenCalledWith({
            input: { id: configured.id, name: 'Same', description: '' },
          });
        });

        it('sends the full trigger set with the stored settings when one is turned on', async () => {
          toggle('SBOM_INGESTED', true);
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Same', description: '' });
          await waitForPromises();

          expect(updateHandler).toHaveBeenCalledWith({
            input: {
              id: configured.id,
              name: 'Same',
              description: '',
              stripDefaults: false,
              triggers: [
                expect.objectContaining({
                  triggerType: 'SAST_FALSE_POSITIVE',
                  configuration: expect.any(Object),
                }),
                { triggerType: 'VULNERABILITY_ENRICHMENT' },
                { triggerType: 'SBOM_INGESTED' },
              ],
            },
          });
        });

        it('leaves out a capability that is turned off and keeps the others', async () => {
          toggle('SAST_FALSE_POSITIVE', false);
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Same', description: '' });
          await waitForPromises();

          expect(updateHandler).toHaveBeenCalledWith({
            input: expect.objectContaining({
              triggers: [{ triggerType: 'VULNERABILITY_ENRICHMENT' }],
            }),
          });
        });

        it('sends no triggers after a change is turned back', async () => {
          toggle('SBOM_INGESTED', true);
          toggle('SBOM_INGESTED', false);
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Same', description: '' });
          await waitForPromises();

          expect(updateHandler.mock.calls[0][0].input.triggers).toBeUndefined();
        });

        it('disables save once every capability is turned off', async () => {
          toggle('SAST_FALSE_POSITIVE', false);
          await nextTick();
          expect(findForm().props('isSubmitDisabled')).toBe(false);

          toggle('VULNERABILITY_ENRICHMENT', false);
          await nextTick();

          expect(findForm().props('isSubmitDisabled')).toBe(true);
        });

        it('starts from the stored triggers when the form is reopened', async () => {
          toggle('SBOM_INGESTED', true);
          await findForm().vm.$emit('cancel');
          findEditItem().vm.$emit('action');
          await nextTick();

          expect(findCapabilities().props('triggers')).toEqual(configured.triggers);
        });

        describe('editing the settings', () => {
          const updateSetting = (triggerType, key, value) =>
            findCapabilities().vm.$emit('update-setting', { triggerType, key, value });
          const save = async () => {
            await nextTick();
            await findForm().vm.$emit('save', { name: 'Same', description: '' });
            await waitForPromises();
          };

          it('sends the changed settings with the full trigger set', async () => {
            updateSetting('SAST_FALSE_POSITIVE', 'runMode', 'MANUAL');
            await save();

            expect(updateHandler).toHaveBeenCalledWith({
              input: {
                id: configured.id,
                name: 'Same',
                description: '',
                stripDefaults: false,
                triggers: [
                  {
                    triggerType: 'SAST_FALSE_POSITIVE',
                    configuration: {
                      triageAndRemediation: {
                        sastFalsePositive: {
                          severityLevel: 'MEDIUM',
                          runMode: 'MANUAL',
                          cweClasses: [],
                        },
                      },
                    },
                  },
                  { triggerType: 'VULNERABILITY_ENRICHMENT' },
                ],
              },
            });
          });

          it('passes the changed settings to the capabilities', async () => {
            updateSetting('SAST_FALSE_POSITIVE', 'severityLevel', 'HIGH');
            await nextTick();

            expect(findCapabilities().props('triggerSettings')[0].configuration).toMatchObject({
              severityLevel: 'HIGH',
              runMode: 'AUTO',
            });
          });

          it('sends no triggers after a change is turned back', async () => {
            updateSetting('SAST_FALSE_POSITIVE', 'runMode', 'MANUAL');
            updateSetting('SAST_FALSE_POSITIVE', 'runMode', 'AUTO');
            await save();

            expect(updateHandler.mock.calls[0][0].input.triggers).toBeUndefined();
          });

          it('starts a capability that was just turned on from the defaults', async () => {
            toggle('SAST_VULNERABILITY_RESOLUTION', true);
            updateSetting('SAST_VULNERABILITY_RESOLUTION', 'severityLevel', 'HIGH');
            await save();

            expect(updateHandler.mock.calls[0][0].input.triggers).toContainEqual({
              triggerType: 'SAST_VULNERABILITY_RESOLUTION',
              configuration: {
                triageAndRemediation: {
                  sastVulnerabilityResolution: { severityLevel: 'HIGH', runMode: 'AUTO' },
                },
              },
            });
          });

          it('sends the dependency settings with the defaults of a capability turned on', async () => {
            toggle('SBOM_INGESTED', true);
            updateSetting('SBOM_INGESTED', 'cooldown', 3);
            await save();

            expect(updateHandler.mock.calls[0][0].input.triggers).toContainEqual({
              triggerType: 'SBOM_INGESTED',
              configuration: {
                triageAndRemediation: {
                  sbomIngested: {
                    autoRemediation: {
                      severityLevel: 'HIGH',
                      upgradePolicy: 'MINOR',
                      openMergeRequestsLimit: 30,
                      cooldown: 3,
                      runnerTags: [],
                      batchUpdates: false,
                      maxUpdatesPerBatch: 10,
                    },
                  },
                },
              },
            });
          });

          describe('with an invalid setting', () => {
            beforeEach(async () => {
              toggle('SBOM_INGESTED', true);
              updateSetting('SBOM_INGESTED', 'cooldown', 101);
              await nextTick();
            });

            it('disables save and says why', () => {
              expect(findForm().props()).toMatchObject({
                isSubmitDisabled: true,
                submitDisabledReason: 'Fix the highlighted fields.',
              });
            });

            it('enables save again once it is fixed', async () => {
              updateSetting('SBOM_INGESTED', 'cooldown', 100);
              await nextTick();

              expect(findForm().props()).toMatchObject({
                isSubmitDisabled: false,
                submitDisabledReason: '',
              });
            });

            it('enables save again once the capability is turned off', async () => {
              toggle('SBOM_INGESTED', false);
              await nextTick();

              expect(findForm().props('isSubmitDisabled')).toBe(false);
            });
          });

          it('gives no reason when save is disabled for having no capability', async () => {
            toggle('SAST_FALSE_POSITIVE', false);
            toggle('VULNERABILITY_ENRICHMENT', false);
            await nextTick();

            expect(findForm().props()).toMatchObject({
              isSubmitDisabled: true,
              submitDisabledReason: '',
            });
          });

          it('leaves a cleared number out, so the backend applies its default', async () => {
            toggle('SBOM_INGESTED', true);
            updateSetting('SBOM_INGESTED', 'cooldown', '');
            await nextTick();
            await findForm().vm.$emit('save', { name: 'Same', description: '' });
            await waitForPromises();

            const trigger = updateHandler.mock.calls[0][0].input.triggers.find(
              ({ triggerType }) => triggerType === 'SBOM_INGESTED',
            );

            expect(
              trigger.configuration.triageAndRemediation.sbomIngested.autoRemediation,
            ).not.toHaveProperty('cooldown');
          });

          it('starts from the stored settings when the form is reopened', async () => {
            updateSetting('SAST_FALSE_POSITIVE', 'runMode', 'MANUAL');
            await findForm().vm.$emit('cancel');
            findEditItem().vm.$emit('action');
            await nextTick();

            expect(findCapabilities().props('triggerSettings')).toEqual(configured.triggerSettings);
          });
        });
      });

      describe('with mutation errors', () => {
        const dismiss = jest.fn();

        beforeEach(async () => {
          createAlert.mockReturnValue({ dismiss });
          createEditComponent({
            props: { presetId: custom.id },
            updateMutationHandler: createUpdateHandler(['Name has already been taken'], null),
          });
          await waitForPromises();
          findEditItem().vm.$emit('action');
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Dup', description: '' });
          await waitForPromises();
        });

        it('shows the errors in an alert and keeps the form open', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message: 'Name has already been taken',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
          expect(findForm().exists()).toBe(true);
        });

        it('dismisses the alert when the form is cancelled', async () => {
          await findForm().vm.$emit('cancel');

          expect(dismiss).toHaveBeenCalled();
          expect(findForm().exists()).toBe(false);
        });
      });

      describe('with a failed mutation', () => {
        beforeEach(async () => {
          jest.spyOn(Sentry, 'captureException');
          createEditComponent({
            props: { presetId: custom.id },
            updateMutationHandler: jest.fn().mockRejectedValue(new Error('boom')),
          });
          await waitForPromises();
          findEditItem().vm.$emit('action');
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Renamed', description: '' });
          await waitForPromises();
        });

        it('shows a generic alert and reports to Sentry', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message: 'Failed to update “Renamed”.',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
          expect(Sentry.captureException).toHaveBeenCalledWith(new Error('boom'));
        });
      });

      describe('with a top-level GraphQL error from the backend', () => {
        beforeEach(async () => {
          createEditComponent({
            props: { presetId: custom.id },
            updateMutationHandler: jest.fn().mockResolvedValue({
              errors: [{ message: 'Runner tags can have at most 20 items.' }],
            }),
          });
          await waitForPromises();
          findEditItem().vm.$emit('action');
          await nextTick();
          await findForm().vm.$emit('save', { name: 'Renamed', description: '' });
          await waitForPromises();
        });

        it('shows the error in an alert', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message: 'Runner tags can have at most 20 items.',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
        });
      });

      describe('with a failed refetch after the profile is updated', () => {
        const refetchError = new Error('refetch failed');

        beforeEach(async () => {
          jest.spyOn(Sentry, 'captureException');
          const queryResolver = createResolver([standard, custom], {
            canCreate: true,
            canUpdate: true,
          });
          createEditComponent({ props: { presetId: custom.id }, queryResolver });
          await waitForPromises();
          findEditItem().vm.$emit('action');
          await nextTick();
          queryResolver.mockRejectedValue(refetchError);
          await findForm().vm.$emit('save', { name: 'Renamed', description: '' });
          await waitForPromises();
        });

        it('says the profile was updated, closes the form and reports to Sentry', () => {
          expect(createAlert).toHaveBeenCalledWith({
            message:
              '“Renamed” was updated, but the list could not be refreshed. Please refresh the page.',
            containerSelector: '.js-triage-profile-drawer-flash-container',
          });
          expect(findForm().exists()).toBe(false);
          expect(Sentry.captureException).toHaveBeenCalledWith(refetchError);
        });
      });
    });
  });

  describe('with no Standard in the data', () => {
    it('renders the first preset as current', async () => {
      createComponent({ queryResolver: createResolver([conservative, proactive]) });
      await waitForPromises();

      expect(findSelectedItem().text()).toContain(conservative.name);
    });
  });

  describe('with no triage presets', () => {
    const findEmptyState = () => wrapper.findByTestId('triage-profile-empty');

    it.each`
      scenario                   | queryResolver
      ${'no profiles'}           | ${createResolver([])}
      ${'only other scan types'} | ${createResolver([secretDetection])}
      ${'no group'}              | ${jest.fn().mockResolvedValue({ data: { group: null } })}
    `('shows the empty state with $scenario', async ({ queryResolver }) => {
      createComponent({ queryResolver });
      await waitForPromises();

      expect(findEmptyState().exists()).toBe(true);
      expect(findListItems()).toHaveLength(0);
      expect(findDetail().exists()).toBe(false);
    });

    it('hides the empty state when presets exist', async () => {
      createComponent();
      await waitForPromises();

      expect(findEmptyState().exists()).toBe(false);
    });

    it('hides the empty state after a failed query', async () => {
      createComponent({ queryResolver: jest.fn().mockRejectedValue(new Error('Network error')) });
      await waitForPromises();

      expect(findEmptyState().exists()).toBe(false);
    });
  });

  describe('with a failed query', () => {
    const error = new Error('Network error');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException');
      createComponent({ queryResolver: jest.fn().mockRejectedValue(error) });
      await waitForPromises();
    });

    it('shows an alert', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message: 'Failed to load triage and remediation profiles.',
        containerSelector: '.js-triage-profile-drawer-flash-container',
      });
    });

    it('passes the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalled();
    });

    it('hides the list', () => {
      expect(wrapper.findByTestId('triage-profile-list').exists()).toBe(false);
    });
  });

  it('emits close on dismiss', () => {
    createComponent();

    wrapper.findComponent(GlDrawer).vm.$emit('close');

    expect(wrapper.emitted('close')).toHaveLength(1);
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    const reopen = async () => {
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
    };

    it.each`
      props                                       | property
      ${{ project }}                              | ${'single'}
      ${{ bulkItemIds: [project.id] }}            | ${'bulk'}
      ${{ detailsOnly: true, profile: standard }} | ${'details'}
      ${{}}                                       | ${'details'}
    `('tracks the drawer opening in $property mode', async ({ props, property }) => {
      createComponent({ props: { entryPoint: 'inventory', ...props } });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      await reopen();

      expect(trackEventSpy).toHaveBeenCalledWith(
        'open_triage_profile_drawer',
        { label: 'inventory', property },
        undefined,
      );
    });

    it('tracks the apply with the preset and the item count', async () => {
      confirmAction.mockResolvedValueOnce(true);
      createComponent({
        props: { entryPoint: 'inventory', bulkItemIds: ['gid://gitlab/Group/2', project.id] },
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      await waitForPromises();
      await findItemByName(proactive.name).trigger('click');
      findApplyButton().vm.$emit('click');
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledWith(
        'apply_triage_profile_from_drawer',
        { label: 'inventory', property: proactive.name, value: 2 },
        undefined,
      );
    });

    it('tracks a custom profile as "custom" instead of its name', async () => {
      const custom = buildPreset('custom', 'My team profile', { gitlabRecommended: false });
      createComponent({
        props: { entryPoint: 'project_tab', project },
        queryResolver: createResolver([standard, custom]),
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      await waitForPromises();
      await findItemByName(custom.name).trigger('click');
      findApplyButton().vm.$emit('click');
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledWith(
        'apply_triage_profile_from_drawer',
        { label: 'project_tab', property: 'custom', value: 1 },
        undefined,
      );
    });

    it('does not track the apply when the mutation returns errors', async () => {
      createComponent({
        props: { entryPoint: 'project_tab', project },
        mutationHandler: createAttachHandler(['Project is at its limit']),
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      await waitForPromises();
      findApplyButton().vm.$emit('click');
      await waitForPromises();

      expect(trackEventSpy).not.toHaveBeenCalled();
    });
  });
});
