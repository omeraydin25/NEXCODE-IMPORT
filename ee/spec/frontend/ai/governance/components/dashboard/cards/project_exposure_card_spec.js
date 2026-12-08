import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useFakeDate } from 'helpers/fake_date';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import { visitUrl } from '~/lib/utils/url_utility';
import ProjectExposureCard from 'ee/ai/governance/components/dashboard/cards/project_exposure_card.vue';
import ProjectAvatar from '~/vue_shared/components/project_avatar.vue';
import getProjectExposureQuery from 'ee/ai/governance/graphql/queries/get_project_exposure.query.graphql';

jest.mock('~/lib/utils/url_utility', () => ({
  ...jest.requireActual('~/lib/utils/url_utility'),
  visitUrl: jest.fn(),
}));

Vue.use(VueApollo);

const projectNode = (id, sessionCount) => ({
  __typename: 'AiGovernanceProjectActivity',
  sessionCount,
  project: {
    __typename: 'Project',
    id: `gid://gitlab/Project/${id}`,
    name: `project-${id}`,
    fullPath: `acme/project-${id}`,
    nameWithNamespace: `Acme / project-${id}`,
    webUrl: `/acme/project-${id}`,
  },
});

const groupResponse = (nodes) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/1',
      aiGovernanceMetrics: {
        __typename: 'AiGovernanceMetrics',
        topProjects: nodes,
      },
    },
  },
});

const projectResponse = (nodes) => ({
  data: {
    project: {
      __typename: 'Project',
      id: 'gid://gitlab/Project/1',
      aiGovernanceMetrics: {
        __typename: 'AiGovernanceMetrics',
        topProjects: nodes,
      },
    },
  },
});

