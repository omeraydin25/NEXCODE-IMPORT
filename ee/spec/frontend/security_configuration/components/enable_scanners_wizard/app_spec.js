import Vue, { nextTick } from 'vue';
import VueRouter from 'vue-router';
import VueApollo from 'vue-apollo';
import { GlButton, GlIcon, GlAlert, GlSkeletonLoader, GlLink } from '@gitlab/ui';
import { InternalEvents } from '~/tracking';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import setWindowLocation from 'helpers/set_window_location_helper';
import EnableScannersWizard from 'ee/security_configuration/components/enable_scanners_wizard/app.vue';
import ConfirmUnsavedChangesDialog from '~/vue_shared/components/confirm_unsaved_changes_dialog.vue';
import {
  ROUTE_ENABLE_SCANNERS,
  ROUTE_APPROACH,
  ROUTE_ITEMS,
  ROUTE_SCANNERS,
  ROUTE_MODE,
  ROUTE_REVIEW,
  ROUTE_CONFIRMATION,
  APPROACH_QUICK,
  APPROACH_ADVANCED,
} from 'ee/security_configuration/components/enable_scanners_wizard/constants';
import { scannerWizard } from 'ee/security_configuration/components/enable_scanners_wizard/scanner_wizard';
import { createRoutes } from 'ee/security_configuration/routes';
import groupAvailableSecurityScanProfilesQuery from 'ee/security_configuration/graphql/scan_profiles/group_available_security_scan_profiles.query.graphql';
import groupSecurityPostureCountersQuery from 'ee/security_configuration/graphql/scan_profiles/group_security_posture_counters.query.graphql';
import groupAnalyzerStatusesQuery from 'ee/security_configuration/graphql/scan_profiles/group_analyzer_statuses.query.graphql';
import securityScanProfileAttachMutation from 'ee/security_configuration/graphql/scan_profiles/security_scan_profile_attach.mutation.graphql';
import { mockGroupUserPermissions, mockScanner, mockScanner2 } from '../scan_profiles/mock_data';

Vue.use(VueRouter);
Vue.use(VueApollo);

const GROUP_FULL_PATH = 'group/path';
const GROUP_ID = 1;
const GROUP_GID = 'gid://gitlab/Group/1';

const sastProfile = mockScanner2;
const secretProfile1 = mockScanner;
const secretProfile2 = {
  id: 'gid://gitlab/Security::ScanProfile/3',
  name: 'Alternate Secret Detection Profile',
  description: 'Detects secrets too',
  scanType: 'SECRET_DETECTION',
  gitlabRecommended: false,
  triggers: ['GIT_PUSH_EVENT'],
  projectCount: 0,
  projectCountInNamespace: null,
  triggerSettings: [],
  __typename: 'ScanProfileType',
};
const skillguardProfile = {
  ...sastProfile,
  id: 'gid://gitlab/Security::ScanProfile/99',
  scanType: 'SKILLGUARD',
};
const availableScanners = [sastProfile, secretProfile1, secretProfile2];

const defaultAvailableScannersHandler = () =>
  jest.fn().mockResolvedValue({
    data: {
      group: {
        id: GROUP_GID,
        name: 'group',
        userPermissions: mockGroupUserPermissions,
        availableSecurityScanProfiles: availableScanners,
        __typename: 'Group',
      },
    },
  });

const postureCounters = {
  total: 10,
  withScanners: 0,
  withFailures: 0,
  withStale: 0,
  withTriageCoverage: 4,
  __typename: 'SecurityPostureCounters',
};

const defaultPostureCountersHandler = () =>
  jest.fn().mockResolvedValue({
    data: {
      group: {
        id: GROUP_GID,
        webPath: '/group/path',
        securityPostureCounters: postureCounters,
        __typename: 'Group',
      },
    },
  });

const countsRouterViewStub = {
  name: 'RouterView',
  inject: ['wizard'],
  template:
    '<div data-testid="injected-counts">{{ JSON.stringify(wizard.attachModeProjectCounts) }}</div>',
};

const defaultAnalyzerStatusesHandler = () =>
  jest.fn().mockResolvedValue({
    data: {
      group: {
        id: GROUP_GID,
        analyzerStatuses: [
          {
            analyzerType: 'SECRET_DETECTION',
            success: 0,
            failure: 0,
            stale: 0,
            notConfigured: 3,
            totalProjectsCount: 10,
            updatedAt: null,
            __typename: 'AnalyzerGroupStatusType',
          },
        ],
        __typename: 'Group',
      },
    },
  });

const attachHandlerWithErrors = (errors = []) =>
  jest.fn().mockResolvedValue({
    data: {
      securityScanProfileAttach: {
        __typename: 'SecurityScanProfileAttachPayload',
        clientMutationId: '1',
        errors,
      },
    },
  });

