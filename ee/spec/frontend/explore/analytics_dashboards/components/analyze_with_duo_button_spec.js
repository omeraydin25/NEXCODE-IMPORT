import { parse } from 'yaml';
import { shallowMount } from '@vue/test-utils';
import AnalyzeWithDuoButton from 'ee/explore/analytics_dashboards/components/analyze_with_duo_button.vue';
import OpenAgenticChatButton from 'ee/ai/shared/widgets/open_agentic_chat_button.vue';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import {
  CHART_STYLER_INJECTION_KEY,
  createStyler,
} from '~/explore/analytics_dashboards/components/visualizations/chart_styles';
import { setDuoChatContext } from 'ee/ai/duo_chat_host';

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('ee/ai/duo_chat_host');

describe('AnalyzeWithDuoButton', () => {
  let wrapper;

  const glqlPanel = (title, glql) => ({ title, visualization: { data: { query: { glql } } } });

  const defaultProps = {
    filters: {
      groups: ['group/dev'],
      projects: [],
      dateRangeOption: 'custom',
      startDate: new Date(Date.UTC(2026, 7, 11)),
      endDate: new Date(Date.UTC(2026, 8, 10)),
    },
    panels: [
      glqlPanel(
        'Total users',
        'mode: analytics\nquery: type = AiUsageEvent and timestamp >= "%{startDate}" and timestamp <= "%{endDate}"\n',
      ),
      { title: 'A section', section: { title: 'Users' } },
      { title: 'Legacy panel', visualization: 'stored_visualization_slug' },
    ],
    configPrompts: ['How is this scope adopting Duo?', 'List the top projects.'],
  };

  const createComponent = (props = defaultProps, { provide = {} } = {}) => {
    wrapper = shallowMount(AnalyzeWithDuoButton, {
      propsData: props,
      provide,
    });
  };

  const findChatButton = () => wrapper.findComponent(OpenAgenticChatButton);
  // The dashboard context the button last sent to the chat.
  const sentContext = () => {
    const [category, content] = setDuoChatContext.mock.calls.at(-1);

    expect(category).toBe('dashboard_context');
    return content;
  };

  beforeEach(() => {
    window.gon = { current_user_id: 7 };
  });

  it('renders the agentic chat button labelled "Analyze with Duo"', () => {
    createComponent();

    expect(findChatButton().props('buttonText')).toBe('Analyze with Duo');
  });

  it('preselects the Data Analyst agent', () => {
    createComponent();

    expect(findChatButton().props('agent')).toEqual({ name: 'Data Analyst' });
  });

  it('uses the tanuki-ai icon', () => {
    createComponent();

    expect(findChatButton().props('icon')).toBe('tanuki-ai');
  });

  it('uses the primary confirm button style', () => {
    createComponent();

    expect(findChatButton().props('buttonOptions')).toEqual({ variant: 'confirm' });
  });

  it('keeps the confirm button style on a classic dashboard', () => {
    createComponent(defaultProps, {
      provide: { [CHART_STYLER_INJECTION_KEY]: createStyler('classic') },
    });

    expect(findChatButton().props('buttonOptions')).toEqual({ variant: 'confirm' });
  });

  it('switches to the brand ring on a modern dashboard', () => {
    createComponent(defaultProps, {
      provide: { [CHART_STYLER_INJECTION_KEY]: createStyler('modern') },
    });

    expect(findChatButton().props('buttonOptions')).toEqual({ class: 'duo-analyze-button' });
  });

  it('binds the session to the current user', () => {
    createComponent();

    expect(findChatButton().props('resourceId')).toBe('gid://gitlab/User/7');
  });

  it('sets a welcome message about analyzing the dashboard data', () => {
    createComponent();

    expect(findChatButton().props('welcomeMessage')).toBe(
      'Ask me about the data on this dashboard.',
    );
  });

  describe('predefined prompts', () => {
    it('offers the config-defined prompts as written', () => {
      createComponent();

      expect(findChatButton().props('predefinedPrompts')).toEqual(defaultProps.configPrompts);
    });

    it('tracks each prompt by its own text', () => {
      createComponent();

      expect(findChatButton().props('predefinedPromptTrackingLabels')).toEqual(
        defaultProps.configPrompts,
      );
    });
  });

  describe('dashboard context', () => {
    it('sends the context to the chat when mounted and clears it when destroyed', () => {
      createComponent();

      expect(setDuoChatContext).toHaveBeenCalledTimes(1);
      expect(sentContext()).not.toBe(null);

      wrapper.destroy();

      expect(setDuoChatContext).toHaveBeenLastCalledWith('dashboard_context', null);
    });

    it('sends the context again when the filters change', async () => {
      createComponent();

      await wrapper.setProps({
        filters: { ...defaultProps.filters, projects: ['group/ops/api'] },
      });

      expect(setDuoChatContext).toHaveBeenCalledTimes(2);
      expect(sentContext().dashboard_scope).toEqual({
        groups: ['group/dev'],
        projects: ['group/ops/api'],
      });
    });

    it('resolves the current scope, date ranges and panel queries', () => {
      createComponent();

      const content = sentContext();

      expect(content.dashboard_scope).toEqual({ groups: ['group/dev'], projects: [] });
      expect(content.date_range).toEqual({
        option: 'custom',
        start_date: '2026-08-11',
        end_date: '2026-09-10',
        previous: {
          start_date: '2026-07-11',
          end_date: '2026-08-10',
        },
      });
      expect(content.panels).toEqual([
        {
          title: 'Total users',
          glql: 'mode: analytics\nquery: type = AiUsageEvent and timestamp >= "2026-08-11" and timestamp <= "2026-09-10" and group = "group/dev"\n',
        },
      ]);
    });

    it.each`
      form        | glql
      ${'inline'} | ${'query: type = DuoWorkflow and created >= "%{startDate}"\n'}
      ${'quoted'} | ${'query: "type = DuoWorkflow and created >= \\"%{startDate}\\""\n'}
      ${'folded'} | ${'query: >\n  type = DuoWorkflow\n  and created >= "%{startDate}"\n'}
    `('scopes a $form panel query', ({ glql }) => {
      createComponent({ ...defaultProps, panels: [glqlPanel('Sessions', glql)] });

      expect(parse(sentContext().panels[0].glql).query).toBe(
        'type = DuoWorkflow and created >= "2026-08-11" and group = "group/dev"',
      );
    });

    it('keeps the rest of the panel block as it was', () => {
      createComponent({
        ...defaultProps,
        panels: [
          glqlPanel(
            'Sessions',
            'display: stat\nmode: analytics\nquery: type = DuoWorkflow\nmetrics: usersCount\n',
          ),
        ],
      });

      expect(sentContext().panels[0].glql).toBe(
        'display: stat\nmode: analytics\nquery: type = DuoWorkflow and group = "group/dev"\nmetrics: usersCount\n',
      );
    });

    it.each(['yes', 'on', '2026-01-01', '1:30', '1_000'])(
      'quotes %p, which the GLQL API reads as YAML 1.1',
      (title) => {
        createComponent({
          ...defaultProps,
          panels: [glqlPanel('Sessions', `title: '${title}'\nquery: type = DuoWorkflow\n`)],
        });

        expect(sentContext().panels[0].glql).toBe(
          `title: '${title}'\nquery: type = DuoWorkflow and group = "group/dev"\n`,
        );
      },
    );

    it('writes the keys of a `<<` merge in place of an alias', () => {
      createComponent({
        ...defaultProps,
        panels: [
          glqlPanel(
            'Sessions',
            'base: &base\n  display: stat\n<<: *base\nquery: type = DuoWorkflow\n',
          ),
        ],
      });

      expect(sentContext().panels[0].glql).toBe(
        'base:\n  display: stat\ndisplay: stat\nquery: type = DuoWorkflow and group = "group/dev"\n',
      );
    });

    it("writes the date range into a dateField panel's query, ahead of the scope", () => {
      createComponent({
        ...defaultProps,
        panels: [
          {
            title: 'Reviews requested',
            visualization: {
              data: {
                query: {
                  glql: 'mode: analytics\nquery: type = AiUsageEvent and event = "request_review"\n',
                  dateField: 'timestamp',
                },
              },
            },
          },
        ],
      });

      expect(sentContext().panels[0].glql).toBe(
        'mode: analytics\nquery: type = AiUsageEvent and event = "request_review" and timestamp >= "2026-08-11" and timestamp <= "2026-09-10" and group = "group/dev"\n',
      );
    });

    describe('with a panel that extends to the previous period', () => {
      beforeEach(() => {
        createComponent({
          ...defaultProps,
          panels: [
            {
              title: 'New vs returning',
              visualization: {
                data: {
                  query: {
                    glql: 'query: type = DuoWorkflow\ndimensions: created(granularity="%{rangeDays}d", origin="%{startDate}")\n',
                    dateField: 'created',
                    extendToPreviousPeriod: true,
                  },
                },
              },
            },
          ],
        });
      });

      it('opens the date range written into the query at the previous period', () => {
        expect(parse(sentContext().panels[0].glql).query).toBe(
          'type = DuoWorkflow and created >= "2026-07-11" and created <= "2026-09-10" and group = "group/dev"',
        );
      });

      it('starts the interpolated date range there too, with the length of the selected range', () => {
        expect(parse(sentContext().panels[0].glql).dimensions).toBe(
          'created(granularity="31d", origin="2026-07-11")',
        );
      });
    });

    describe.each`
      form             | glql                                               | expectedMode
      ${'frontmatter'} | ${'---\nmode: analytics\n---\ntype = DuoWorkflow'} | ${'analytics'}
      ${'bare query'}  | ${'type = DuoWorkflow'}                            | ${undefined}
    `('scopes a $form panel the GLQL API accepts', ({ glql, expectedMode }) => {
      beforeEach(() => {
        createComponent({
          ...defaultProps,
          panels: [
            glqlPanel('Total users', defaultProps.panels[0].visualization.data.query.glql),
            glqlPanel('Sessions', glql),
          ],
        });
      });

      it('still renders the button', () => {
        expect(findChatButton().exists()).toBe(true);
      });

      it('shares the panel as a query block with the scope applied', () => {
        const sessions = sentContext().panels.find(({ title }) => title === 'Sessions');

        expect(sessions).toBeDefined();
        const parsed = parse(sessions.glql);

        expect(parsed.query).toBe('type = DuoWorkflow and group = "group/dev"');
        expect(parsed.mode).toBe(expectedMode);
        expect(Sentry.captureException).not.toHaveBeenCalled();
      });

      it('does not invent a default display the panel did not set', () => {
        const sessions = sentContext().panels.find(({ title }) => title === 'Sessions');

        expect(sessions).toBeDefined();
        expect(sessions.glql).not.toMatch(/(?:^|\n)display\s*:/);
      });
    });

    describe.each`
      reason                             | glql
      ${'invalid frontmatter'}           | ${'---\ntitle: [\n---\ntype = DuoWorkflow'}
      ${'frontmatter that is not a map'} | ${'---\nanalytics\n---\ntype = DuoWorkflow'}
      ${'a whitespace-only query'}       | ${"query: '   '"}
    `('with a panel that cannot be scoped because of $reason', ({ glql }) => {
      beforeEach(() => {
        createComponent({
          ...defaultProps,
          panels: [
            glqlPanel('Total users', defaultProps.panels[0].visualization.data.query.glql),
            glqlPanel('Sessions', glql),
          ],
        });
      });

      it('shares the other panels without it', () => {
        expect(sentContext().panels.map(({ title }) => title)).toEqual(['Total users']);
      });

      it('reports the error to Sentry with the panel title', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(expect.any(Error), {
          extra: { panel: 'Sessions' },
        });
      });
    });

    it('keeps a display the panel set', () => {
      createComponent({
        ...defaultProps,
        panels: [glqlPanel('Sessions', '---\ndisplay: table\n---\ntype = DuoWorkflow')],
      });

      expect(parse(sentContext().panels[0].glql).display).toBe('table');
    });

    it('scopes a bare query that is not valid YAML', () => {
      createComponent({
        ...defaultProps,
        panels: [
          glqlPanel(
            'Sessions',
            'type = Issue and label = "priority: high" and milestone = "Sprint: 1"',
          ),
        ],
      });

      expect(parse(sentContext().panels[0].glql).query).toBe(
        'type = Issue and label = "priority: high" and milestone = "Sprint: 1" and group = "group/dev"',
      );
      expect(Sentry.captureException).not.toHaveBeenCalled();
    });

    it('shares a query that YAML parses as a map, the way the GLQL API reads it', () => {
      createComponent({
        ...defaultProps,
        panels: [glqlPanel('Sessions', 'type = Issue and label = "priority: high"')],
      });

      expect(parse(sentContext().panels[0].glql).query).toBe(
        'type = Issue and label = "priority: high" and group = "group/dev"',
      );
    });

    it('fills the same placeholders the dashboard fills before a panel runs', () => {
      createComponent({
        ...defaultProps,
        panels: [
          glqlPanel(
            'New vs returning',
            'query: type = DuoWorkflow and created >= "%{startDate}"\ndimensions: created(%{dynamicGranularity}), created(granularity="%{rangeDays}d")\n',
          ),
        ],
      });

      expect(parse(sentContext().panels[0].glql)).toEqual({
        query: 'type = DuoWorkflow and created >= "2026-08-11" and group = "group/dev"',
        dimensions: 'created(daily), created(granularity="31d")',
      });
    });

    it("shares each panel's tooltip description", () => {
      createComponent({
        ...defaultProps,
        panels: [
          {
            ...glqlPanel('Active projects', 'query: type = DuoWorkflow\n'),
            tooltip: { description: 'Sessions not scoped to a project are not counted.' },
          },
        ],
      });

      expect(sentContext().panels[0].description).toBe(
        'Sessions not scoped to a project are not counted.',
      );
    });

    it('instructs the agent to say when the data is not available', () => {
      createComponent();

      const content = sentContext();

      expect(content.additional_instructions).toContain(
        'If none of your tools can return the data the question needs, say that it is not available.',
      );
      expect(content.additional_instructions).toContain(
        'If a result is cut off by a row limit, say that the list is incomplete.',
      );
    });

    it('instructs the agent how to query the previous period and report numbers', () => {
      createComponent();

      const content = sentContext();

      expect(content.additional_instructions).toContain(
        'To compare a total with the previous period, run the same panel query again with the dates in `date_range.previous`.',
      );
      expect(content.additional_instructions).toContain(
        'compare each date bucket with the one before it, so they need a date dimension',
      );
      expect(content.additional_instructions).toContain(
        'If a query returns an error, fix it and run it again, or say that the number is not available.',
      );
      expect(content.additional_instructions).toContain(
        'Only report numbers that a query in this conversation returned, or that you calculated from them',
      );
    });

    it('instructs the agent how to rank and check results', () => {
      createComponent();

      const content = sentContext();

      expect(content.additional_instructions).toContain(
        'When ranking by a field, leave out rows with no value for it unless the user asks for them',
      );
      expect(content.additional_instructions).toContain(
        'If the question states something about the data, check it against the data first',
      );
      expect(content.additional_instructions).toContain(
        'Sort ranked results the way the question asks',
      );
      expect(content.additional_instructions).toContain(
        'To count items such as projects or users, use a count metric',
      );
    });

    it('instructs the agent to prefer the panel queries', () => {
      createComponent();

      const content = sentContext();

      expect(content.additional_instructions).toContain(
        'Use the panel queries above as your primary data source',
      );
      expect(content.additional_instructions).toContain(
        "reuse that panel's filters verbatim, change only the aggregation, and mention which panel query you used",
      );
    });

    it.each`
      scope                                | groups                       | projects                              | clause
      ${'a single group'}                  | ${['group/dev']}             | ${[]}                                 | ${'group = "group/dev"'}
      ${'a single project'}                | ${[]}                        | ${['group/ops/api']}                  | ${'project = "group/ops/api"'}
      ${'several groups'}                  | ${['group/dev', 'group/qa']} | ${[]}                                 | ${'group in ("group/dev", "group/qa")'}
      ${'several projects from one group'} | ${[]}                        | ${['group/ops/api', 'group/ops/web']} | ${'project in ("group/ops/api", "group/ops/web")'}
      ${'a group and a project'}           | ${['group/dev']}             | ${['group/ops/api']}                  | ${'group in ("group/dev") and project in ("group/ops/api")'}
    `('scopes the panel queries to $scope', ({ groups, projects, clause }) => {
      createComponent({
        ...defaultProps,
        filters: { ...defaultProps.filters, groups, projects },
      });

      expect(parse(sentContext().panels[0].glql).query).toBe(
        `type = AiUsageEvent and timestamp >= "2026-08-11" and timestamp <= "2026-09-10" and ${clause}`,
      );
    });

    it('shares every selected group and project as the scope', () => {
      createComponent({
        ...defaultProps,
        filters: {
          ...defaultProps.filters,
          groups: ['group/dev', 'group/qa'],
          projects: ['group/ops/api'],
        },
      });

      expect(sentContext().dashboard_scope).toEqual({
        groups: ['group/dev', 'group/qa'],
        projects: ['group/ops/api'],
      });
    });

    it('scopes the panel queries to the current organization', () => {
      createComponent({
        ...defaultProps,
        filters: { ...defaultProps.filters, groups: [], projects: [], organization: true },
      });

      expect(parse(sentContext().panels[0].glql).query).toBe(
        'type = AiUsageEvent and timestamp >= "2026-08-11" and timestamp <= "2026-09-10" and organization = ""',
      );
    });

    it('shares the organization as the scope', () => {
      createComponent({
        ...defaultProps,
        filters: { ...defaultProps.filters, groups: [], projects: [], organization: true },
      });

      expect(sentContext().dashboard_scope).toEqual({
        groups: [],
        projects: [],
        organization: true,
      });
    });

    it('sends no context while the button is hidden', () => {
      createComponent({ ...defaultProps, filters: { ...defaultProps.filters, groups: [] } });

      expect(sentContext()).toBe(null);
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    it.each`
      scope                    | groups           | projects             | organization | label
      ${'groups'}              | ${['group/dev']} | ${[]}                | ${false}     | ${'group'}
      ${'projects'}            | ${[]}            | ${['group/ops/api']} | ${false}     | ${'project'}
      ${'groups and projects'} | ${['group/dev']} | ${['group/ops/api']} | ${false}     | ${'mixed'}
      ${'the organization'}    | ${[]}            | ${[]}                | ${true}      | ${'organization'}
    `('labels a click on $scope as $label', ({ groups, projects, organization, label }) => {
      createComponent({
        ...defaultProps,
        filters: { ...defaultProps.filters, groups, projects, organization },
      });
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findChatButton().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith(
        'click_analyze_with_duo_on_analytics_dashboard',
        { label, value: 1 },
        undefined,
      );
    });
  });

  describe.each`
    scenario                                 | overrides
    ${'no namespace is selected'}            | ${{ filters: { groups: [], projects: [] } }}
    ${'the dashboard has no GLQL panels'}    | ${{ panels: [{ title: 'Metric panel', visualization: 'ai_impact_over_time' }] }}
    ${'the dashboard configures no prompts'} | ${{ configPrompts: [] }}
  `('when $scenario', ({ overrides }) => {
    it('renders nothing', () => {
      createComponent({ ...defaultProps, ...overrides });

      expect(findChatButton().exists()).toBe(false);
    });
  });

  describe('when there is no signed-in user', () => {
    it('renders nothing instead of throwing', () => {
      window.gon = {};

      createComponent();

      expect(findChatButton().exists()).toBe(false);
    });
  });
});
