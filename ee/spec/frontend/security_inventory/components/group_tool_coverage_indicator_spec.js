import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import GroupToolCoverageIndicator from 'ee/security_inventory/components/group_tool_coverage_indicator.vue';
import GroupToolCoverageDetails from 'ee/security_inventory/components/group_tool_coverage_details.vue';
import { subgroupsSecurityDetails } from 'ee_jest/security_inventory/mock_data';
import { BUSINESS_LOGIC_KEY, SKILLGUARD_KEY } from 'ee/security_inventory/constants';

describe('GroupToolCoverageIndicator', () => {
  let wrapper;

  const mockGroup = subgroupsSecurityDetails.data.group.descendantGroups.nodes[0];
  const groupPath = mockGroup.path;

  const findScannerBar = (key) => wrapper.findComponentByTestId(`${key}-${groupPath}-bar`);
  const findScannerLabel = (key) => wrapper.findByTestId(`${key}-${groupPath}-label`).text();
  const findGroupToolCoverageDetails = () => wrapper.findComponent(GroupToolCoverageDetails);
  const findGroupToolCoverageDetailsAt = (i) =>
    wrapper.findAllComponents(GroupToolCoverageDetails).at(i);

  const createComponent = (propsData = {}) => {
    wrapper = shallowMountExtended(GroupToolCoverageIndicator, {
      propsData: {
        item: {
          ...propsData,
          ...mockGroup,
          analyzerStatuses: propsData.analyzerStatuses || mockGroup.analyzerStatuses,
        },
      },
    });
  };

  describe('component rendering', () => {
    it('renders tool coverage details component in popovers', () => {
      createComponent();
      expect(findGroupToolCoverageDetails().exists()).toBe(true);
    });

    it.each`
      flag     | shown
      ${true}  | ${true}
      ${false} | ${false}
    `('shows the business logic bar: $shown when the flag is $flag', ({ flag, shown }) => {
      window.gon.features = { blSecurityAnalyzer: flag };
      createComponent();

      expect(findScannerBar(BUSINESS_LOGIC_KEY).exists()).toBe(shown);
    });

    it.each`
      flag     | shown
      ${true}  | ${true}
      ${false} | ${false}
    `('shows the skillguard bar: $shown when the flag is $flag', ({ flag, shown }) => {
      window.gon.features = { skillguardAnalyzer: flag };
      createComponent();

      expect(findScannerBar(SKILLGUARD_KEY).exists()).toBe(shown);
    });
  });

  describe('segments bar props', () => {
    it('passes correct segments for two scanner types', () => {
      createComponent();
      const key = 'SAST';
      expect(findScannerBar(key).props()).toStrictEqual({
        segments: [
          {
            color: 'var(--green-500)',
            count: 0,
          },
          {
            color: 'var(--red-500)',
            count: 1,
          },
          {
            color: 'var(--gl-color-neutral-600)',
            count: 2,
          },
          {
            color: 'var(--gl-color-neutral-200)',
            count: 3,
          },
        ],
      });

      const scannerLabel = findScannerLabel(key);
      expect(scannerLabel).toContain(key);
      expect(scannerLabel).toContain('Tool coverage: 1 of 3');
    });

    it('passes correct segments for one scanner type', () => {
      createComponent();
      const key = 'SAST_IAC';
      expect(findScannerBar(key).props()).toStrictEqual({
        segments: [
          {
            color: 'var(--green-500)',
            count: 1,
          },
          {
            color: 'var(--red-500)',
            count: 0,
          },
          {
            color: 'var(--gl-color-neutral-600)',
            count: 2,
          },
          {
            color: 'var(--gl-color-neutral-200)',
            count: 3,
          },
        ],
      });

      const scannerLabel = findScannerLabel(key);
      expect(scannerLabel).toContain('IaC');
      expect(scannerLabel).toContain('Tool coverage: 1 of 3');
    });

    it('passes correct segments for no scanner type', () => {
      createComponent();
      const key = 'DAST';
      expect(findScannerBar(key).props()).toStrictEqual({
        segments: [
          {
            color: 'var(--green-500)',
            count: 0,
          },
          {
            color: 'var(--red-500)',
            count: 0,
          },
          {
            color: 'var(--gl-color-neutral-600)',
            count: 0,
          },
          {
            color: 'var(--gl-color-neutral-200)',
            count: 0,
          },
        ],
      });

      const scannerLabel = findScannerLabel(key);
      expect(scannerLabel).toContain(key);
      expect(scannerLabel).toContain('Tool coverage: 0 of 0');
    });

    it.each`
      index | analyzerType             | expectedCounts
      ${0}  | ${'DEPENDENCY_SCANNING'} | ${{ failure: 0, notConfigured: 0, success: 0 }}
      ${1}  | ${'SAST'}                | ${{ failure: 1, notConfigured: 3, success: 0 }}
      ${2}  | ${'SECRET_DETECTION'}    | ${{ failure: 0, notConfigured: 3, success: 4 }}
      ${3}  | ${'CONTAINER_SCANNING'}  | ${{ failure: 0, notConfigured: 6, success: 1 }}
      ${4}  | ${'DAST'}                | ${{ failure: 0, notConfigured: 0, success: 0 }}
      ${5}  | ${'SAST_IAC'}            | ${{ failure: 0, notConfigured: 3, success: 1 }}
    `(
      'passes correct data to tool coverage details component for $analyzerType',
      ({ index, analyzerType, expectedCounts }) => {
        createComponent();
        expect(findGroupToolCoverageDetailsAt(index).props('securityScanner')).toMatchObject({
          analyzerType,
          ...expectedCounts,
        });
      },
    );
  });

  describe('popover target', () => {
    it('renders a labelled button as the popover target', () => {
      createComponent();

      const button = wrapper.findByTestId(`SAST-${groupPath}-button`);

      expect(button.element.tagName).toBe('BUTTON');
      expect(button.attributes()).toMatchObject({
        id: `SAST-${groupPath}-bar`,
        'aria-labelledby': `SAST-${groupPath}-label`,
      });
      expect(wrapper.findComponentByTestId('popover-SAST-bar').props('target')).toBe(
        `SAST-${groupPath}-bar`,
      );
    });

    it('renders the bar without a tab stop', () => {
      createComponent();

      expect(findScannerBar('SAST').attributes('tabindex')).toBeUndefined();
    });
  });
});
