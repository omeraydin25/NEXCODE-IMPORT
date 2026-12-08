import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlButton, GlCard } from '@gitlab/ui';
import { GlSingleStat } from '@gitlab/ui/src/charts';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import groupTriageAndRemediationCreditEstimateQuery from 'ee/security_configuration/graphql/scan_profiles/group_triage_and_remediation_credit_estimate.query.graphql';
import EnableScannersReview from 'ee/security_configuration/components/enable_scanners_wizard/review.vue';
import ScannersCard from 'ee/security_configuration/components/enable_scanners_wizard/scanners_card.vue';
import ProfileCard from 'ee/security_configuration/components/enable_scanners_wizard/profile_card.vue';
import {
  APPROACH_ADVANCED,
  APPROACH_QUICK,
  ATTACH_MODE_SET,
  ATTACH_MODE_FILL_SCAN_GAPS,
  ATTACH_MODE_FILL_PROFILE_GAPS,
  ATTACH_MODE_REPLACE,
  ATTACH_MODE_OPTIONS,
} from 'ee/security_configuration/components/enable_scanners_wizard/constants';

Vue.use(VueApollo);

describe('EnableScannersReview', () => {
  let wrapper;
  let wizard;
  let creditEstimateHandler;

  const creditEstimateResponse = (estimate) => ({
    data: {
      group: {
        __typename: 'Group',
        id: 'gid://gitlab/Group/1',
        triageAndRemediationCreditEstimate: estimate && {
          __typename: 'TriageAndRemediationCreditEstimate',
          triggers: estimate.map(([triggerType, credits]) => ({
            __typename: 'TriageAndRemediationTriggerCreditEstimate',
            triggerType,
            credits,
          })),
        },
      },
    },
  });

  const selectedItems = [
    { id: 'gid://gitlab/Project/1', name: 'Project 1', group: { name: 'Group A', webPath: '/a' } },
    { id: 'gid://gitlab/Project/2', name: 'Project 2', group: { name: 'Group B', webPath: '/b' } },
    { id: 'gid://gitlab/Project/3', name: 'Project 3', group: { name: 'Group B', webPath: '/b' } },
  ];
  const selectedProfiles = [
    { id: 'gid://gitlab/Security::ScanProfile/1', name: 'SAST Profile', scanType: 'SAST' },
    {
      id: 'gid://gitlab/Security::ScanProfile/2',
      name: 'Secret Detection Profile',
      scanType: 'SECRET_DETECTION',
    },
  ];

  const GlTableLiteStub = {
    props: ['items', 'fields'],
    template: `
      <div>
        <div v-for="(item, index) in items" :key="index">
          <slot v-for="field in fields" :name="'cell(' + field.key + ')'" :item="item" />
        </div>
      </div>
    `,
  };

  const createComponent = ({
    approach = APPROACH_QUICK,
    selectedItems: items = [],
    selectedProfiles: scanners = [],
    areAllItemsSelected = false,
    hasModeStep = false,
    attachMode = ATTACH_MODE_FILL_SCAN_GAPS,
    attachModeProjectCounts = {},
    stubs = { GlTableLite: GlTableLiteStub },
    props = {},
    handler = jest.fn().mockResolvedValue(creditEstimateResponse(null)),
  } = {}) => {
    creditEstimateHandler = handler;

    wizard = {
      approach,
      selectedItems: items,
      selectedProfiles: scanners,
      areAllItemsSelected,
      hasModeStep,
      attachMode,
      attachModeOptions: ATTACH_MODE_OPTIONS,
      attachModeProjectCounts,
      routes: { items: 'wizard_step_items' },
    };

    wrapper = shallowMountExtended(EnableScannersReview, {
      apolloProvider: createMockApollo([
        [groupTriageAndRemediationCreditEstimateQuery, creditEstimateHandler],
      ]),
      propsData: props,
      provide: { groupFullPath: 'group/subgroup', wizard },
      stubs,
    });
  };

  const findItemsImpactedStat = () => wrapper.findComponentByTestId('items-impacted-stat');
  const findScannersConfiguredStat = () =>
    wrapper.findComponentByTestId('scanners-configured-stat');
  const findItemsTable = () => wrapper.findComponentByTestId('items-table');
  const findScannersCard = () => wrapper.findComponent(ScannersCard);
  const findCreditEstimate = () => wrapper.findByTestId('credit-estimate');
  const findCreditEstimateStat = () => findCreditEstimate().findComponent(GlSingleStat);
  const findSummaryStats = () => wrapper.findByTestId('summary-stats');

  describe('summary stats', () => {
    it('shows "All" for items impacted when all items are selected', () => {
      createComponent({ areAllItemsSelected: true });

      expect(findItemsImpactedStat().props('value')).toBe('All');
    });

    it('shows the selected item count for items impacted otherwise', () => {
      createComponent({ selectedItems });

      expect(findItemsImpactedStat().props('value')).toBe('3');
    });

    it('shows the selected scanner count for scanners configured', () => {
      createComponent({ selectedProfiles });

      expect(findScannersConfiguredStat().props('value')).toBe(2);
    });

    it.each`
      attachMode                    | label
      ${ATTACH_MODE_SET}            | ${'All projects'}
      ${ATTACH_MODE_FILL_SCAN_GAPS} | ${"Projects that don't scan yet"}
      ${ATTACH_MODE_REPLACE}        | ${'Replace existing'}
    `('shows "$label" for items impacted when the mode is $attachMode', ({ attachMode, label }) => {
      createComponent({ areAllItemsSelected: true, hasModeStep: true, attachMode });

      expect(findItemsImpactedStat().props('value')).toBe(label);
    });

    it.each`
      attachModeProjectCounts | value
      ${{ REPLACE: 7 }}       | ${'7'}
      ${{ REPLACE: 1520 }}    | ${'1,520'}
      ${{ REPLACE: 0 }}       | ${'0'}
      ${{ REPLACE: null }}    | ${'Replace existing'}
    `(
      'shows $value for items impacted when the mode counts are $attachModeProjectCounts',
      ({ attachModeProjectCounts, value }) => {
        createComponent({
          areAllItemsSelected: true,
          hasModeStep: true,
          attachMode: ATTACH_MODE_REPLACE,
          attachModeProjectCounts,
        });

        expect(findItemsImpactedStat().props('value')).toBe(value);
      },
    );

    it.each`
      counts                                                                    | value
      ${[{ count: 3, isEstimate: false }, { count: 7, isEstimate: false }]}     | ${'7'}
      ${[{ count: 3, isEstimate: false }, { count: 1520, isEstimate: false }]}  | ${'1,520'}
      ${[{ count: 1200, isEstimate: true }, { count: null, isEstimate: true }]} | ${'Up to 1,200'}
      ${[{ count: null, isEstimate: false }]}                                   | ${'Replace existing'}
    `(
      'shows $value for items impacted when the per-scanner counts are $counts',
      ({ counts, value }) => {
        createComponent({
          areAllItemsSelected: true,
          hasModeStep: true,
          attachMode: ATTACH_MODE_REPLACE,
          attachModeProjectCounts: { REPLACE: counts },
        });

        expect(findItemsImpactedStat().props('value')).toBe(value);
      },
    );
  });

  describe('items card', () => {
    it('shows the "all uncovered projects are selected" message when all items are selected', () => {
      createComponent({ areAllItemsSelected: true });

      expect(wrapper.text()).toContain('All uncovered projects are selected.');
      expect(findItemsTable().exists()).toBe(false);
    });

    it.each`
      attachMode                    | message
      ${ATTACH_MODE_SET}            | ${'All projects are selected.'}
      ${ATTACH_MODE_FILL_SCAN_GAPS} | ${"Projects that don't scan yet are selected."}
      ${ATTACH_MODE_REPLACE}        | ${'Projects with an existing profile are selected.'}
    `(
      'shows "$message" when all items are selected and the mode is $attachMode',
      ({ attachMode, message }) => {
        createComponent({ areAllItemsSelected: true, hasModeStep: true, attachMode });

        expect(wrapper.text()).toContain(message);
        expect(wrapper.text()).not.toContain('uncovered');
      },
    );

    it('renders a table row per selected item otherwise', () => {
      createComponent({ selectedItems });

      expect(findItemsTable().props('items')).toBe(selectedItems);
    });

    it('renders — in the group column for a selected subgroup', () => {
      const subgroup = { id: 'gid://gitlab/Group/5', name: 'Subgroup', __typename: 'Group' };
      createComponent({
        selectedItems: [subgroup],
        stubs: {
          GlTableLite: {
            props: ['items', 'fields'],
            template: `
              <div>
                <div v-for="(item, index) in items" :key="index">
                  <slot name="cell(group)" :item="item" />
                </div>
              </div>
            `,
          },
        },
      });

      expect(findItemsTable().text()).toContain('—');
    });

    it('sets the edit button aria-label', () => {
      createComponent({
        approach: APPROACH_ADVANCED,
        stubs: { GlCard, GlTableLite: GlTableLiteStub },
      });

      expect(wrapper.findComponent(GlButton).attributes('aria-label')).toBe('Edit project scope');
    });

    it("links the edit button to the wizard's items step", () => {
      createComponent({
        approach: APPROACH_ADVANCED,
        stubs: { GlCard, GlTableLite: GlTableLiteStub },
      });

      expect(wrapper.findComponent(GlButton).props('to')).toEqual({ name: 'wizard_step_items' });
    });
  });

  describe('scanners card', () => {
    it.each`
      approach             | editable
      ${APPROACH_QUICK}    | ${false}
      ${APPROACH_ADVANCED} | ${true}
    `('sets editable to $editable for the $approach approach', ({ approach, editable }) => {
      createComponent({ approach });

      expect(findScannersCard().props('editable')).toBe(editable);
    });

    it('shows the card the wizard passes', () => {
      createComponent({ approach: APPROACH_ADVANCED, props: { profilesCard: ProfileCard } });

      expect(wrapper.findComponent(ProfileCard).props('editable')).toBe(true);
      expect(findScannersCard().exists()).toBe(false);
    });
  });

  describe('credit estimate', () => {
    const triageProfile = {
      id: 'gid://gitlab/Security::ScanProfile/3',
      name: 'Triage Profile',
      scanType: 'TRIAGE_AND_REMEDIATION',
      triggers: ['SAST_FALSE_POSITIVE', 'SAST_VULNERABILITY_RESOLUTION'],
      triggerSettings: [
        {
          triggerType: 'SAST_FALSE_POSITIVE',
          configuration: { __typename: 'SastFalsePositiveConfiguration', severityLevel: 'HIGH' },
        },
      ],
    };

    const createEstimateComponent = (options = {}) =>
      createComponent({
        selectedItems,
        selectedProfiles: [triageProfile],
        props: { showCreditEstimate: true },
        ...options,
      });

    it('shows the total monthly credits and disclaimer', async () => {
      createEstimateComponent({
        stubs: { GlCard, GlTableLite: GlTableLiteStub },
        handler: jest.fn().mockResolvedValue(
          creditEstimateResponse([
            ['SAST_FALSE_POSITIVE', 1200],
            ['SAST_VULNERABILITY_RESOLUTION', 345],
          ]),
        ),
      });
      await waitForPromises();

      expect(findCreditEstimate().text()).toContain('Estimated credit usage');
      expect(findCreditEstimateStat().props('value')).toBe('~1,545 credits per month');
      expect(findCreditEstimate().text()).toContain(
        'Estimate based on current pricing and recent activity. Actual usage might differ.',
      );
      expect(findSummaryStats().classes()).toContain('gl-grid-cols-3');
    });

    it('shows a singular credit for a total of one', async () => {
      createEstimateComponent({
        handler: jest.fn().mockResolvedValue(creditEstimateResponse([['SAST_FALSE_POSITIVE', 1]])),
      });
      await waitForPromises();

      expect(findCreditEstimateStat().props('value')).toBe('~1 credit per month');
    });

    it('shows the total of the rated triggers', async () => {
      createEstimateComponent({
        handler: jest.fn().mockResolvedValue(
          creditEstimateResponse([
            ['SAST_FALSE_POSITIVE', 5],
            ['SBOM_INGESTED', null],
          ]),
        ),
      });
      await waitForPromises();

      expect(findCreditEstimateStat().props('value')).toBe('~5 credits per month');
    });

    it('hides the estimate for unrated triggers', async () => {
      createEstimateComponent({
        handler: jest.fn().mockResolvedValue(
          creditEstimateResponse([
            ['SBOM_INGESTED', null],
            ['SAST_FALSE_POSITIVE', null],
          ]),
        ),
      });
      await waitForPromises();

      expect(findCreditEstimate().exists()).toBe(false);
    });

    it('hides the estimate and reports a failed query', async () => {
      const error = new Error('Network error');
      jest.spyOn(Sentry, 'captureException');
      createEstimateComponent({ handler: jest.fn().mockRejectedValue(error) });
      await waitForPromises();

      expect(findCreditEstimate().exists()).toBe(false);
      expect(Sentry.captureException).toHaveBeenCalled();
    });

    it('fetches the estimate for the selected projects', async () => {
      createEstimateComponent();
      await waitForPromises();

      expect(creditEstimateHandler).toHaveBeenCalledWith({
        fullPath: 'group/subgroup',
        projectIds: ['gid://gitlab/Project/1', 'gid://gitlab/Project/2', 'gid://gitlab/Project/3'],
        triggers: [
          {
            triggerType: 'SAST_FALSE_POSITIVE',
            configuration: {
              triageAndRemediation: { sastFalsePositive: { severityLevel: 'HIGH' } },
            },
          },
          { triggerType: 'SAST_VULNERABILITY_RESOLUTION' },
        ],
      });
    });

    it('fetches the estimate for the group in Set mode', async () => {
      createEstimateComponent({
        areAllItemsSelected: true,
        hasModeStep: true,
        attachMode: ATTACH_MODE_SET,
      });
      await waitForPromises();

      expect(creditEstimateHandler).toHaveBeenCalledWith(
        expect.objectContaining({ projectIds: null }),
      );
    });

    it.each`
      attachMode                       | modeName
      ${ATTACH_MODE_FILL_PROFILE_GAPS} | ${'Fill gaps'}
      ${ATTACH_MODE_REPLACE}           | ${'Replace'}
    `('hides the estimate in $modeName mode', async ({ attachMode }) => {
      createEstimateComponent({ areAllItemsSelected: true, hasModeStep: true, attachMode });
      await waitForPromises();

      expect(creditEstimateHandler).not.toHaveBeenCalled();
      expect(findCreditEstimate().exists()).toBe(false);
    });

    it('shows the estimate without a mode step', async () => {
      createEstimateComponent({
        areAllItemsSelected: true,
        hasModeStep: false,
        attachMode: ATTACH_MODE_FILL_PROFILE_GAPS,
        handler: jest.fn().mockResolvedValue(creditEstimateResponse([['SAST_FALSE_POSITIVE', 5]])),
      });
      await waitForPromises();

      expect(creditEstimateHandler).toHaveBeenCalled();
      expect(findCreditEstimate().exists()).toBe(true);
    });

    it('hides the estimate while it loads', () => {
      createEstimateComponent({ handler: jest.fn().mockReturnValue(new Promise(() => {})) });

      expect(findCreditEstimate().exists()).toBe(false);
    });

    it('hides the estimate for a null result', async () => {
      createEstimateComponent();
      await waitForPromises();

      expect(findCreditEstimate().exists()).toBe(false);
      expect(findSummaryStats().classes()).toContain('gl-grid-cols-2');
    });

    it('hides the estimate for a selected subgroup', async () => {
      createEstimateComponent({
        selectedItems: [{ id: 'gid://gitlab/Group/5', name: 'Subgroup', __typename: 'Group' }],
      });
      await waitForPromises();

      expect(creditEstimateHandler).not.toHaveBeenCalled();
      expect(findCreditEstimate().exists()).toBe(false);
    });

    it('hides the estimate for projects with a subgroup', async () => {
      createEstimateComponent({
        selectedItems: [
          selectedItems[0],
          { id: 'gid://gitlab/Group/5', name: 'Subgroup', __typename: 'Group' },
        ],
      });
      await waitForPromises();

      expect(creditEstimateHandler).not.toHaveBeenCalled();
      expect(findCreditEstimate().exists()).toBe(false);
    });

    it('hides the estimate without showCreditEstimate', async () => {
      createComponent({ selectedItems, selectedProfiles: [triageProfile] });
      await waitForPromises();

      expect(creditEstimateHandler).not.toHaveBeenCalled();
    });
  });
});
