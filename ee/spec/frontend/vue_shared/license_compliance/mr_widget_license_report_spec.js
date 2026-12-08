import Vue from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import api from '~/api';
import LicenseManagement from 'ee/vue_shared/license_compliance/mr_widget_license_report.vue';
import { useLicenseManagement } from 'ee/vue_shared/license_compliance/store';
import { createCustomGetters } from 'helpers/pinia_helpers';
import { stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { TEST_HOST } from 'spec/test_constants';
import ReportItem from '~/ci/reports/components/report_item.vue';
import ReportSection from '~/ci/reports/components/report_section.vue';
import { LOADING, ERROR, SUCCESS } from '~/ci/reports/constants';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import SbomReportsErrorsAlert from 'ee/dependencies/components/sbom_reports_errors_alert.vue';
import {
  allowedLicense,
  deniedLicense,
  licenseReport as licenseReportMock,
  generateReportGroup,
} from './mock_data';

Vue.use(PiniaVuePlugin);

describe('License Report MR Widget', () => {
  const apiUrl = `${TEST_HOST}/license_management`;
  const licenseComplianceDocsPath = `${TEST_HOST}/path/to/security/approvals/help`;
  let wrapper;
  let pinia;
  let storeGetters;

  const defaultState = {
    managedLicenses: [allowedLicense, deniedLicense],
    isLoadingManagedLicenses: false,
  };

  const defaultGetters = {
    isLoading: false,
    licenseReport: licenseReportMock,
    licenseSummaryText: 'FOO',
    reportContainsDeniedLicense: false,
    licenseReportGroups: [],
  };

  const defaultProps = {
    loadingText: 'LOADING',
    errorText: 'ERROR',
    licensesApiPath: `${TEST_HOST}/parsed_license_report.json`,
    approvalsApiPath: `${TEST_HOST}/path/to/approvals`,
    canManageLicenses: true,
    securityPoliciesPath: `${TEST_HOST}/-/security/policies`,
    fullReportPath: `${TEST_HOST}/path/to/the/full/report`,
    apiUrl,
    licenseComplianceDocsPath,
  };

  const mountComponent = ({
    props = defaultProps,
    getters: customGetters = defaultGetters,
    state = defaultState,
    stubs = { ReportSection },
  } = {}) => {
    storeGetters = customGetters;
    pinia = createTestingPinia({
      plugins: [createCustomGetters(() => ({ licenseManagement: storeGetters }))],
    });
    Object.assign(useLicenseManagement(), state);

    wrapper = shallowMountExtended(LicenseManagement, {
      propsData: props,
      global: { plugins: [pinia] },
      stubs,
    });
  };

  const findAllReportItems = () => wrapper.findAllComponents(ReportItem);
  const findLicenseComplianceHelpLink = () => wrapper.findByTestId('security-approval-help-link');

  describe('computed', () => {
    describe('hasLicenseReportIssues', () => {
      it('should be false, if the report is empty', () => {
        const getters = {
          ...defaultGetters,
          licenseReport: [],
        };
        mountComponent({ getters });

        expect(wrapper.vm.hasLicenseReportIssues).toBe(false);
      });

      it('should be true, if the report is not empty', () => {
        mountComponent();

        expect(wrapper.vm.hasLicenseReportIssues).toBe(true);
      });
    });

    describe('snowplow', () => {
      let trackUserEventSpy;
      const { bindInternalEventDocument } = useMockInternalEventsTracking();

      beforeEach(() => {
        mountComponent();
        trackUserEventSpy = jest.spyOn(api, 'trackRedisHllUserEvent').mockImplementation(() => {});
      });

      afterEach(() => {
        trackUserEventSpy.mockRestore();
      });

      it('tracks users_visiting_testing_license_compliance_full_report', () => {
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        wrapper.findComponentByTestId('full-report-button').vm.$emit('click');

        expect(trackUserEventSpy).toHaveBeenCalledWith(
          'users_visiting_testing_license_compliance_full_report',
        );

        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_full_report_license_compliance',
          {},
          undefined,
        );
      });
    });

    describe('licenseReportStatus', () => {
      it('should be `LOADING`, if the report is loading', () => {
        const getters = {
          ...defaultGetters,
          isLoading: true,
        };
        mountComponent({ getters });

        expect(wrapper.vm.licenseReportStatus).toBe(LOADING);
      });

      it('should be `ERROR`, if the report is has an error', () => {
        const state = { ...defaultState, loadLicenseReportError: new Error('test') };
        mountComponent({ state });

        expect(wrapper.vm.licenseReportStatus).toBe(ERROR);
      });

      it('should be `SUCCESS`, if the report is successful', () => {
        mountComponent();

        expect(wrapper.vm.licenseReportStatus).toBe(SUCCESS);
      });
    });

    describe('showActionButtons', () => {
      const { fullReportPath, securityPoliciesPath, ...otherProps } = defaultProps;

      it('should be true if fullReportPath AND securityPoliciesPath prop are provided', () => {
        const props = { ...otherProps, fullReportPath, securityPoliciesPath };
        mountComponent({ props });

        expect(wrapper.vm.showActionButtons).toBe(true);
      });

      it('should be true if only securityPoliciesPath is provided', () => {
        const props = { ...otherProps, fullReportPath: null, securityPoliciesPath };
        mountComponent({ props });

        expect(wrapper.vm.showActionButtons).toBe(true);
      });

      it('should be true if only fullReportPath is provided', () => {
        const props = {
          ...otherProps,
          fullReportPath,
          securityPoliciesPath: null,
        };
        mountComponent({ props });

        expect(wrapper.vm.showActionButtons).toBe(true);
      });

      it('should be false if fullReportPath and securityPoliciesPath prop are not provided', () => {
        const props = {
          ...otherProps,
          fullReportPath: null,
          securityPoliciesPath: null,
        };
        mountComponent({ props });

        expect(wrapper.vm.showActionButtons).toBe(false);
      });
    });
  });

  describe('report section', () => {
    describe('report body', () => {
      it('should render correctly', () => {
        const mockReportGroups = [generateReportGroup()];

        mountComponent({
          getters: {
            ...defaultGetters,
            licenseReportGroups: mockReportGroups,
          },
        });

        expect(wrapper.findComponent({ ref: 'reportSectionBody' }).element).toMatchSnapshot();
      });

      it.each`
        givenStatuses                       | expectedNumberOfReportHeadings
        ${[]}                               | ${0}
        ${['failed', 'neutral']}            | ${2}
        ${['failed', 'neutral', 'success']} | ${3}
      `(
        'given reports for: $givenStatuses it has $expectedNumberOfReportHeadings report headings',
        ({ givenStatuses, expectedNumberOfReportHeadings }) => {
          const mockReportGroups = givenStatuses.map((status) => generateReportGroup({ status }));

          mountComponent({
            getters: {
              ...defaultGetters,
              licenseReportGroups: mockReportGroups,
            },
          });

          expect(wrapper.findAllByTestId('report-heading')).toHaveLength(
            expectedNumberOfReportHeadings,
          );
        },
      );

      it.each([0, 1, 2])(
        'should include %d report items when section has that many licenses',
        (numberOfLicenses) => {
          const mockReportGroups = [
            generateReportGroup({
              numberOfLicenses,
            }),
          ];

          mountComponent({
            getters: {
              ...defaultGetters,
              licenseReportGroups: mockReportGroups,
            },
          });

          expect(findAllReportItems()).toHaveLength(numberOfLicenses);
        },
      );

      it('renders the report items in the correct order', () => {
        const mockReportGroups = [
          generateReportGroup({ status: 'failed', numberOfLicenses: 1 }),
          generateReportGroup({ status: 'neutral', numberOfLicenses: 1 }),
          generateReportGroup({ status: 'success', numberOfLicenses: 1 }),
        ];

        mountComponent({
          getters: {
            ...defaultGetters,
            licenseReportGroups: mockReportGroups,
          },
        });

        const allReportItems = findAllReportItems();
        mockReportGroups.forEach((group, index) => {
          expect(allReportItems.at(index).props('status')).toBe(group.status);
        });
      });
    });
  });

  describe('`View full report` button', () => {
    const selector = '[data-testid="full-report-button"]';

    it('should be rendered when fullReportPath prop is provided', () => {
      mountComponent();

      const linkEl = wrapper.find(selector);

      expect(linkEl.exists()).toBe(true);
      expect(linkEl.attributes('href')).toEqual(defaultProps.fullReportPath);
      expect(linkEl.text()).toBe('View full report');
    });

    it('should not be rendered when fullReportPath prop is not provided', () => {
      const props = { ...defaultProps, fullReportPath: null };
      mountComponent({ props });

      expect(wrapper.find(selector).exists()).toBe(false);
    });
  });

  describe('`Manage licenses` button', () => {
    const selector = '[data-testid="manage-licenses-button"]';

    it('should be rendered when securityPoliciesPath prop is provided', () => {
      mountComponent();

      const linkEl = wrapper.find(selector);

      expect(linkEl.exists()).toBe(true);
      expect(linkEl.attributes('href')).toEqual(defaultProps.securityPoliciesPath);
      expect(linkEl.text()).toBe('Manage licenses');
    });

    it('should not be rendered when securityPoliciesPath prop is not provided', () => {
      const props = { ...defaultProps, securityPoliciesPath: null };
      mountComponent({ props });

      expect(wrapper.find(selector).exists()).toBe(false);
    });

    it('has gl-mr-3 class when isCollapsbile is true', () => {
      mountComponent({
        stubs: {
          ReportSection: stubComponent(ReportSection, {
            template: `
              <div>
                <slot name="action-buttons" :is-collapsible="true" />
              </div>
            `,
          }),
        },
      });
      expect(wrapper.find(selector).classes()).toContain('gl-mr-3');
    });

    it('does not have gl-mr-3 class when isCollapsbile is false', () => {
      mountComponent({
        stubs: {
          ReportSection: stubComponent(ReportSection, {
            template: `
              <div>
                <slot name="action-buttons" :is-collapsible="false" />
              </div>
            `,
          }),
        },
      });
      expect(wrapper.find(selector).classes()).not.toContain('gl-mr-3');
    });
  });

  it('should init store after mount', () => {
    mountComponent();

    expect(useLicenseManagement().setAPISettings).toHaveBeenCalledWith({
      apiUrlManageLicenses: apiUrl,
      licensesApiPath: defaultProps.licensesApiPath,
      approvalsApiPath: defaultProps.approvalsApiPath,
      canManageLicenses: true,
    });

    expect(useLicenseManagement().fetchParsedLicenseReport).toHaveBeenCalledWith();
  });

  describe('approval status', () => {
    it('does not show a link to security approval help page if report does not contain denied licenses', () => {
      mountComponent();

      expect(findLicenseComplianceHelpLink().exists()).toBe(false);
    });

    it('shows a link to security approval help page if report contains denied licenses', () => {
      const getters = {
        ...defaultGetters,
        reportContainsDeniedLicense: true,
      };
      mountComponent({
        getters,
      });

      const licenseComplianceHelpLink = findLicenseComplianceHelpLink();

      expect(findLicenseComplianceHelpLink().exists()).toBe(true);
      expect(licenseComplianceHelpLink.attributes('href')).toBe(licenseComplianceDocsPath);
    });
  });

  describe('SBOM report errors', () => {
    const sbomErrors = [['Invalid SBOM report']];

    it('does not render the sbom-report-errors alert by default', () => {
      mountComponent();

      expect(wrapper.findComponent(SbomReportsErrorsAlert).exists()).toBe(false);
    });

    it('passes the correct props to the sbom-report-errors alert when errors are provided', () => {
      const props = { ...defaultProps, sbomReportsErrors: sbomErrors };
      mountComponent({ props });

      const componentWrapper = wrapper.findComponent(SbomReportsErrorsAlert);
      expect(componentWrapper.exists()).toBe(true);
      expect(componentWrapper.props('errors')).toEqual(sbomErrors);
    });
  });
});
