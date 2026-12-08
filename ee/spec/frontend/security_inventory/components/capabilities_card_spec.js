import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlPopover, GlSkeletonLoader } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CapabilitiesCard from 'ee/security_inventory/components/capabilities_card.vue';
import GroupSecurityPostureCountersQuery from 'ee/security_configuration/graphql/scan_profiles/group_security_posture_counters.query.graphql';
import SegmentedBar from 'ee/security_inventory/components/segmented_bar.vue';
import { groupSecurityPostureCountersResponse } from '../mock_data';

Vue.use(VueApollo);

describe('CapabilitiesCard', () => {
  let wrapper;

  const fullPath = 'gitlab-org';

  const findCard = () => wrapper.findByTestId('capabilities-card');
  const findError = () => wrapper.findByTestId('capabilities-card-error');
  const findRetryButton = () => wrapper.findComponentByTestId('retry-button');
  const findSkeletonLoader = () => wrapper.findComponent(GlSkeletonLoader);
  const findPopover = () => wrapper.findComponent(GlPopover);
  const findRow = (key) => wrapper.findByTestId(`capability-row-${key}`);
  const findViewConfigurationLink = () => wrapper.findByTestId('view-configuration-link');
  const findRowButton = (key) => wrapper.findByTestId(`capability-button-${key}`);

  const responseWith = ({ counters = {} } = {}) => {
    const { group } = groupSecurityPostureCountersResponse.data;

    return {
      data: {
        group: {
          ...group,
          securityPostureCounters: { ...group.securityPostureCounters, ...counters },
        },
      },
    };
  };

  const createComponent = ({ handler, props = {} } = {}) => {
    const queryHandler =
      handler ?? jest.fn().mockResolvedValue(groupSecurityPostureCountersResponse);

    wrapper = shallowMountExtended(CapabilitiesCard, {
      apolloProvider: createMockApollo([[GroupSecurityPostureCountersQuery, queryHandler]]),
      propsData: { fullPath, ...props },
    });

    return queryHandler;
  };

  describe('while loading', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a skeleton loader', () => {
      expect(findSkeletonLoader().exists()).toBe(true);
    });
  });

  describe('when the card mounts', () => {
    it('fetches the counters for the given group', () => {
      const handler = createComponent();

      expect(handler).toHaveBeenCalledWith({ fullPath });
    });
  });

  describe('help popover', () => {
    beforeEach(() => {
      createComponent();
    });

    it('explains what the card shows', () => {
      expect(findPopover().props('title')).toBe('Capabilities enabled');
      expect(findPopover().text()).toContain(
        'Counts of projects that have a capability turned on, out of all projects in this group.',
      );
    });
  });

  describe('when the query succeeds', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the card with its title and hides the skeleton loader and error', () => {
      expect(findCard().text()).toContain('Capabilities enabled');
      expect(findSkeletonLoader().exists()).toBe(false);
      expect(findError().exists()).toBe(false);
    });
  });

  describe('capability rows', () => {
    describe('with triage coverage', () => {
      beforeEach(async () => {
        createComponent({
          handler: jest
            .fn()
            .mockResolvedValue(
              responseWith({ counters: { total: 1520, withTriageCoverage: 380 } }),
            ),
        });
        await waitForPromises();
      });

      it('shows the count and percentage of projects with Automated Triage and Remediation', () => {
        const row = findRow('AUTOMATED_TRIAGE_AND_REMEDIATION');

        expect(row.text()).toContain('Automated Triage and Remediation');
        expect(row.findByTestId('row-count').text()).toBe('380');
        expect(row.findByTestId('row-percent').text()).toBe('25%');
      });

      it('shows the remaining projects as None enabled', () => {
        const row = findRow('NONE_ENABLED');

        expect(row.text()).toContain('None enabled');
        expect(row.findByTestId('row-count').text()).toBe('1,140');
        expect(row.findByTestId('row-percent').text()).toBe('75%');
      });

      it('fills each bar with its share of the projects', () => {
        expect(
          findRow('AUTOMATED_TRIAGE_AND_REMEDIATION')
            .findComponent(SegmentedBar)
            .props('segments')
            .map(({ count }) => count),
        ).toEqual([380, 1140]);
        expect(
          findRow('NONE_ENABLED')
            .findComponent(SegmentedBar)
            .props('segments')
            .map(({ count }) => count),
        ).toEqual([1140, 380]);
      });

      it('colors the Automated Triage and Remediation bar blue', () => {
        const [filled] = findRow('AUTOMATED_TRIAGE_AND_REMEDIATION')
          .findComponent(SegmentedBar)
          .props('segments');

        expect(filled.color).toBe('var(--gl-color-data-blue-500)');
      });

      it('shows the total number of projects', () => {
        expect(wrapper.findByTestId('total-projects').text()).toBe('of 1,520 projects');
      });

      it('links to the Automated Triage and Remediation configuration tab', () => {
        expect(findViewConfigurationLink().attributes('href')).toBe(
          '/groups/gitlab-org/-/security/configuration?tab=automated-triage-and-remediation',
        );
        expect(findViewConfigurationLink().text()).toBe('View configuration');
      });
    });

    describe('selecting a row', () => {
      beforeEach(async () => {
        createComponent({ props: { selectedCapability: 'NONE_ENABLED' } });
        await waitForPromises();
      });

      it('marks only the selected row as pressed', () => {
        expect(findRowButton('NONE_ENABLED').attributes('aria-pressed')).toBe('true');
        expect(findRowButton('AUTOMATED_TRIAGE_AND_REMEDIATION').attributes('aria-pressed')).toBe(
          'false',
        );
      });

      it('emits the capability when an unselected row is clicked', async () => {
        await findRowButton('AUTOMATED_TRIAGE_AND_REMEDIATION').trigger('click');

        expect(wrapper.emitted('update:selected-capability')).toEqual([
          ['AUTOMATED_TRIAGE_AND_REMEDIATION'],
        ]);
      });

      it('emits null when the selected row is clicked again', async () => {
        await findRowButton('NONE_ENABLED').trigger('click');

        expect(wrapper.emitted('update:selected-capability')).toEqual([[null]]);
      });
    });

    describe('when no project has triage coverage', () => {
      beforeEach(async () => {
        createComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ counters: { withTriageCoverage: null } })),
        });
        await waitForPromises();
      });

      it('counts every project as None enabled', () => {
        expect(findRow('AUTOMATED_TRIAGE_AND_REMEDIATION').findByTestId('row-count').text()).toBe(
          '0',
        );
        expect(findRow('NONE_ENABLED').findByTestId('row-count').text()).toBe('1,520');
        expect(findRow('NONE_ENABLED').findByTestId('row-percent').text()).toBe('100%');
      });
    });

    describe('when the group has no projects', () => {
      beforeEach(async () => {
        createComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ counters: { total: 0, withTriageCoverage: 0 } })),
        });
        await waitForPromises();
      });

      it('shows 0% for both rows and a total of 0 projects', () => {
        expect(findRow('AUTOMATED_TRIAGE_AND_REMEDIATION').findByTestId('row-percent').text()).toBe(
          '0%',
        );
        expect(findRow('NONE_ENABLED').findByTestId('row-percent').text()).toBe('0%');
        expect(wrapper.findByTestId('total-projects').text()).toBe('of 0 projects');
      });
    });

    describe('when the group has a single project', () => {
      beforeEach(async () => {
        createComponent({
          handler: jest
            .fn()
            .mockResolvedValue(responseWith({ counters: { total: 1, withTriageCoverage: 1 } })),
        });
        await waitForPromises();
      });

      it('uses the singular in the total', () => {
        expect(wrapper.findByTestId('total-projects').text()).toBe('of 1 project');
      });
    });

    describe('when the group is not found', () => {
      beforeEach(async () => {
        createComponent({
          handler: jest.fn().mockResolvedValue({ data: { group: null } }),
        });
        await waitForPromises();
      });

      it('hides the View configuration link', () => {
        expect(findViewConfigurationLink().exists()).toBe(false);
      });
    });

    it('hides the rows while loading', () => {
      createComponent();

      expect(findRow('NONE_ENABLED').exists()).toBe(false);
    });

    it('hides the rows and the footer when the query fails', async () => {
      jest.spyOn(Sentry, 'captureException').mockImplementation();
      createComponent({ handler: jest.fn().mockRejectedValue(new Error('down')) });
      await waitForPromises();

      expect(findRow('NONE_ENABLED').exists()).toBe(false);
      expect(wrapper.findByTestId('total-projects').exists()).toBe(false);
      expect(findViewConfigurationLink().exists()).toBe(false);
    });
  });

  describe('when the retry also fails', () => {
    const error = new Error('still down');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException').mockImplementation();
      createComponent({ handler: jest.fn().mockRejectedValue(error) });
      await waitForPromises();
      findRetryButton().vm.$emit('click');
      await waitForPromises();
    });

    it('shows the error state again', () => {
      expect(findError().exists()).toBe(true);
    });

    it('reports the failure to Sentry again', () => {
      expect(Sentry.captureException).toHaveBeenCalledTimes(2);
      expect(Sentry.captureException).toHaveBeenLastCalledWith(error);
    });
  });

  describe('when the query fails', () => {
    const error = new Error('network error');

    beforeEach(async () => {
      jest.spyOn(Sentry, 'captureException').mockImplementation();
      createComponent({
        handler: jest
          .fn()
          .mockRejectedValueOnce(error)
          .mockResolvedValue(groupSecurityPostureCountersResponse),
      });
      await waitForPromises();
    });

    it('keeps the card with its title and help popover', () => {
      expect(findCard().text()).toContain('Capabilities enabled');
      expect(findPopover().exists()).toBe(true);
    });

    it('shows the error state', () => {
      expect(findError().text()).toContain('Failed to load data.');
    });

    it('calls Sentry with the error', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });

    describe('when clicking "Try again"', () => {
      beforeEach(async () => {
        findRetryButton().vm.$emit('click');
        await nextTick();
      });

      it('shows the skeleton loader while refetching', () => {
        expect(findError().exists()).toBe(false);
        expect(findSkeletonLoader().exists()).toBe(true);
      });

      it('hides the error once the refetch succeeds', async () => {
        await waitForPromises();

        expect(findError().exists()).toBe(false);
        expect(findSkeletonLoader().exists()).toBe(false);
      });
    });
  });
});