describe('EnableScannersWizard', () => {
  let wrapper;
  let router;
  let availableScannersHandler;
  let attachHandler;
  let postureCountersHandler;
  let analyzerStatusesHandler;

  const { bindInternalEventDocument } = useMockInternalEventsTracking();

  const createComponent = async ({
    approach = APPROACH_QUICK,
    initialRoute = ROUTE_APPROACH,
    initialRouteQuery = {},
    selectedItems = [],
    selectedProfiles = [],
    areAllItemsSelected = false,
    attachMode,
    scannerWizardAttachModes = false,
    availableScannersHandler: availableScannersHandlerOverride,
    attachHandler: attachHandlerOverride,
    wizardProps = scannerWizard,
    wizardRoutes = createRoutes(),
    stubs = {},
  } = {}) => {
    availableScannersHandler =
      availableScannersHandlerOverride ?? defaultAvailableScannersHandler();
    attachHandler = attachHandlerOverride ?? attachHandlerWithErrors();
    postureCountersHandler = defaultPostureCountersHandler();
    analyzerStatusesHandler = defaultAnalyzerStatusesHandler();

    wrapper?.destroy();
    window.gon.features = { scannerWizardAttachModes };
    router = new VueRouter({ routes: wizardRoutes });
    await router.push({ name: initialRoute, query: initialRouteQuery });

    wrapper = shallowMountExtended(EnableScannersWizard, {
      router,
      propsData: wizardProps,
      apolloProvider: createMockApollo([
        [groupAvailableSecurityScanProfilesQuery, availableScannersHandler],
        [securityScanProfileAttachMutation, attachHandler],
        [groupSecurityPostureCountersQuery, postureCountersHandler],
        [groupAnalyzerStatusesQuery, analyzerStatusesHandler],
      ]),
      provide: {
        groupFullPath: GROUP_FULL_PATH,
        groupId: GROUP_ID,
      },
      data: () => ({
        approach,
        selectedItems,
        selectedProfiles,
        areAllItemsSelected,
        ...(attachMode && { attachMode }),
      }),
      stubs,
    });
  };

  const findSteps = () => wrapper.findAllByTestId('wizard-step');
  const findStepCheckmarks = () =>
    wrapper
      .findAllComponents(GlIcon)
      .wrappers.filter((icon) => icon.props('name') === 'check-circle-filled');
  const findRouterView = () => wrapper.findComponent({ name: 'RouterView' });
  const findButtons = () => wrapper.findAllComponents(GlButton);
  const findCancelButton = () => wrapper.findComponentByTestId('cancel-button');
  const findBackButton = () => wrapper.findComponentByTestId('back-button');
  const findNextButton = () => wrapper.findComponentByTestId('next-button');
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findExitModal = () => wrapper.findComponentByTestId('exit-confirmation-modal');
  const findLoadingSkeleton = () => wrapper.findByTestId('wizard-content-loading-skeleton');
  const findSkeletonLoaders = () => wrapper.findAllComponents(GlSkeletonLoader);
  const findInjectedCounts = () => wrapper.findByTestId('injected-counts');

  beforeEach(async () => {
    await createComponent();
  });

  afterEach(() => {
    wrapper?.destroy();
  });

  it('renders a Cancel link-button that goes to the root route', () => {
    expect(findCancelButton().text()).toBe('Cancel');
    expect(findCancelButton().attributes('to')).toBe('/');
  });

  it('shows the approach step at the wizard root', async () => {
    setWindowLocation('#/');
    await createComponent({ initialRoute: ROUTE_ENABLE_SCANNERS });

    expect(router.currentRoute.name).toBe(ROUTE_APPROACH);
  });

  describe('stepper indicator', () => {
    it('renders each step', () => {
      const steps = findSteps();

      expect(steps).toHaveLength(4);
      expect(steps.at(0).text()).toContain('Select approach');
      expect(steps.at(1).text()).toContain('Select projects');
      expect(steps.at(2).text()).toContain('Select scanners');
      expect(steps.at(3).text()).toContain('Review configuration');
    });

    it('highlights the current step and shows checkmarks for completed steps', async () => {
      await createComponent({ initialRoute: ROUTE_SCANNERS });

      const steps = findSteps();

      expect(steps.at(0).classes('gl-bg-transparent')).toBe(true);
      expect(steps.at(1).classes('gl-bg-transparent')).toBe(true);
      expect(steps.at(2).classes('gl-bg-transparent')).toBe(false); // current step
      expect(steps.at(3).classes('gl-bg-transparent')).toBe(true);

      expect(findStepCheckmarks()).toHaveLength(2);
    });
  });

  describe('provides properties to child components', () => {
    it('exposes a writable "approach" property, defaults to quick setup', async () => {
      const provided = wrapper.vm.$options.provide.call(wrapper.vm);

      expect(wrapper.vm.approach).toBe(APPROACH_QUICK);
      expect(provided.wizard.approach).toBe(APPROACH_QUICK);

      wrapper.vm.approach = APPROACH_ADVANCED;
      await nextTick();

      expect(wrapper.vm.approach).toBe(APPROACH_ADVANCED);
      expect(provided.wizard.approach).toBe(APPROACH_ADVANCED);
    });
  });

  describe('quick setup (default) steps', () => {
    describe.each`
      route             | previousButtonText   | previousButtonRoute | nextButtonText           | nextButtonRoute
      ${ROUTE_APPROACH} | ${null}              | ${null}             | ${'Start quick setup'}   | ${ROUTE_REVIEW}
      ${ROUTE_REVIEW}   | ${'Select approach'} | ${ROUTE_APPROACH}   | ${'Apply configuration'} | ${ROUTE_CONFIRMATION}
    `(
      '$route',
      ({ route, previousButtonText, previousButtonRoute, nextButtonText, nextButtonRoute }) => {
        beforeEach(async () => {
          await createComponent({ initialRoute: route, approach: APPROACH_QUICK });
        });

        it(`shows ${previousButtonText || 'no'} previous button`, () => {
          if (previousButtonText === null) {
            expect(findBackButton().exists()).toBe(false);
          } else {
            expect(findBackButton().text()).toContain(previousButtonText);
            expect(findBackButton().props('to')).toEqual({ name: previousButtonRoute });
          }
        });

        it(`shows ${nextButtonText || 'no'} next button`, async () => {
          if (nextButtonText === null) {
            expect(findNextButton().exists()).toBe(false);
          } else {
            expect(findNextButton().text()).toContain(nextButtonText);

            findNextButton().vm.$emit('click');
            await waitForPromises();

            expect(wrapper.vm.$route.name).toBe(nextButtonRoute);
          }
        });
      },
    );
  });

  describe('advanced setup steps', () => {
    describe.each`
      route             | previousButtonText   | previousButtonRoute | nextButtonText            | nextButtonRoute
      ${ROUTE_APPROACH} | ${null}              | ${null}             | ${'Start advanced setup'} | ${ROUTE_ITEMS}
      ${ROUTE_ITEMS}    | ${'Select approach'} | ${ROUTE_APPROACH}   | ${'Select scanners'}      | ${ROUTE_SCANNERS}
      ${ROUTE_SCANNERS} | ${'Select projects'} | ${ROUTE_ITEMS}      | ${'Review configuration'} | ${ROUTE_REVIEW}
      ${ROUTE_REVIEW}   | ${'Select scanners'} | ${ROUTE_SCANNERS}   | ${'Apply configuration'}  | ${ROUTE_CONFIRMATION}
    `(
      '$route',
      ({ route, previousButtonText, previousButtonRoute, nextButtonText, nextButtonRoute }) => {
        beforeEach(async () => {
          await createComponent({ initialRoute: route, approach: APPROACH_ADVANCED });
        });

        it(`shows ${previousButtonText || 'no'} previous button`, () => {
          if (previousButtonText === null) {
            expect(findBackButton().exists()).toBe(false);
          } else {
            expect(findBackButton().text()).toContain(previousButtonText);
            expect(findBackButton().props('to')).toEqual({ name: previousButtonRoute });
          }
        });

        it(`shows ${nextButtonText || 'no'} next button`, async () => {
          if (nextButtonText === null) {
            expect(findNextButton().exists()).toBe(false);
          } else {
            expect(findNextButton().text()).toContain(nextButtonText);

            findNextButton().vm.$emit('click');
            await waitForPromises();

            expect(wrapper.vm.$route.name).toBe(nextButtonRoute);
          }
        });
      },
    );
  });

  describe('when scanner_wizard_attach_modes is enabled', () => {
    describe('quick setup steps', () => {
      describe.each`
        route             | previousButtonText   | previousButtonRoute | nextButtonText            | nextButtonRoute
        ${ROUTE_APPROACH} | ${null}              | ${null}             | ${'Start quick setup'}    | ${ROUTE_MODE}
        ${ROUTE_MODE}     | ${'Select approach'} | ${ROUTE_APPROACH}   | ${'Review configuration'} | ${ROUTE_REVIEW}
        ${ROUTE_SCANNERS} | ${'Select mode'}     | ${ROUTE_MODE}       | ${'Select mode'}          | ${ROUTE_MODE}
        ${ROUTE_REVIEW}   | ${'Select mode'}     | ${ROUTE_MODE}       | ${'Apply configuration'}  | ${ROUTE_CONFIRMATION}
      `(
        '$route',
        ({ route, previousButtonText, previousButtonRoute, nextButtonText, nextButtonRoute }) => {
          beforeEach(async () => {
            await createComponent({
              initialRoute: route,
              approach: APPROACH_QUICK,
              scannerWizardAttachModes: true,
            });
          });

          it(`shows ${previousButtonText || 'no'} back button`, () => {
            if (previousButtonText === null) {
              expect(findBackButton().exists()).toBe(false);
            } else {
              expect(findBackButton().text()).toContain(previousButtonText);
              expect(findBackButton().props('to')).toEqual({ name: previousButtonRoute });
            }
          });

          it(`shows ${nextButtonText} next button`, async () => {
            expect(findNextButton().text()).toContain(nextButtonText);

            findNextButton().vm.$emit('click');
            await waitForPromises();

            expect(wrapper.vm.$route.name).toBe(nextButtonRoute);
          });
        },
      );
    });

    it('renders the mode step before review', async () => {
      await createComponent({ approach: APPROACH_QUICK, scannerWizardAttachModes: true });

      expect(findSteps()).toHaveLength(5);
      expect(findSteps().at(3).text()).toContain('Select mode');
      expect(findSteps().at(4).text()).toContain('Review configuration');
    });

    it('links the approach, mode and review steps', async () => {
      await createComponent({ approach: APPROACH_QUICK, scannerWizardAttachModes: true });

      expect(wrapper.findAllComponents(GlLink).wrappers.map((link) => link.props('to'))).toEqual([
        { name: ROUTE_APPROACH },
        { name: ROUTE_MODE },
        { name: ROUTE_REVIEW },
      ]);
    });

    it('hides the mode step for advanced setup', async () => {
      await createComponent({ approach: APPROACH_ADVANCED, scannerWizardAttachModes: true });

      expect(findSteps()).toHaveLength(4);
      expect(wrapper.text()).not.toContain('Select mode');
    });

    it.each`
      attachMode          | shortLabel
      ${'SET'}            | ${'All'}
      ${'FILL_SCAN_GAPS'} | ${"Don't scan yet"}
      ${'REPLACE'}        | ${'Replace existing'}
    `(
      'shows "$shortLabel" for $attachMode on the mode step',
      async ({ attachMode, shortLabel }) => {
        await createComponent({
          initialRoute: ROUTE_REVIEW,
          attachMode,
          scannerWizardAttachModes: true,
        });

        expect(findSteps().at(3).text()).toContain(shortLabel);
      },
    );

    it('sets FILL_SCAN_GAPS as the default mode', async () => {
      await createComponent({ initialRoute: ROUTE_REVIEW, scannerWizardAttachModes: true });

      expect(findSteps().at(3).text()).toContain("Don't scan yet");
    });

    it('passes the selected mode to each attach call', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        areAllItemsSelected: true,
        selectedProfiles: [sastProfile, secretProfile1],
        attachMode: 'REPLACE',
        scannerWizardAttachModes: true,
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledTimes(2);
      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({
          securityScanProfileId: sastProfile.id,
          mode: 'REPLACE',
        }),
      });
      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({
          securityScanProfileId: secretProfile1.id,
          mode: 'REPLACE',
        }),
      });
    });

    it('passes no mode for advanced setup', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        approach: APPROACH_ADVANCED,
        selectedItems: [{ id: 'gid://gitlab/Project/9' }],
        selectedProfiles: [sastProfile],
        scannerWizardAttachModes: true,
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler.mock.calls[0][0].input).not.toHaveProperty('mode');
    });

    it('passes the selected mode to the apply event', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        areAllItemsSelected: true,
        selectedProfiles: [sastProfile],
        scannerWizardAttachModes: true,
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledWith(
        'apply_enable_scanners_wizard',
        { label: 'quick', property: 'FILL_SCAN_GAPS' },
        undefined,
      );
    });
  });

  describe('loading state', () => {
    it('shows a skeleton in the wizard body while available scanners are loading', async () => {
      await createComponent({
        availableScannersHandler: jest.fn().mockReturnValue(new Promise(() => {})),
      });

      expect(findLoadingSkeleton().exists()).toBe(true);
      expect(findSkeletonLoaders().length).toBeGreaterThan(0);
    });

    it('hides the skeleton once available scanners have loaded', async () => {
      await createComponent();
      await waitForPromises();

      expect(findLoadingSkeleton().exists()).toBe(false);
    });

    it('shows the next button loading until scanners load', async () => {
      await createComponent();

      expect(findNextButton().props('loading')).toBe(true);

      await waitForPromises();

      expect(findNextButton().props('loading')).toBe(false);
    });

    it('does not render the skeleton on the confirmation route', async () => {
      await createComponent({ initialRoute: ROUTE_CONFIRMATION });

      expect(findLoadingSkeleton().exists()).toBe(false);
    });
  });

  describe('confirmation route', () => {
    it('renders only the router-view (no stepper, no footer buttons)', async () => {
      await createComponent({ initialRoute: ROUTE_CONFIRMATION });

      expect(findRouterView().exists()).toBe(true);
      expect(findSteps()).toHaveLength(0);
      expect(findButtons()).toHaveLength(0);
      expect(findExitModal().exists()).toBe(false);
    });

    it('keeps the confirmation route', async () => {
      await createComponent({ initialRoute: ROUTE_CONFIRMATION });
      await waitForPromises();

      expect(router.currentRoute.name).toBe(ROUTE_CONFIRMATION);
    });
  });

  describe('route outside the step list', () => {
    it.each`
      scenario                                  | approach             | scannerWizardAttachModes
      ${'the flag is on and setup is advanced'} | ${APPROACH_ADVANCED} | ${true}
      ${'the flag is off'}                      | ${APPROACH_QUICK}    | ${false}
    `(
      'returns to the approach step from the mode route when $scenario',
      async ({ approach, scannerWizardAttachModes }) => {
        await createComponent({ initialRoute: ROUTE_MODE, approach, scannerWizardAttachModes });
        await waitForPromises();

        expect(router.currentRoute.name).toBe(ROUTE_APPROACH);
      },
    );
  });

  describe('exit confirmation modal', () => {
    const triggerLeave = (to = { fullPath: '/' }) => {
      const next = jest.fn();
      EnableScannersWizard.beforeRouteLeave.call(wrapper.vm, to, {}, next);
      return next;
    };

    it('renders the modal with the expected title, body, and actions', async () => {
      await createComponent({ initialRoute: ROUTE_ITEMS, approach: APPROACH_ADVANCED });
      const modal = findExitModal();

      expect(modal.props('title')).toBe('Exit scanner setup?');
      expect(modal.text()).toContain(
        "Your progress won't be saved. You'll need to start over if you return.",
      );
      expect(modal.props('actionPrimary')).toMatchObject({
        text: 'Exit setup',
        attributes: { variant: 'confirm' },
      });
      expect(modal.props('actionCancel')).toMatchObject({ text: 'Continue setup' });
    });

    it('starts hidden', async () => {
      await createComponent({ initialRoute: ROUTE_ITEMS, approach: APPROACH_ADVANCED });

      expect(findExitModal().props('visible')).toBe(false);
    });

    describe('when the wizard has no unsaved changes', () => {
      it.each`
        scenario                   | initialRoute          | approach
        ${'default approach step'} | ${ROUTE_APPROACH}     | ${APPROACH_QUICK}
        ${'confirmation route'}    | ${ROUTE_CONFIRMATION} | ${APPROACH_QUICK}
      `(
        'allows navigation without showing the modal from $scenario',
        async ({ initialRoute, approach }) => {
          await createComponent({ initialRoute, approach });

          const next = triggerLeave();
          await nextTick();

          expect(next).toHaveBeenCalledWith();
        },
      );
    });

    describe('when the wizard has unsaved changes', () => {
      beforeEach(async () => {
        await createComponent({ initialRoute: ROUTE_ITEMS, approach: APPROACH_ADVANCED });
      });

      it('opens the modal and blocks navigation when the user tries to leave', async () => {
        const next = triggerLeave();
        await nextTick();

        expect(next).toHaveBeenCalledWith(false);
        expect(findExitModal().props('visible')).toBe(true);
      });

      it('opens the modal when the approach has been changed from the default on the approach step', async () => {
        await createComponent({ initialRoute: ROUTE_APPROACH, approach: APPROACH_ADVANCED });

        const next = triggerLeave();
        await nextTick();

        expect(next).toHaveBeenCalledWith(false);
        expect(findExitModal().props('visible')).toBe(true);
      });

      it('navigates to the requested destination when confirming exit', async () => {
        triggerLeave({ fullPath: '/' });
        await nextTick();

        const pushSpy = jest.spyOn(router, 'push').mockResolvedValue();
        findExitModal().vm.$emit('primary');

        expect(pushSpy).toHaveBeenCalledWith('/');
      });

      it('preserves a non-default destination when confirming exit', async () => {
        triggerLeave({ fullPath: '/scanners/sast' });
        await nextTick();

        const pushSpy = jest.spyOn(router, 'push').mockResolvedValue();
        findExitModal().vm.$emit('primary');

        expect(pushSpy).toHaveBeenCalledWith('/scanners/sast');
      });

      it('hides the modal and stays on the current route when continuing setup', async () => {
        triggerLeave();
        await nextTick();
        expect(findExitModal().props('visible')).toBe(true);

        findExitModal().vm.$emit('canceled');
        await nextTick();

        expect(findExitModal().props('visible')).toBe(false);
        expect(router.currentRoute.name).toBe(ROUTE_ITEMS);
      });

      it('clears the pending destination when dismissed via backdrop or Escape', async () => {
        triggerLeave({ fullPath: '/stale-destination' });
        await nextTick();
        expect(findExitModal().props('visible')).toBe(true);

        findExitModal().vm.$emit('hidden');
        await nextTick();

        expect(findExitModal().props('visible')).toBe(false);
        expect(router.currentRoute.name).toBe(ROUTE_ITEMS);

        // A subsequent confirm should fall back to '/', not the stale destination
        const pushSpy = jest.spyOn(router, 'push').mockResolvedValue();
        findExitModal().vm.$emit('primary');

        expect(pushSpy).toHaveBeenCalledWith('/');
      });

      it('allows the second navigation attempt once exit has been confirmed', async () => {
        const blockedNext = triggerLeave();
        expect(blockedNext).toHaveBeenCalledWith(false);

        jest.spyOn(router, 'push').mockResolvedValue();
        findExitModal().vm.$emit('primary');
        await nextTick();

        const followUpNext = triggerLeave();
        expect(followUpNext).toHaveBeenCalledWith();
      });
    });
  });

  describe('beforeunload handling', () => {
    const findConfirmDialog = () => wrapper.findComponent(ConfirmUnsavedChangesDialog);

    it.each`
      scenario                          | initialRoute          | approach             | expected
      ${'on the default approach step'} | ${ROUTE_APPROACH}     | ${APPROACH_QUICK}    | ${false}
      ${'with a non-default approach'}  | ${ROUTE_APPROACH}     | ${APPROACH_ADVANCED} | ${true}
      ${'past the approach step'}       | ${ROUTE_ITEMS}        | ${APPROACH_ADVANCED} | ${true}
      ${'on the confirmation route'}    | ${ROUTE_CONFIRMATION} | ${APPROACH_QUICK}    | ${false}
    `(
      'passes hasUnsavedChanges=$expected to the confirm-unsaved-changes dialog $scenario',
      async ({ initialRoute, approach, expected }) => {
        await createComponent({ initialRoute, approach });

        expect(findConfirmDialog().props('hasUnsavedChanges')).toBe(expected);
      },
    );
  });

  describe('available scanners', () => {
    it('fetches available security scan profiles for the group', async () => {
      await createComponent();
      await waitForPromises();

      expect(availableScannersHandler).toHaveBeenCalledWith(
        expect.objectContaining({ fullPath: GROUP_FULL_PATH }),
      );
    });

    it('groups available scanners by scanType in profilesByScanType', async () => {
      await createComponent();
      await waitForPromises();

      expect(wrapper.vm.profilesByScanType).toEqual({
        SAST: [sastProfile],
        SECRET_DETECTION: [secretProfile1, secretProfile2],
      });
    });

    it('lists each distinct scan type in allScanTypes', async () => {
      await createComponent();
      await waitForPromises();

      expect(wrapper.vm.allScanTypes).toEqual(['SAST', 'SECRET_DETECTION']);
    });

    it('excludes scanners with an unsupported scan type', async () => {
      await createComponent({
        availableScannersHandler: jest.fn().mockResolvedValue({
          data: {
            group: {
              id: GROUP_GID,
              name: 'group',
              userPermissions: mockGroupUserPermissions,
              availableSecurityScanProfiles: [
                sastProfile,
                { ...sastProfile, scanType: 'UNSUPPORTED_SCAN_TYPE' },
              ],
              __typename: 'Group',
            },
          },
        }),
      });
      await waitForPromises();

      expect(wrapper.vm.allScanTypes).toEqual(['SAST']);
    });

    describe('when the group offers SkillGuard', () => {
      beforeEach(async () => {
        await createComponent({
          availableScannersHandler: jest.fn().mockResolvedValue({
            data: {
              group: {
                id: GROUP_GID,
                name: 'group',
                userPermissions: mockGroupUserPermissions,
                availableSecurityScanProfiles: [sastProfile, skillguardProfile],
                __typename: 'Group',
              },
            },
          }),
        });
        await waitForPromises();
      });

      it('includes SkillGuard', () => {
        expect(wrapper.vm.allScanTypes).toEqual(['SAST', 'SKILLGUARD']);
      });

      it('attaches the SkillGuard profile with quick setup', async () => {
        await router.push({ name: ROUTE_REVIEW });
        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(attachHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({
            securityScanProfileId: 'gid://gitlab/Security::ScanProfile/99',
          }),
        });
      });
    });
  });

  describe('step count badges', () => {
    it('shows the selected item count on the Select projects step once completed', async () => {
      await createComponent({
        approach: APPROACH_ADVANCED,
        initialRoute: ROUTE_REVIEW,
        selectedItems: [{ id: 1 }, { id: 2 }],
      });

      expect(findSteps().at(1).text()).toContain('2');
    });

    it('shows "All" on the Select projects step when all items are selected', async () => {
      await createComponent({
        approach: APPROACH_QUICK,
        initialRoute: ROUTE_REVIEW,
        areAllItemsSelected: true,
      });

      expect(findSteps().at(1).text()).toContain('All');
    });

    it('shows the selected scanner count on the Select scanners step once completed', async () => {
      await createComponent({
        approach: APPROACH_ADVANCED,
        initialRoute: ROUTE_REVIEW,
        selectedProfiles: [sastProfile, secretProfile1],
      });

      expect(findSteps().at(2).text()).toContain('2');
    });
  });

  describe('attach mode project counts', () => {
    const buildAttachModeProjectCounts = ({ securityPostureCounters, analyzerStatuses }) => ({
      SET: securityPostureCounters.total,
      FILL_SCAN_GAPS: analyzerStatuses[0]?.notConfigured,
    });

    it('fetch no counters without a count builder', async () => {
      await createComponent({
        scannerWizardAttachModes: true,
        wizardProps: { ...scannerWizard, buildAttachModeProjectCounts: null },
        stubs: { 'router-view': countsRouterViewStub },
      });
      await waitForPromises();

      expect(postureCountersHandler).not.toHaveBeenCalled();
      expect(analyzerStatusesHandler).not.toHaveBeenCalled();
      expect(findInjectedCounts().text()).toBe('{}');
    });

    it('fetch no counters without a mode step', async () => {
      await createComponent({
        approach: APPROACH_ADVANCED,
        scannerWizardAttachModes: true,
        wizardProps: { ...scannerWizard, buildAttachModeProjectCounts },
      });
      await waitForPromises();

      expect(postureCountersHandler).not.toHaveBeenCalled();
      expect(analyzerStatusesHandler).not.toHaveBeenCalled();
    });

    it('fetch no analyzer statuses without Fill gaps', async () => {
      await createComponent({
        scannerWizardAttachModes: true,
        wizardProps: {
          ...scannerWizard,
          buildAttachModeProjectCounts,
          attachModeOptions: scannerWizard.attachModeOptions.filter(
            ({ value }) => value !== 'FILL_SCAN_GAPS',
          ),
        },
      });
      await waitForPromises();

      expect(postureCountersHandler).toHaveBeenCalled();
      expect(analyzerStatusesHandler).not.toHaveBeenCalled();
    });

    it('pass counts built from the counters', async () => {
      await createComponent({
        scannerWizardAttachModes: true,
        wizardProps: { ...scannerWizard, buildAttachModeProjectCounts },
        stubs: { 'router-view': countsRouterViewStub },
      });
      await waitForPromises();

      expect(postureCountersHandler).toHaveBeenCalledWith({ fullPath: GROUP_FULL_PATH });
      expect(analyzerStatusesHandler).toHaveBeenCalledWith({ fullPath: GROUP_FULL_PATH });
      expect(findInjectedCounts().text()).toBe('{"SET":10,"FILL_SCAN_GAPS":3}');
    });
  });

  describe('project selection', () => {
    const itemA = { id: 'gid://gitlab/Project/1', fullPath: 'group/project-a' };
    const itemB = { id: 'gid://gitlab/Project/2', fullPath: 'group/project-b' };
    const itemC = { id: 'gid://gitlab/Project/3', fullPath: 'group/project-c' };

    it('adds an item to selectedItems when toggled on', () => {
      wrapper.vm.toggleItem(itemA, true);

      expect(wrapper.vm.selectedItems).toEqual([itemA]);
    });

    it('removes an item from selectedItems when toggled off', async () => {
      await createComponent({ selectedItems: [itemA, itemB] });

      wrapper.vm.toggleItem(itemA, false);

      expect(wrapper.vm.selectedItems).toEqual([itemB]);
    });

    it('adds the visible items when toggleVisibleItems is called with selected=true', () => {
      wrapper.vm.toggleVisibleItems(true, [itemA, itemB]);

      expect(wrapper.vm.selectedItems).toEqual([itemA, itemB]);
    });

    it('removes the visible items when toggleVisibleItems is called with selected=false', async () => {
      await createComponent({ selectedItems: [itemA, itemB, itemC] });

      wrapper.vm.toggleVisibleItems(false, [itemA, itemB]);

      expect(wrapper.vm.selectedItems).toEqual([itemC]);
    });

    it('caps the selection at 100 items when selecting visible items', () => {
      const manyItems = Array.from({ length: 150 }, (_, i) => ({
        id: `gid://gitlab/Project/${i}`,
        fullPath: `group/project-${i}`,
      }));

      wrapper.vm.toggleVisibleItems(true, manyItems);

      expect(wrapper.vm.selectedItems).toHaveLength(100);
    });
  });

  describe('scanner selection', () => {
    beforeEach(async () => {
      await createComponent({ approach: APPROACH_ADVANCED });
      await waitForPromises();
    });

    it('defaults to the first profile for a scan type', () => {
      expect(wrapper.vm.activeProfileForScanType('SECRET_DETECTION')).toEqual(secretProfile1);
    });

    it('returns the currently selected profile for a scan type when one is selected', async () => {
      await createComponent({ selectedProfiles: [secretProfile2] });
      await waitForPromises();

      expect(wrapper.vm.activeProfileForScanType('SECRET_DETECTION')).toEqual(secretProfile2);
    });

    it('replaces the active profile for a scan type when selectScannerProfile is called', async () => {
      await createComponent({ selectedProfiles: [secretProfile1] });
      await waitForPromises();

      wrapper.vm.selectScannerProfile('SECRET_DETECTION', secretProfile2);

      expect(wrapper.vm.activeProfileForScanType('SECRET_DETECTION')).toEqual(secretProfile2);
    });

    it('adds the default profile for a scan type when toggleScanner is called with checked=true', () => {
      wrapper.vm.toggleScanner('SAST', true);

      expect(wrapper.vm.selectedProfiles).toEqual([sastProfile]);
    });

    it('adds the recommended profile on toggleScanner', async () => {
      await createComponent({
        approach: APPROACH_ADVANCED,
        availableScannersHandler: jest.fn().mockResolvedValue({
          data: {
            group: {
              id: GROUP_GID,
              name: 'group',
              userPermissions: mockGroupUserPermissions,
              availableSecurityScanProfiles: [secretProfile2, secretProfile1],
              __typename: 'Group',
            },
          },
        }),
      });
      await waitForPromises();

      wrapper.vm.toggleScanner('SECRET_DETECTION', true);

      expect(wrapper.vm.selectedProfiles).toEqual([secretProfile1]);
    });

    it('removes all profiles for a scan type when toggleScanner is called with checked=false', async () => {
      await createComponent({ approach: APPROACH_ADVANCED });
      await waitForPromises();

      wrapper.vm.toggleScanner('SAST', true);

      wrapper.vm.toggleScanner('SAST', false);

      expect(wrapper.vm.selectedProfiles).toEqual([]);
    });

    it('selects the default profile for every scan type when toggleAllScanners is called with checked=true', () => {
      wrapper.vm.toggleAllScanners(true);

      expect(wrapper.vm.selectedProfiles).toEqual([sastProfile, secretProfile1]);
    });

    it('clears all selected scanners when toggleAllScanners is called with checked=false', async () => {
      await createComponent({ selectedProfiles: [sastProfile, secretProfile1] });
      await waitForPromises();

      wrapper.vm.toggleAllScanners(false);

      expect(wrapper.vm.selectedProfiles).toEqual([]);
    });
  });

  describe('pre-population from route query params', () => {
    it('pre-selects the scanner and all items when a scanner query param is present', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        initialRouteQuery: { scanner: 'SECRET_DETECTION' },
      });
      await waitForPromises();

      const steps = findSteps();
      expect(steps.at(1).text()).toContain('All');
      expect(steps.at(2).text()).toContain('1');
    });

    it('applies quick defaults for an unknown scanner', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        initialRouteQuery: { scanner: 'UNKNOWN' },
      });
      await waitForPromises();

      expect(wrapper.vm.selectedProfiles).toEqual([sastProfile, secretProfile1]);
      expect(wrapper.vm.areAllItemsSelected).toBe(true);
    });

    it('keeps a preselected scanner on a back-then-Next', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        initialRouteQuery: { scanner: 'SECRET_DETECTION' },
      });
      await waitForPromises();

      await router.push({ name: ROUTE_APPROACH });
      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(wrapper.vm.selectedProfiles).toEqual([secretProfile1]);
      expect(wrapper.vm.areAllItemsSelected).toBe(true);
    });
  });

  describe('changing the approach', () => {
    const project = { id: 'gid://gitlab/Project/9', __typename: 'Project' };

    it('applies quick defaults before a jump to review', async () => {
      await createComponent({
        approach: APPROACH_ADVANCED,
        selectedItems: [project],
        selectedProfiles: [sastProfile],
      });
      await waitForPromises();

      wrapper.vm.approach = APPROACH_QUICK;
      await nextTick();
      await router.push({ name: ROUTE_REVIEW });
      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledTimes(2);
      [sastProfile, secretProfile1].forEach(({ id }) => {
        expect(attachHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({
            securityScanProfileId: id,
            groupIds: [GROUP_GID],
            projectIds: [],
          }),
        });
      });
    });

    it('applies quick defaults on a first-load jump', async () => {
      await createComponent();
      await waitForPromises();

      await router.push({ name: ROUTE_REVIEW });
      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledTimes(2);
      [sastProfile, secretProfile1].forEach(({ id }) => {
        expect(attachHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({
            securityScanProfileId: id,
            groupIds: [GROUP_GID],
            projectIds: [],
          }),
        });
      });
    });

    it('keeps the selection on a scanner list refetch', async () => {
      await createComponent();
      await waitForPromises();
      wrapper.vm.toggleScanner('SAST', false);

      availableScannersHandler.mockResolvedValue({
        data: {
          group: {
            id: GROUP_GID,
            name: 'group',
            userPermissions: mockGroupUserPermissions,
            availableSecurityScanProfiles: [{ ...sastProfile, projectCount: 5 }, secretProfile1],
            __typename: 'Group',
          },
        },
      });
      await wrapper.vm.$apollo.queries.availableScanners.refetch();
      await waitForPromises();

      expect(wrapper.vm.selectedProfiles).toEqual([secretProfile1]);
    });
  });

  describe('review step', () => {
    it('calls onSubmit when the submit button is clicked', async () => {
      const onSubmit = jest
        .spyOn(EnableScannersWizard.methods, 'onSubmit')
        .mockImplementation(() => {});
      await createComponent({ initialRoute: ROUTE_REVIEW });

      findNextButton().vm.$emit('click');

      expect(onSubmit).toHaveBeenCalled();
    });
  });

  describe('onSubmit', () => {
    it('attaches each selected profile via the attach mutation', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        selectedProfiles: [sastProfile, secretProfile1],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledTimes(2);
      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({ securityScanProfileId: sastProfile.id }),
      });
      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({ securityScanProfileId: secretProfile1.id }),
      });
    });

    it('sends the selected project IDs as projectIds for advanced setup', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        approach: APPROACH_ADVANCED,
        areAllItemsSelected: false,
        selectedItems: [{ id: 'gid://gitlab/Project/9' }],
        selectedProfiles: [sastProfile],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({
          projectIds: ['gid://gitlab/Project/9'],
          groupIds: [],
        }),
      });
    });

    it('splits selected subgroups and projects into groupIds and projectIds', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        approach: APPROACH_ADVANCED,
        areAllItemsSelected: false,
        selectedItems: [
          { id: 'gid://gitlab/Project/9', __typename: 'Project' },
          { id: 'gid://gitlab/Group/5', __typename: 'Group' },
        ],
        selectedProfiles: [sastProfile],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({
          projectIds: ['gid://gitlab/Project/9'],
          groupIds: ['gid://gitlab/Group/5'],
        }),
      });
    });

    it('sends the root group ID as groupIds for quick setup', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        areAllItemsSelected: true,
        selectedProfiles: [sastProfile],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler).toHaveBeenCalledWith({
        input: expect.objectContaining({
          groupIds: [GROUP_GID],
          projectIds: [],
        }),
      });
    });

    it('passes no mode for quick setup with the flag off', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        areAllItemsSelected: true,
        selectedProfiles: [sastProfile],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(attachHandler.mock.calls[0][0].input).not.toHaveProperty('mode');
    });

    it('navigates to the confirmation route when there are no errors', async () => {
      await createComponent({
        initialRoute: ROUTE_REVIEW,
        selectedProfiles: [sastProfile],
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(wrapper.vm.$route.name).toBe(ROUTE_CONFIRMATION);
    });

    describe('on error', () => {
      it('does not navigate to confirmation when there are submit errors', async () => {
        await createComponent({
          initialRoute: ROUTE_REVIEW,
          selectedProfiles: [sastProfile],
          attachHandler: attachHandlerWithErrors(['Something went wrong']),
        });

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(wrapper.vm.$route.name).toBe(ROUTE_REVIEW);
      });

      it('collects and displays errors from all mutation responses', async () => {
        const attachHandlerWithMultipleErrors = jest
          .fn()
          .mockResolvedValueOnce({
            data: {
              securityScanProfileAttach: {
                __typename: 'SecurityScanProfileAttachPayload',
                clientMutationId: '1',
                errors: ['First profile failed'],
              },
            },
          })
          .mockResolvedValueOnce({
            data: {
              securityScanProfileAttach: {
                __typename: 'SecurityScanProfileAttachPayload',
                clientMutationId: '1',
                errors: ['Second profile failed'],
              },
            },
          });
        await createComponent({
          initialRoute: ROUTE_REVIEW,
          selectedProfiles: [sastProfile, secretProfile1],
          attachHandler: attachHandlerWithMultipleErrors,
        });

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(findAlert().exists()).toBe(true);
        expect(findAlert().text()).toContain('First profile failed');
        expect(findAlert().text()).toContain('Second profile failed');
      });
    });
  });

  describe('internal events tracking', () => {
    describe('view_enable_scanners_wizard_step', () => {
      it.each`
        route                 | label
        ${ROUTE_APPROACH}     | ${'approach'}
        ${ROUTE_ITEMS}        | ${'items'}
        ${ROUTE_SCANNERS}     | ${'scanners'}
        ${ROUTE_MODE}         | ${'mode'}
        ${ROUTE_REVIEW}       | ${'review'}
        ${ROUTE_CONFIRMATION} | ${'confirmation'}
      `('tracks $label when the wizard mounts on $route', async ({ route, label }) => {
        const { trackEventSpy } = bindInternalEventDocument(document.body);
        await createComponent({ initialRoute: route, scannerWizardAttachModes: true });

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_enable_scanners_wizard_step',
          { label },
          undefined,
        );
      });

      it('tracks each step when the route changes', async () => {
        await createComponent({ initialRoute: ROUTE_APPROACH, approach: APPROACH_ADVANCED });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        await router.push({ name: ROUTE_ITEMS });

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_enable_scanners_wizard_step',
          { label: 'items' },
          undefined,
        );
      });
    });

    describe('start_enable_scanners_wizard', () => {
      it.each`
        approach             | label
        ${APPROACH_QUICK}    | ${'quick'}
        ${APPROACH_ADVANCED} | ${'advanced'}
      `('tracks $label when advancing from the approach step', async ({ approach, label }) => {
        await createComponent({ initialRoute: ROUTE_APPROACH, approach });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'start_enable_scanners_wizard',
          { label },
          undefined,
        );
      });

      it('does not emit per-scanner select events when quick setup auto-selects scanners', async () => {
        await createComponent({ initialRoute: ROUTE_APPROACH, approach: APPROACH_QUICK });
        await waitForPromises();
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(trackEventSpy).not.toHaveBeenCalledWith(
          'select_enable_scanners_wizard_scanner',
          expect.anything(),
          undefined,
        );
      });
    });

    describe('select_enable_scanners_wizard_item / deselect_enable_scanners_wizard_item', () => {
      const itemA = { id: 'gid://gitlab/Project/1', fullPath: 'group/project-a' };
      const itemB = { id: 'gid://gitlab/Project/2', fullPath: 'group/project-b' };

      it('tracks when toggleItem selects an item', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleItem(itemA, true);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'select_enable_scanners_wizard_item',
          {},
          undefined,
        );
      });

      it('tracks when toggleItem deselects an item', async () => {
        await createComponent({ selectedItems: [itemA] });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleItem(itemA, false);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'deselect_enable_scanners_wizard_item',
          {},
          undefined,
        );
      });

      it('tracks a single select event when toggleVisibleItems selects all visible', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleVisibleItems(true, [itemA, itemB]);

        const itemSelectCalls = trackEventSpy.mock.calls.filter(
          ([eventName]) => eventName === 'select_enable_scanners_wizard_item',
        );
        expect(itemSelectCalls).toHaveLength(1);
        expect(itemSelectCalls[0]).toEqual(['select_enable_scanners_wizard_item', {}, undefined]);
      });

      it('tracks a single deselect event when toggleVisibleItems deselects all visible', async () => {
        await createComponent({ selectedItems: [itemA, itemB] });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleVisibleItems(false, [itemA, itemB]);

        const itemDeselectCalls = trackEventSpy.mock.calls.filter(
          ([eventName]) => eventName === 'deselect_enable_scanners_wizard_item',
        );
        expect(itemDeselectCalls).toHaveLength(1);
        expect(itemDeselectCalls[0]).toEqual([
          'deselect_enable_scanners_wizard_item',
          {},
          undefined,
        ]);
      });
    });

    describe('select_enable_scanners_wizard_scanner / deselect_enable_scanners_wizard_scanner', () => {
      beforeEach(async () => {
        await createComponent({ approach: APPROACH_ADVANCED });
        await waitForPromises();
      });

      it('tracks the scan type when toggleScanner selects a scanner', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleScanner('SAST', true);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'select_enable_scanners_wizard_scanner',
          { label: 'SAST' },
          undefined,
        );
      });

      it('tracks the scan type when toggleScanner deselects a scanner', async () => {
        await createComponent({ selectedProfiles: [sastProfile] });
        await waitForPromises();
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleScanner('SAST', false);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'deselect_enable_scanners_wizard_scanner',
          { label: 'SAST' },
          undefined,
        );
      });

      it('tracks each newly-selected scan type when toggleAllScanners selects all', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleAllScanners(true);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'select_enable_scanners_wizard_scanner',
          { label: 'SAST' },
          undefined,
        );
        expect(trackEventSpy).toHaveBeenCalledWith(
          'select_enable_scanners_wizard_scanner',
          { label: 'SECRET_DETECTION' },
          undefined,
        );
      });

      it('tracks each previously-selected scan type when toggleAllScanners deselects all', async () => {
        await createComponent({ selectedProfiles: [sastProfile, secretProfile1] });
        await waitForPromises();
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.vm.toggleAllScanners(false);

        expect(trackEventSpy).toHaveBeenCalledWith(
          'deselect_enable_scanners_wizard_scanner',
          { label: 'SAST' },
          undefined,
        );
        expect(trackEventSpy).toHaveBeenCalledWith(
          'deselect_enable_scanners_wizard_scanner',
          { label: 'SECRET_DETECTION' },
          undefined,
        );
      });
    });

    describe('apply_enable_scanners_wizard', () => {
      it.each`
        approach             | label
        ${APPROACH_QUICK}    | ${'quick'}
        ${APPROACH_ADVANCED} | ${'advanced'}
      `(
        'tracks the chosen approach ($label) when the configuration is submitted',
        async ({ approach, label }) => {
          await createComponent({
            initialRoute: ROUTE_REVIEW,
            approach,
            selectedProfiles: [sastProfile],
            areAllItemsSelected: approach === APPROACH_QUICK,
          });
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

          findNextButton().vm.$emit('click');
          await waitForPromises();

          expect(trackEventSpy).toHaveBeenCalledWith(
            'apply_enable_scanners_wizard',
            { label },
            undefined,
          );
        },
      );
    });

    describe('abandon_enable_scanners_wizard', () => {
      it('tracks the step the user abandoned from when exit is confirmed', async () => {
        await createComponent({ initialRoute: ROUTE_ITEMS, approach: APPROACH_ADVANCED });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
        jest.spyOn(router, 'push').mockResolvedValue();

        EnableScannersWizard.beforeRouteLeave.call(wrapper.vm, { fullPath: '/' }, {}, jest.fn());
        await nextTick();
        findExitModal().vm.$emit('primary');

        expect(trackEventSpy).toHaveBeenCalledWith(
          'abandon_enable_scanners_wizard',
          { label: 'items' },
          undefined,
        );
      });
    });
  });

  describe('when mounted with another wizard', () => {
    const presetRouteNames = {
      approach: 'preset_step_approach',
      items: 'preset_step_items',
      preset: 'preset_step_preset',
      mode: 'preset_step_mode',
      review: 'preset_step_review',
      confirmation: 'preset_step_confirmation',
    };
    const presetWizard = {
      buildSteps: () => [
        {
          route: presetRouteNames.approach,
          label: 'Choose approach',
          props: { title: 'Apply one profile group-wide' },
        },
        {
          route: presetRouteNames.items,
          label: 'Choose projects',
          props: { coverageLabel: 'Preset coverage' },
        },
        { route: presetRouteNames.preset, label: 'Choose preset' },
        { route: presetRouteNames.review, label: 'Review rollout' },
      ],
      profileTypes: ['SAST'],
      trackingEvents: {
        ...scannerWizard.trackingEvents,
        viewStep: 'view_preset_wizard_step',
        applyWizard: 'apply_preset_wizard',
      },
      routes: {
        approach: presetRouteNames.approach,
        mode: presetRouteNames.mode,
        review: presetRouteNames.review,
        confirmation: presetRouteNames.confirmation,
      },
      stepLabels: {
        [presetRouteNames.approach]: 'approach',
        [presetRouteNames.items]: 'items',
        [presetRouteNames.preset]: 'preset',
        [presetRouteNames.review]: 'review',
      },
      attachModeOptions: [
        { value: 'SET', label: 'All projects' },
        { value: 'FILL_PROFILE_GAPS', label: 'Fill gaps', recommended: true },
      ],
    };
    const presetRoutes = [
      presetRouteNames.approach,
      presetRouteNames.items,
      presetRouteNames.preset,
      presetRouteNames.mode,
      presetRouteNames.review,
      presetRouteNames.confirmation,
    ].map((name) => ({
      path: `/${name}`,
      name,
      component: { render: () => null },
    }));

    beforeEach(() => {
      // its event names are made up, so skip the check for a definition file
      InternalEvents.trackEvent.mockImplementation(() => {});
    });

    const createPresetWizard = (options) =>
      createComponent({
        wizardProps: presetWizard,
        wizardRoutes: presetRoutes,
        initialRoute: presetRouteNames.approach,
        ...options,
      });

    it('renders its own steps', async () => {
      await createPresetWizard();

      const steps = findSteps();

      expect(steps).toHaveLength(4);
      expect(steps.at(0).text()).toContain('Choose approach');
      expect(steps.at(1).text()).toContain('Choose projects');
      expect(steps.at(2).text()).toContain('Choose preset');
      expect(steps.at(3).text()).toContain('Review rollout');
    });

    it.each`
      route                        | attribute          | value
      ${presetRouteNames.approach} | ${'title'}         | ${'Apply one profile group-wide'}
      ${presetRouteNames.items}    | ${'coveragelabel'} | ${'Preset coverage'}
    `('passes the $route step its own props', async ({ route, attribute, value }) => {
      await createPresetWizard({ initialRoute: route, approach: APPROACH_ADVANCED });
      await waitForPromises();

      expect(findRouterView().attributes(attribute)).toBe(value);
    });

    it('shows its middle step after projects', async () => {
      await createPresetWizard({
        initialRoute: presetRouteNames.items,
        approach: APPROACH_ADVANCED,
      });

      expect(findNextButton().text()).toContain('Choose preset');

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(wrapper.vm.$route.name).toBe(presetRouteNames.preset);
    });

    it('shows its review step after its preset step', async () => {
      await createPresetWizard({
        initialRoute: presetRouteNames.preset,
        approach: APPROACH_ADVANCED,
      });

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(wrapper.vm.$route.name).toBe(presetRouteNames.review);
    });

    it('emits its own view event on a step change', async () => {
      await createPresetWizard({ approach: APPROACH_ADVANCED });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      await router.push({ name: presetRouteNames.items });

      expect(trackEventSpy).toHaveBeenCalledWith(
        'view_preset_wizard_step',
        { label: 'items' },
        undefined,
      );
    });

    it('applies with its own event and confirmation route', async () => {
      await createPresetWizard({
        initialRoute: presetRouteNames.review,
        areAllItemsSelected: true,
        selectedProfiles: [sastProfile],
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findNextButton().vm.$emit('click');
      await waitForPromises();

      expect(trackEventSpy).toHaveBeenCalledWith(
        'apply_preset_wizard',
        { label: 'quick' },
        undefined,
      );
      expect(wrapper.vm.$route.name).toBe(presetRouteNames.confirmation);
    });

    it('renders its exit modal title', async () => {
      await createPresetWizard({
        wizardProps: { ...presetWizard, exitModalTitle: 'Exit setup?' },
      });

      expect(findExitModal().props('title')).toBe('Exit setup?');
    });

    it('includes profiles of its profile type', async () => {
      await createPresetWizard();
      await waitForPromises();

      expect(wrapper.vm.profilesByScanType).toEqual({ SAST: [sastProfile] });
    });

    describe('with its own mode step', () => {
      const createPresetWizardWithMode = ({ wizardProps, ...options } = {}) =>
        createPresetWizard({
          wizardProps: {
            ...presetWizard,
            buildSteps: () => [
              { route: presetRouteNames.approach, label: 'Choose approach' },
              { route: presetRouteNames.mode, label: 'Choose mode' },
              { route: presetRouteNames.review, label: 'Review rollout' },
            ],
            ...wizardProps,
          },
          approach: APPROACH_QUICK,
          scannerWizardAttachModes: false,
          ...options,
        });

      it('shows its mode step after quick setup starts', async () => {
        await createPresetWizardWithMode();
        await waitForPromises();

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(wrapper.vm.$route.name).toBe(presetRouteNames.mode);
      });

      it('passes its recommended attach mode to the mutation', async () => {
        await createPresetWizardWithMode({
          initialRoute: presetRouteNames.review,
          areAllItemsSelected: true,
          selectedProfiles: [sastProfile],
        });

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(attachHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({ mode: 'FILL_PROFILE_GAPS' }),
        });
      });

      it('passes its first attach mode by default', async () => {
        await createPresetWizardWithMode({
          initialRoute: presetRouteNames.review,
          areAllItemsSelected: true,
          selectedProfiles: [sastProfile],
          wizardProps: {
            attachModeOptions: [
              { value: 'SET', label: 'All projects' },
              { value: 'FILL_PROFILE_GAPS', label: 'Fill gaps' },
            ],
          },
        });

        findNextButton().vm.$emit('click');
        await waitForPromises();

        expect(attachHandler).toHaveBeenCalledWith({
          input: expect.objectContaining({ mode: 'SET' }),
        });
      });
    });
  });
});