describe('ProjectExposureCard', () => {
  let wrapper;

  const createComponent = ({ provide = {}, props = {}, handler } = {}) => {
    const apolloProvider = createMockApollo([
      [getProjectExposureQuery, handler ?? jest.fn().mockResolvedValue(groupResponse([]))],
    ]);

    wrapper = mountExtended(ProjectExposureCard, {
      apolloProvider,
      propsData: props,
      provide: { groupFullPath: 'gitlab-duo', projectFullPath: null, ...provide },
    });
  };

  const findRows = () => wrapper.findAllByTestId('project-exposure-row');
  const findEmptyState = () => wrapper.findByTestId('empty-state');
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findViewAllLink = () => wrapper.findByTestId('view-all-link');

  it('shows the GA title with the GA layout', () => {
    createComponent({ provide: { aiGovernanceGaLayout: true } });

    expect(wrapper.find('h3').text()).toBe('Most active projects');
  });

  it.each`
    timeframe         | subtitle
    ${'LAST_7_DAYS'}  | ${'Last 7 days'}
    ${'LAST_30_DAYS'} | ${'Last 30 days'}
  `('shows "$subtitle" under the title with the GA layout', ({ timeframe, subtitle }) => {
    createComponent({ provide: { aiGovernanceGaLayout: true }, props: { timeframe } });

    expect(wrapper.findByTestId('panel-subtitle').text()).toBe(subtitle);
  });

  it('renders a row per ranked project', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([projectNode(201, 118), projectNode(202, 87)])),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(2);
  });

  it('skips ranked entries whose project cannot be resolved', async () => {
    const unresolved = {
      __typename: 'AiGovernanceProjectActivity',
      sessionCount: 9,
      project: null,
    };
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118), unresolved])),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(1);
    expect(findRows().at(0).text()).toContain('project-201');
  });

  it('maps the session count to the "N sessions" label', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
    });
    await waitForPromises();

    const top = findRows().at(0);
    expect(top.text()).toContain('project-201');
    expect(top.text()).toContain('118 sessions');
  });

  describe('row links', () => {
    useFakeDate(2026, 9, 19, 10);

    it.each([
      ['LAST_7_DAYS', '2026-10-12'],
      ['LAST_30_DAYS', '2026-09-19'],
    ])(
      'links each row to the audit report for that project full path over the %s window',
      async (timeframe, startTimeAfter) => {
        createComponent({
          props: { timeframe },
          handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
        });
        await waitForPromises();

        expect(findRows().at(0).attributes('href')).toBe(
          `?tab=agent-artifacts&projectPath=${encodeURIComponent('acme/project-201')}&startTimeAfter=${startTimeAfter}`,
        );
      },
    );

    it('carries the agent class it is given', async () => {
      createComponent({
        props: { agentClass: 'INTERNAL_DAP' },
        handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
      });
      await waitForPromises();

      expect(findRows().at(0).attributes('href')).toBe(
        `?tab=agent-artifacts&projectPath=${encodeURIComponent('acme/project-201')}&agentClass=INTERNAL_DAP&startTimeAfter=2026-10-12`,
      );
    });
  });

  describe('with the side panel', () => {
    useFakeDate(2026, 9, 19, 10);

    let openGovernancePanel;
    // Returns whether the card stopped the link, then stops it anyway, since jsdom cannot navigate.
    const clickRow = (init = {}) => {
      let preventedByCard;
      const stopNavigation = (event) => {
        preventedByCard = event.defaultPrevented;
        event.preventDefault();
      };

      wrapper.element.addEventListener('click', stopNavigation);
      findRows()
        .at(0)
        .element.dispatchEvent(
          new MouseEvent('click', { bubbles: true, cancelable: true, ...init }),
        );
      wrapper.element.removeEventListener('click', stopNavigation);

      return preventedByCard;
    };

    beforeEach(async () => {
      openGovernancePanel = jest.fn();
      createComponent({
        provide: { openGovernancePanel },
        props: { agentClass: 'EXTERNAL' },
        handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
      });
      await waitForPromises();
    });

    it('opens the Audit events panel on that project instead of following the link', () => {
      expect(clickRow()).toBe(true);
      expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
        filters: {
          projectPath: 'acme/project-201',
          agentClass: 'EXTERNAL',
          startTimeAfter: '2026-10-12',
        },
        title: 'project-201',
      });
    });

    it('follows the link when there is no panel to open, as with the flag off', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
      });
      await waitForPromises();

      expect(clickRow()).toBe(false);
    });

    it.each(['ctrlKey', 'metaKey', 'shiftKey'])(
      'follows the link on a click with %s, to open the tab elsewhere',
      (key) => {
        expect(clickRow({ [key]: true })).toBe(false);
        expect(openGovernancePanel).not.toHaveBeenCalled();
      },
    );
  });

  it('shows a loading state while the query is in flight', () => {
    createComponent({ handler: jest.fn().mockReturnValue(new Promise(() => {})) });

    expect(findViewAllLink().exists()).toBe(true);
    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(false);
  });

  it('shows the empty state when there are no projects', async () => {
    createComponent();
    await waitForPromises();

    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(true);
  });

  it('shows an error alert when the query fails', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('failed')) });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);
  });

  it('links "View all projects" to the audit events tab', async () => {
    createComponent();
    await waitForPromises();

    expect(findViewAllLink().attributes('href')).toBe('?tab=agent-artifacts');
  });

  it('defaults to the ALL agent class', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ agentClass: 'ALL' }));
  });

  it('segments the ranking by the agent class it is given', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ props: { agentClass: 'EXTERNAL' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ agentClass: 'EXTERNAL' }));
  });

  it('re-runs the query when the agent class changes', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ handler });
    await waitForPromises();

    await wrapper.setProps({ agentClass: 'INTERNAL_DAP' });
    await waitForPromises();

    expect(handler).toHaveBeenLastCalledWith(
      expect.objectContaining({ agentClass: 'INTERNAL_DAP' }),
    );
  });

  it('defaults to the LAST_7_DAYS timeframe', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ timeframe: 'LAST_7_DAYS' }));
  });

  it('scopes the ranking to the timeframe it is given', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ props: { timeframe: 'LAST_30_DAYS' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ timeframe: 'LAST_30_DAYS' }));
  });

  it('re-runs the query when the timeframe changes', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse([]));
    createComponent({ handler });
    await waitForPromises();

    await wrapper.setProps({ timeframe: 'LAST_30_DAYS' });
    await waitForPromises();

    expect(handler).toHaveBeenLastCalledWith(
      expect.objectContaining({ timeframe: 'LAST_30_DAYS' }),
    );
  });

  it('uses the project-level query in project mode', async () => {
    const handler = jest.fn().mockResolvedValue(projectResponse([projectNode(201, 5)]));
    createComponent({ provide: { projectFullPath: 'gitlab-duo/test' }, handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({ projectFullPath: 'gitlab-duo/test', isProject: true }),
    );
    expect(findRows()).toHaveLength(1);
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const CARD_LINK_EVENT = 'click_card_link_on_ai_governance_dashboard';

    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
      });
      await waitForPromises();
    });

    it('marks each row as a card link click on the project exposure card', () => {
      expect(findRows().at(0).attributes()).toMatchObject({
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'project_exposure',
        'data-event-property': 'row',
      });
    });

    it('marks the view-all link as a card link click on the project exposure card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': CARD_LINK_EVENT,
        'data-event-label': 'project_exposure',
        'data-event-property': 'view_all',
      });
    });

    it('tracks a row click', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="project-exposure-row"]');

      expect(trackEventSpy).toHaveBeenCalledWith(CARD_LINK_EVENT, {
        label: 'project_exposure',
        property: 'row',
      });
    });
  });

  describe('table in the GA layout', () => {
    useFakeDate(2026, 9, 19, 10);

    const findTable = () => wrapper.findByTestId('project-exposure-table');
    const findLinks = () => wrapper.findAllByTestId('project-exposure-link');

    const createGaComponent = async (provide = {}) => {
      createComponent({
        provide: { aiGovernanceGaLayout: true, ...provide },
        props: { agentClass: 'EXTERNAL' },
        handler: jest
          .fn()
          .mockResolvedValue(groupResponse([projectNode(201, 1180), projectNode(202, 87)])),
      });
      await waitForPromises();
    };

    it('renders a table with a header in place of the list rows', async () => {
      await createGaComponent();

      expect(
        findTable()
          .findAll('thead th')
          .wrappers.map((th) => th.text()),
      ).toEqual(['Project', 'Sessions']);
      expect(findTable().findAll('tbody tr')).toHaveLength(2);
      expect(findRows()).toHaveLength(0);
    });

    it('shows each project with its avatar, name and session count', async () => {
      await createGaComponent();

      const cells = findTable().findAll('tbody tr').at(0).findAll('th, td');
      expect(cells.at(0).find('[data-testid="project-exposure-link"]').text()).toBe('project-201');
      expect(cells.at(1).text()).toBe('1,180');
      expect(wrapper.findComponent(ProjectAvatar).props()).toMatchObject({
        projectId: 'gid://gitlab/Project/201',
        projectName: 'project-201',
        size: 16,
        alt: '',
      });
    });

    it('links the project name to its audit report, tracked as a row click', async () => {
      await createGaComponent();

      expect(findLinks().at(0).attributes()).toMatchObject({
        href: `?tab=agent-artifacts&projectPath=${encodeURIComponent('acme/project-201')}&agentClass=EXTERNAL&startTimeAfter=2026-10-12`,
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'project_exposure',
        'data-event-property': 'row',
      });
    });

    it('opens the Audit events panel on that project from its name', async () => {
      const openGovernancePanel = jest.fn();
      await createGaComponent({ openGovernancePanel });

      await findLinks().at(0).trigger('click');

      expect(openGovernancePanel).toHaveBeenCalledWith('audit-events', {
        filters: {
          projectPath: 'acme/project-201',
          agentClass: 'EXTERNAL',
          startTimeAfter: '2026-10-12',
        },
        title: 'project-201',
      });
    });

    it('keeps the list rows without the GA layout', async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(groupResponse([projectNode(201, 118)])),
      });
      await waitForPromises();

      expect(findTable().exists()).toBe(false);
      expect(findRows()).toHaveLength(1);
    });

    describe('clicking a row', () => {
      const { bindInternalEventDocument } = useMockInternalEventsTracking();
      const projectHref = `?tab=agent-artifacts&projectPath=${encodeURIComponent('acme/project-201')}&agentClass=EXTERNAL&startTimeAfter=2026-10-12`;
      const findFirstRow = () => findTable().findAll('tbody tr').at(0);
      const clickRow = (options) => findFirstRow().findAll('td').at(0).trigger('click', options);

      it('opens the Audit events panel on that project from anywhere on the row, tracked', async () => {
        const openGovernancePanel = jest.fn();
        await createGaComponent({ openGovernancePanel });
        const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

        await clickRow();

        expect(openGovernancePanel).toHaveBeenCalledWith(
          'audit-events',
          expect.objectContaining({ title: 'project-201' }),
        );
        expect(trackEventSpy).toHaveBeenCalledWith(
          'click_card_link_on_ai_governance_dashboard',
          { label: 'project_exposure', property: 'row' },
          undefined,
        );
        expect(visitUrl).not.toHaveBeenCalled();
      });

      it('opens the audit report in a new tab on a modified click', async () => {
        const openGovernancePanel = jest.fn();
        await createGaComponent({ openGovernancePanel });

        await clickRow({ shiftKey: true });

        expect(openGovernancePanel).not.toHaveBeenCalled();
        expect(visitUrl).toHaveBeenCalledWith(projectHref, true);
      });

      it('follows the audit report link without the side panel', async () => {
        await createGaComponent();

        await clickRow();

        expect(visitUrl).toHaveBeenCalledWith(projectHref, false);
      });

      it('makes the row the one keyboard stop, described as opening the details', async () => {
        await createGaComponent();

        const hint = wrapper.find(`#${findFirstRow().attributes('aria-describedby')}`);
        expect(findFirstRow().attributes('tabindex')).toBe('0');
        expect(findLinks().at(0).attributes('tabindex')).toBe('-1');
        expect(hint.text()).toBe('Opens the details');
      });
    });
  });
});
