import { GlTabs, GlTab } from '@gitlab/ui';
import { nextTick } from 'vue';
import Api from '~/api';
import { makeMockUserCalloutDismisser } from 'helpers/mock_user_callout_dismisser';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import SecurityConfigurationApp from '~/security_configuration/components/app.vue';
import VulnerabilityArchives from 'ee/security_configuration/components/vulnerability_archives.vue';
import { securityFeaturesMock, provideMock } from 'jest/security_configuration/mock_data';
import { SERVICE_PING_SECURITY_CONFIGURATION_THREAT_MANAGEMENT_VISIT } from '~/tracking/constants';
import {
  TAB_VULNERABILITY_MANAGEMENT_INDEX,
  LICENSE_INFORMATION_SOURCE,
  i18n,
} from '~/security_configuration/constants';
import { REPORT_TYPE_CONTAINER_SCANNING_FOR_REGISTRY } from '~/vue_shared/security_reports/constants';
import FeatureCard from '~/security_configuration/components/feature_card.vue';
import ContainerScanningForRegistryFeatureCard from 'ee_component/security_configuration/components/container_scanning_for_registry_feature_card.vue';
import ProjectSecurityAttributesList from 'ee/security_configuration/security_attributes/components/project_attributes_list.vue';
import LicenseInformationSourceFeatureCard from 'ee/security_configuration/components/license_information_source_feature_card.vue';
import ScanProfileConfiguration from 'ee/security_configuration/components/scan_profiles/scan_profile_configuration.vue';
import AutoRemediationSection from 'ee/security_configuration/components/scan_profiles/auto_remediation_section.vue';
import ImproveScanCoverageButton from 'ee/security_configuration/components/improve_scan_coverage_button.vue';
import { stubComponent } from 'helpers/stub_component';
import vulnerabilityArchivesQuery from 'ee/security_configuration/graphql/vulnerability_archives.query.graphql';
import getProjectSecurityAttributesQuery from 'ee_component/security_configuration/graphql/project_security_attributes.query.graphql';
import projectMergeRequestsEnabledQuery from '~/security_configuration/graphql/project_merge_requests_enabled.query.graphql';

jest.mock('~/api.js');

