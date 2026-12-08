import { nextTick } from 'vue';
import { GlTab, GlTabs } from '@gitlab/ui';
import { shallowMountExtended, mountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import GroupConfigurationTabs from 'ee/security_configuration/components/group_configuration_tabs.vue';
import BlsaWhatsNewSpotlight from 'ee/vue_shared/components/blsa_whats_new_spotlight.vue';
import GroupScannersOverview from 'ee/security_configuration/components/scan_profiles/group_scanners_overview.vue';
import GroupTriageAndRemediationOverview from 'ee/security_configuration/components/scan_profiles/group_triage_and_remediation_overview.vue';
import ConfigureAttributes from 'ee/security_configuration/components/security_attributes/configure_attributes.vue';
import ScanCoverageRecommendationAlert from 'ee/security_configuration/components/scan_coverage_recommendation_alert.vue';
import ImproveScanCoverageButton from 'ee/security_configuration/components/improve_scan_coverage_button.vue';

describe('GroupConfigurationTabs', () => {
  let wrapper;

  const createComponent = ({ provide = {}, stubs = {} } = {}) => {
    wrapper = shallowMountExtended(GroupConfigurationTabs, {
      stubs: { GlTab, ...stubs },
      provide: {
        canManageAttributes: false,
        canReadScanProfiles: false,
        canAdminRootGroup: false,
        showBlsaSpotlight: false,
        canImproveScanCoverageWithAgent: false,
        groupFullPath: 'my-group/my-subgroup',
        glFeatures: { triageAndRemediationProfilesUi: false },
        ...provide,
      },
    });
  };

  const findPageHeading = () => wrapper.findComponent(PageHeading);
  const findTabs = () => wrapper.findComponent(GlTabs);
  const findAllTabs = () => wrapper.findAllComponents(GlTab);
  const findTriageAndRemediationTab = () =>
    wrapper.findComponentByTestId('triage-and-remediation-tab');
  const findGroupScannersOverview = () => wrapper.findComponent(GroupScannersOverview);
  const findConfigureAttributes = () => wrapper.findComponent(ConfigureAttributes);
  const findScanCoverageRecommendationAlert = () =>
    wrapper.findComponent(ScanCoverageRecommendationAlert);
  const findBlsaSpotlight = () => wrapper.findComponent(BlsaWhatsNewSpotlight);
  const findImproveScanCoverageButton = () => wrapper.findComponent(ImproveScanCoverageButton);

  it('renders the "Security configuration" page heading', () => {
    createComponent();

    expect(findPageHeading().props('heading')).toBe('Security configuration');
  });

  it('renders the scan coverage recommendation alert above the tabs', () => {
    createComponent();

    expect(findScanCoverageRecommendationAlert().exists()).toBe(true);
  });

  describe('"Improve my coverage" button', () => {
    it('does not render it when the user cannot improve coverage with the agent', () => {
      createComponent({ stubs: { PageHeading } });

      expect(findImproveScanCoverageButton().exists()).toBe(false);
    });

    it('renders it in the page heading with the group path when the user can improve coverage with the agent', () => {
      createComponent({
        provide: { canImproveScanCoverageWithAgent: true },
        stubs: { PageHeading },
      });

      expect(findImproveScanCoverageButton().props()).toEqual({
        fullPath: 'my-group/my-subgroup',
        isProject: false,
      });
    });
  });

  describe('BLSA spotlight', () => {
    it('renders it when showBlsaSpotlight is true', () => {
      createComponent({ provide: { showBlsaSpotlight: true } });

      expect(findBlsaSpotlight().exists()).toBe(true);
    });

    it('does not render it when showBlsaSpotlight is false', () => {
      createComponent();

      expect(findBlsaSpotlight().exists()).toBe(false);
    });

    it('passes canAdminRootGroup through as canAct', () => {
      createComponent({ provide: { showBlsaSpotlight: true, canAdminRootGroup: true } });

      expect(findBlsaSpotlight().props('canAct')).toBe(true);
    });
  });

  describe('tab query-param syncing', () => {
    beforeEach(() => {
      createComponent({
        provide: {
          canManageAttributes: true,
          canReadScanProfiles: true,
        },
      });
    });

    it('syncs the active tab with the "tab" query param', () => {
      expect(findTabs().props('syncActiveTabWithQueryParams')).toBe(true);
      expect(findTabs().props('queryParamName')).toBe('tab');
    });

    it('exposes "scanners" and "attributes" as deep-link tab values', () => {
      const values = findAllTabs().wrappers.map((tab) => tab.props('queryParamValue'));
      expect(values).toEqual(['scanners', 'attributes']);
    });
  });

  describe('Scanners tab', () => {
    it('renders GroupScannersOverview when canReadScanProfiles is true', () => {
      createComponent({
        provide: {
          canReadScanProfiles: true,
        },
      });

      expect(findGroupScannersOverview().exists()).toBe(true);
    });

    it('does not render GroupScannersOverview when canReadScanProfiles is false', () => {
      createComponent();

      expect(findGroupScannersOverview().exists()).toBe(false);
    });
  });

  describe('Automated Triage and Remediation tab', () => {
    describe.each`
      flag     | canRead  | result
      ${false} | ${false} | ${false}
      ${false} | ${true}  | ${false}
      ${true}  | ${false} | ${false}
      ${true}  | ${true}  | ${true}
    `(
      'with the flag set to $flag and canReadScanProfiles set to $canRead',
      ({ flag, canRead, result }) => {
        beforeEach(() => {
          createComponent({
            provide: {
              canReadScanProfiles: canRead,
              glFeatures: { triageAndRemediationProfilesUi: flag },
            },
          });
        });

        it('renders the tab only when enabled and readable', () => {
          expect(findTriageAndRemediationTab().exists()).toBe(result);
        });
      },
    );

    describe('when the tab is available', () => {
      beforeEach(() => {
        createComponent({
          provide: {
            canManageAttributes: true,
            canReadScanProfiles: true,
            glFeatures: { triageAndRemediationProfilesUi: true },
          },
        });
      });

      it('is selected by the automated-triage-and-remediation query parameter value', () => {
        expect(findTriageAndRemediationTab().props('queryParamValue')).toBe(
          'automated-triage-and-remediation',
        );
      });

      it('sits between the scanners and attributes tabs', () => {
        const values = findAllTabs().wrappers.map((tab) => tab.props('queryParamValue'));

        expect(values).toEqual(['scanners', 'automated-triage-and-remediation', 'attributes']);
      });

      it('renders GroupTriageAndRemediationOverview', () => {
        expect(wrapper.findComponent(GroupTriageAndRemediationOverview).exists()).toBe(true);
      });
    });

    describe('New label', () => {
      let dismissSpy;

      const NewLabelStub = {
        props: ['featureName'],
        template: '<span data-testid="new-label" />',
        methods: {
          dismiss() {
            dismissSpy();
          },
        },
      };
      const GlTabStub = {
        template: '<div @click="$emit(\'click\')"><slot name="title" /><slot /></div>',
      };

      const createWithNewLabel = () =>
        createComponent({
          provide: {
            canReadScanProfiles: true,
            glFeatures: { triageAndRemediationProfilesUi: true },
          },
          stubs: { GlTab: GlTabStub, NewLabel: NewLabelStub },
        });

      beforeEach(() => {
        dismissSpy = jest.fn();
      });

      afterEach(() => {
        setWindowLocation('/');
      });

      it('renders the label in the tab title with the tab callout name', () => {
        createWithNewLabel();

        expect(wrapper.findComponent(NewLabelStub).props('featureName')).toBe(
          'triage_and_remediation_tab_new_label',
        );
      });

      it('does not dismiss the label when the page loads on another tab', () => {
        setWindowLocation('?tab=scanners');
        createWithNewLabel();

        expect(dismissSpy).not.toHaveBeenCalled();
      });

      it('dismisses the label when the tab is clicked', () => {
        createWithNewLabel();

        findTriageAndRemediationTab().trigger('click');

        expect(dismissSpy).toHaveBeenCalledTimes(1);
      });

      it('dismisses the label when the page loads on the tab, once GlTabs has rendered the title', async () => {
        setWindowLocation('?tab=automated-triage-and-remediation');
        wrapper = mountExtended(GroupConfigurationTabs, {
          stubs: {
            NewLabel: NewLabelStub,
            PageHeading: true,
            ScanCoverageRecommendationAlert: true,
            GroupScannersOverview: true,
            GroupTriageAndRemediationOverview: true,
          },
          provide: {
            canManageAttributes: false,
            canReadScanProfiles: true,
            canAdminRootGroup: false,
            showBlsaSpotlight: false,
            canImproveScanCoverageWithAgent: false,
            groupFullPath: 'my-group/my-subgroup',
            glFeatures: { triageAndRemediationProfilesUi: true },
          },
        });
        await nextTick();

        expect(dismissSpy).toHaveBeenCalledTimes(1);
      });
    });

    describe('tracking', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      const mountWithTabs = ({ flag = true } = {}) => {
        wrapper = mountExtended(GroupConfigurationTabs, {
          stubs: {
            NewLabel: { template: '<span />', methods: { dismiss: jest.fn() } },
            PageHeading: true,
            ScanCoverageRecommendationAlert: true,
            GroupScannersOverview: true,
            GroupTriageAndRemediationOverview: true,
            ConfigureAttributes: true,
          },
          provide: {
            canManageAttributes: true,
            canReadScanProfiles: true,
            canAdminRootGroup: false,
            showBlsaSpotlight: false,
            canImproveScanCoverageWithAgent: false,
            groupFullPath: 'my-group/my-subgroup',
            glFeatures: { triageAndRemediationProfilesUi: flag },
          },
        });
        return bindInternalEventDocument(wrapper.element).trackEventSpy;
      };

      const clickTab = (title) =>
        wrapper
          .findAll('[role="tab"]')
          .wrappers.find((tab) => tab.text().includes(title))
          .trigger('click');

      afterEach(() => {
        setWindowLocation('/');
      });

      it('tracks the view when the triage and remediation tab is clicked', async () => {
        const trackEventSpy = mountWithTabs();
        await nextTick();
        await clickTab('Automated Triage and Remediation');

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_triage_and_remediation_tab',
          { label: 'group' },
          undefined,
        );
      });

      it('tracks the view when the page loads on the triage and remediation tab', async () => {
        setWindowLocation('?tab=automated-triage-and-remediation');
        const trackEventSpy = mountWithTabs();
        await nextTick();

        expect(trackEventSpy).toHaveBeenCalledWith(
          'view_triage_and_remediation_tab',
          { label: 'group' },
          undefined,
        );
      });

      it('does not track when another tab is clicked', async () => {
        const trackEventSpy = mountWithTabs();
        await nextTick();
        await clickTab('Security attributes');

        expect(trackEventSpy).not.toHaveBeenCalled();
      });

      it('does not track a deep link to the tab when it is unavailable', async () => {
        setWindowLocation('?tab=automated-triage-and-remediation');
        const trackEventSpy = mountWithTabs({ flag: false });
        await nextTick();

        expect(trackEventSpy).not.toHaveBeenCalled();
      });
    });
  });

  describe('Security attributes tab', () => {
    it('renders ConfigureAttributes and the tab description when canManageAttributes is true', () => {
      createComponent({ provide: { canManageAttributes: true } });

      expect(findConfigureAttributes().exists()).toBe(true);
    });

    it('does not render the Security attributes tab when canManageAttributes is false', () => {
      createComponent();

      expect(findConfigureAttributes().exists()).toBe(false);
    });
  });
});