describe('~/security_configuration/components/app', () => {
  let wrapper;
  let userCalloutDismissSpy;
  let newLabelDismissSpy;
  let NewLabelStub;

  const vulnerabilityArchivesHandler = jest.fn().mockResolvedValue({
    data: {
      project: {
        id: 'gid://gitlab/Project/1',
        vulnerabilityArchives: [],
      },
    },
  });

  const projectSecurityAttributesHandler = jest.fn().mockResolvedValue({
    data: {
      project: {
        id: 'gid://gitlab/Project/1',
        securityAttributes: {
          nodes: [],
        },
      },
    },
  });

  const projectMergeRequestsEnabledHandler = jest.fn().mockResolvedValue({
    data: {
      project: {
        id: 'gid://gitlab/Project/1',
        __typename: 'Project',
        mergeRequestsEnabled: true,
      },
    },
  });

  const createComponent = ({
    props: { shouldShowCallout = true, ...propsData } = {},
    provide = {},
    mountFn = mountExtended,
    stubs,
  } = {}) => {
    userCalloutDismissSpy = jest.fn();
    newLabelDismissSpy = jest.fn();
    NewLabelStub = {
      props: ['featureName'],
      methods: { dismiss: newLabelDismissSpy },
      template: '<span data-testid="new-label" />',
    };

    wrapper = mountFn(SecurityConfigurationApp, {
      propsData: {
        augmentedSecurityFeatures: securityFeaturesMock,
        securityTrainingEnabled: true,
        ...propsData,
      },
      provide: {
        ...provideMock,
        vulnerabilityArchiveExportPath: '/some/path',
        userIsProjectAdmin: true,
        ...provide,
      },
      stubs: {
        UserCalloutDismisser: makeMockUserCalloutDismisser({
          dismiss: userCalloutDismissSpy,
          shouldShowCallout,
        }),
        NewLabel: NewLabelStub,
        ...stubs,
      },
      apolloProvider: createMockApollo([
        [vulnerabilityArchivesQuery, vulnerabilityArchivesHandler],
        [getProjectSecurityAttributesQuery, projectSecurityAttributesHandler],
        [projectMergeRequestsEnabledQuery, projectMergeRequestsEnabledHandler],
      ]),
    });
  };

  const findVulnerabilityArchives = () => wrapper.findComponent(VulnerabilityArchives);
  const findTabsComponent = () => wrapper.findComponent(GlTabs);
  const findTabAtIndex = (i) => wrapper.findAllComponents(GlTab).at(i);
  const findFeatureCards = () => wrapper.findAllComponents(FeatureCard);
  const findContainerScanningForRegistry = () =>
    wrapper.findComponent(ContainerScanningForRegistryFeatureCard);
  const findLicenseInformationSource = () =>
    wrapper.findComponent(LicenseInformationSourceFeatureCard);
  const findScanProfileConfiguration = () => wrapper.findComponent(ScanProfileConfiguration);
  const findVulnerabilityManagementTab = () => wrapper.findByTestId('vulnerability-management-tab');
  const findTriageAndRemediationTab = () =>
    wrapper.findComponentByTestId('triage-and-remediation-tab');

  describe('tab change', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders two tabs', () => {
      expect(findTabAtIndex(0).exists()).toBe(true);
      expect(findTabAtIndex(1).exists()).toBe(true);
    });

    it('tracks "users_visiting_security_configuration_threat_management" when threat management tab is selected', () => {
      findTabsComponent().vm.$emit('input', TAB_VULNERABILITY_MANAGEMENT_INDEX);

      expect(Api.trackRedisHllUserEvent).toHaveBeenCalledTimes(1);
      expect(Api.trackRedisHllUserEvent).toHaveBeenCalledWith(
        SERVICE_PING_SECURITY_CONFIGURATION_THREAT_MANAGEMENT_VISIT,
      );
    });

    it("doesn't track the metric when other tab is selected", () => {
      findTabsComponent().vm.$emit('input', 0);

      expect(Api.trackRedisHllUserEvent).not.toHaveBeenCalled();
    });

    describe('internal events', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      it('does not track the triage and remediation tab view when the tab is unavailable', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
        findTabsComponent().vm.$emit('input', TAB_VULNERABILITY_MANAGEMENT_INDEX);

        expect(trackEventSpy).not.toHaveBeenCalled();
      });
    });
  });

  describe('with container scanning for registry', () => {
    beforeEach(() => {
      createComponent({
        props: {
          augmentedSecurityFeatures: [
            {
              type: REPORT_TYPE_CONTAINER_SCANNING_FOR_REGISTRY,
            },
          ],
        },
      });
    });

    it('does not render the feature card component', () => {
      expect(findFeatureCards()).toHaveLength(0);
    });

    it('renders the component', () => {
      expect(findContainerScanningForRegistry().exists()).toBe(true);
      expect(findContainerScanningForRegistry().props('feature')).toEqual({
        type: REPORT_TYPE_CONTAINER_SCANNING_FOR_REGISTRY,
      });
    });
  });

  describe('with license information source', () => {
    beforeEach(() => {
      createComponent({
        props: {
          augmentedSecurityFeatures: [
            {
              type: LICENSE_INFORMATION_SOURCE,
            },
          ],
        },
      });
    });

    it('does not render the feature card component', () => {
      expect(findFeatureCards()).toHaveLength(0);
    });

    it('renders the component', () => {
      expect(findLicenseInformationSource().props('feature')).toEqual({
        type: LICENSE_INFORMATION_SOURCE,
      });
    });
  });

  describe('Auto-remediation section', () => {
    beforeEach(async () => {
      await createComponent({
        provide: {
          refTrackingAvailable: true,
          securityScanProfilesLicensed: true,
          triageAndRemediationAvailable: true,
          glFeatures: { triageAndRemediationProfilesUi: true },
        },
        mountFn: shallowMountExtended,
        stubs: {
          GlTab: stubComponent(GlTab, {
            template: `
              <li>
                <slot name="title"></slot>
                <slot></slot>
              </li>
            `,
          }),
        },
      });

      await waitForPromises();
    });

    it('renders in the triage and remediation tab', () => {
      expect(findTriageAndRemediationTab().findComponent(AutoRemediationSection).exists()).toBe(
        true,
      );
    });

    it('does not render in the vulnerability management tab', () => {
      expect(findVulnerabilityManagementTab().findComponent(AutoRemediationSection).exists()).toBe(
        false,
      );
    });
  });

  describe('Vulnerability archives', () => {
    describe.each`
      available
      ${true}
      ${false}
    `('when archive availability is $available', ({ available }) => {
      beforeEach(async () => {
        await createComponent({
          provide: { vulnerabilityArchivesAvailable: available },
          mountFn: shallowMountExtended,
          stubs: {
            GlTab: stubComponent(GlTab, {
              template: `
              <li>
                <slot name="title"></slot>
                <slot></slot>
              </li>
            `,
            }),
          },
        });

        await waitForPromises();
      });

      it('renders archives according to availability', () => {
        expect(findVulnerabilityArchives().exists()).toBe(available);
      });
    });
  });

  describe('Automated Triage and Remediation tab', () => {
    const tabStub = stubComponent(GlTab, {
      template: `
        <li @click="$emit('click')">
          <slot name="title"></slot>
          <slot></slot>
        </li>
      `,
    });

    describe.each`
      flag     | licensed | result
      ${false} | ${false} | ${false}
      ${false} | ${true}  | ${false}
      ${true}  | ${false} | ${false}
      ${true}  | ${true}  | ${true}
    `('with the flag set to $flag and licensed set to $licensed', ({ flag, licensed, result }) => {
      beforeEach(async () => {
        createComponent({
          provide: {
            securityScanProfilesLicensed: licensed,
            triageAndRemediationAvailable: flag,
          },
          mountFn: shallowMountExtended,
          stubs: { GlTab: tabStub },
        });

        await nextTick();
      });

      it('renders the tab only when enabled and licensed', () => {
        expect(findTriageAndRemediationTab().exists()).toBe(result);
      });
    });

    describe('when the tab is available', () => {
      beforeEach(async () => {
        createComponent({
          provide: {
            securityScanProfilesLicensed: true,
            triageAndRemediationAvailable: true,
          },
          mountFn: shallowMountExtended,
          stubs: { GlTab: tabStub },
        });

        await nextTick();
      });

      it('is selected by the automated-triage-and-remediation query parameter value', () => {
        expect(findTriageAndRemediationTab().text()).toContain('Automated Triage and Remediation');
        expect(findTriageAndRemediationTab().props('queryParamValue')).toBe(
          'automated-triage-and-remediation',
        );
      });

      it('sits between the security testing and vulnerability management tabs', () => {
        expect(
          wrapper.findAllComponents(GlTab).wrappers.map((tab) => tab.attributes('data-testid')),
        ).toEqual([
          'security-testing-tab',
          'triage-and-remediation-tab',
          'vulnerability-management-tab',
          undefined,
        ]);
      });

      it('tracks the threat management visit when the shifted vulnerability management tab is selected', () => {
        findTabsComponent().vm.$emit('input', TAB_VULNERABILITY_MANAGEMENT_INDEX + 1);

        expect(Api.trackRedisHllUserEvent).toHaveBeenCalledWith(
          SERVICE_PING_SECURITY_CONFIGURATION_THREAT_MANAGEMENT_VISIT,
        );
      });

      it('does not track when the triage and remediation tab is selected', () => {
        findTabsComponent().vm.$emit('input', TAB_VULNERABILITY_MANAGEMENT_INDEX);

        expect(Api.trackRedisHllUserEvent).not.toHaveBeenCalled();
      });

      describe('New label', () => {
        it('renders the label in the tab title with the tab callout name', () => {
          expect(wrapper.findComponent(NewLabelStub).props('featureName')).toBe(
            'triage_and_remediation_tab_new_label',
          );
        });

        it('calls dismiss on the label on a tab click', () => {
          findTriageAndRemediationTab().trigger('click');

          expect(newLabelDismissSpy).toHaveBeenCalledTimes(1);
        });

        it('does not call dismiss on another tab click', () => {
          findVulnerabilityManagementTab().trigger('click');

          expect(newLabelDismissSpy).not.toHaveBeenCalled();
        });
      });

      describe('internal events', () => {
        const { bindInternalEventDocument } = useMockInternalEventsTracking();

        it('calls trackEvent on a tab click', () => {
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
          findTriageAndRemediationTab().trigger('click');

          expect(trackEventSpy).toHaveBeenCalledWith(
            'view_triage_and_remediation_tab',
            { label: 'project' },
            undefined,
          );
        });

        it('does not call trackEvent on another tab click', () => {
          const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
          findVulnerabilityManagementTab().trigger('click');

          expect(trackEventSpy).not.toHaveBeenCalled();
        });
      });
    });

    describe('when the page loads on a tab', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      const mountOnTab = ({ tab, available = true }) => {
        setWindowLocation(`?tab=${tab}`);
        createComponent({
          provide: {
            securityScanProfilesLicensed: true,
            triageAndRemediationAvailable: available,
          },
          stubs: { AutoRemediationSection: true, ScanProfileConfiguration: true },
        });
        return bindInternalEventDocument(wrapper.element).trackEventSpy;
      };

      afterEach(() => {
        setWindowLocation('/');
      });

      it('calls dismiss after GlTabs renders the title', async () => {
        mountOnTab({ tab: 'automated-triage-and-remediation' });
        await nextTick();

        expect(newLabelDismissSpy).toHaveBeenCalledTimes(1);
      });

      it('calls trackEvent on the triage tab', async () => {
        const trackEventSpy = mountOnTab({ tab: 'automated-triage-and-remediation' });
        await nextTick();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_triage_and_remediation_tab',
          { label: 'project' },
          undefined,
        );
      });

      it('does not call dismiss or trackEvent on another tab', async () => {
        const trackEventSpy = mountOnTab({ tab: 'vulnerability-management' });
        await nextTick();

        expect(newLabelDismissSpy).not.toHaveBeenCalled();
        expect(trackEventSpy).not.toHaveBeenCalled();
      });

      it('does not call trackEvent for an unavailable tab', async () => {
        const trackEventSpy = mountOnTab({
          tab: 'automated-triage-and-remediation',
          available: false,
        });
        await nextTick();

        expect(trackEventSpy).not.toHaveBeenCalled();
      });
    });
  });

  describe('Security attributes tab', () => {
    describe.each`
      securityAttributes | canReadAttributes | result
      ${false}           | ${false}          | ${false}
      ${false}           | ${true}           | ${false}
      ${true}            | ${false}          | ${false}
      ${true}            | ${true}           | ${true}
    `(
      'with licensed feature set to $securityAttributes, and canManageAttributes set to $canManageAttributes',
      ({ securityAttributes, canReadAttributes, result }) => {
        beforeEach(async () => {
          window.gon = {
            licensed_features: { securityAttributes },
          };

          createComponent({
            provide: { canReadAttributes },
            mountFn: shallowMountExtended,
            stubs: {
              GlTab: stubComponent(GlTab, {
                template: `
              <li>
                <slot name="title"></slot>
                <slot></slot>
              </li>
            `,
              }),
            },
          });

          await nextTick();
        });

        it('renders the tab when correctly licensed', () => {
          expect(wrapper.findComponent(ProjectSecurityAttributesList).exists()).toBe(result);
        });
      },
    );
  });

  describe('scanner profiles section', () => {
    beforeEach(async () => {
      createComponent({
        props: {
          augmentedSecurityFeatures: securityFeaturesMock,
          securityTrainingEnabled: true,
        },
      });
      await nextTick();
    });

    it('renders scanner profile configuration component', () => {
      expect(findScanProfileConfiguration().exists()).toBe(true);
    });

    it('displays scanner profiles section with correct heading', () => {
      const section = wrapper.text();
      expect(section).toContain(i18n.securityProfiles);
    });

    it('displays scanner profiles description', () => {
      const section = wrapper.text();
      expect(section).toContain(i18n.securityProfilesDesc);
    });
  });

  describe('"Improve my coverage" button', () => {
    const findImproveScanCoverageButton = () => wrapper.findComponent(ImproveScanCoverageButton);

    it('does not render it when the user cannot improve coverage with the agent', async () => {
      createComponent();
      await waitForPromises();

      expect(findImproveScanCoverageButton().exists()).toBe(false);
    });

    it('renders it with the project path when the user can improve coverage with the agent', async () => {
      createComponent({ provide: { canImproveScanCoverageWithAgent: true } });
      await waitForPromises();

      expect(findImproveScanCoverageButton().props()).toEqual({
        fullPath: provideMock.projectFullPath,
        isProject: true,
      });
    });
  });
});
