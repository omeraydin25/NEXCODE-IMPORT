import { nextTick } from 'vue';
import { GlFilteredSearch } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import setWindowLocation from 'helpers/set_window_location_helper';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import AgentArtifactsFilteredSearch from 'ee/agent_artifacts/components/agent_artifacts_filtered_search.vue';
import ToolNameToken from 'ee/agent_artifacts/components/tokens/tool_name_token.vue';
import { OPERATORS_IS } from '~/vue_shared/components/filtered_search_bar/constants';

describe('AgentArtifactsFilteredSearch', () => {
  let wrapper;

  const createComponent = ({ provide = {}, props = {} } = {}) => {
    wrapper = shallowMountExtended(AgentArtifactsFilteredSearch, {
      propsData: props,
      provide: {
        groupId: null,
        groupFullPath: null,
        projectFullPath: null,
        clickHouseEnabled: true,
        glFeatures: {
          aiGovernanceSessionsApi: true,
          aiGovernanceAuditEventsFilters: true,
          aiGovernanceToolRiskFilter: true,
        },
        ...provide,
      },
    });
  };

  const findFilteredSearch = () => wrapper.findComponent(GlFilteredSearch);

  beforeEach(() => {
    createComponent();
  });

  it('renders GlFilteredSearch component', () => {
    expect(findFilteredSearch().exists()).toBe(true);
  });

  it('asks to filter sessions in the search box', () => {
    expect(findFilteredSearch().props('placeholder')).toBe('Filter sessions');
  });

  describe('available tokens', () => {
    const tokenTypes = () =>
      findFilteredSearch()
        .props('availableTokens')
        .map((token) => token.type);

    it('shows the date, triggered-by, tool, tool action, agent class, flow type and agent tokens in project mode', () => {
      createComponent({ provide: { projectFullPath: 'g/p' } });

      expect(tokenTypes()).toEqual([
        'startTimeAfter',
        'startTimeBefore',
        'triggeredByUserId',
        'toolName',
        'toolRisk',
        'agentClass',
        'flowType',
        'agentType',
      ]);
    });

    it('shows the project token as well in group mode', () => {
      createComponent({ provide: { groupId: 'gid://gitlab/Group/1' } });

      expect(tokenTypes()).toEqual([
        'startTimeAfter',
        'startTimeBefore',
        'projectPath',
        'triggeredByUserId',
        'toolName',
        'toolRisk',
        'agentClass',
        'flowType',
        'agentType',
      ]);
    });

    it('hides the flow type token when the aiGovernanceSessionsApi flag is disabled', () => {
      createComponent({ provide: { glFeatures: { aiGovernanceSessionsApi: false } } });

      expect(tokenTypes()).not.toContain('flowType');
    });

    it.each`
      description                  | glFeatures
      ${'the sessions API is off'} | ${{ aiGovernanceSessionsApi: false, aiGovernanceAuditEventsFilters: true, aiGovernanceToolRiskFilter: true }}
      ${'the filters flag is off'} | ${{ aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false, aiGovernanceToolRiskFilter: true }}
    `('hides the tool and tool action tokens when $description', ({ glFeatures }) => {
      createComponent({ provide: { glFeatures } });

      expect(tokenTypes()).not.toContain('toolName');
      expect(tokenTypes()).not.toContain('toolRisk');
    });

    it('keeps the tool token but hides the tool action token when the tool risk flag is off', () => {
      createComponent({
        provide: {
          glFeatures: {
            aiGovernanceSessionsApi: true,
            aiGovernanceAuditEventsFilters: true,
            aiGovernanceToolRiskFilter: false,
          },
        },
      });

      expect(tokenTypes()).toContain('toolName');
      expect(tokenTypes()).not.toContain('toolRisk');
    });

    it('hides the tool and tool action tokens without ClickHouse, since the backend rejects them', () => {
      createComponent({ provide: { clickHouseEnabled: false } });

      expect(tokenTypes()).not.toContain('toolName');
      expect(tokenTypes()).not.toContain('toolRisk');
    });

    it('offers the tool actions the Tool calls by action card shows, with = only, once per search', () => {
      const token = findFilteredSearch()
        .props('availableTokens')
        .find((t) => t.type === 'toolRisk');

      expect(token.title).toBe('Tool action');
      expect(token.operators.map(({ value }) => value)).toEqual(['=']);
      expect(token.unique).toBe(true);
      expect(token.options).toEqual([
        { value: 'READ', title: 'Read' },
        { value: 'WRITE', title: 'Write' },
        { value: 'DESTROY', title: 'Destructive' },
        { value: 'UNCLASSIFIED', title: 'Unclassified' },
      ]);
    });

    it('offers the tool token with = only, once per search', () => {
      const token = findFilteredSearch()
        .props('availableTokens')
        .find((t) => t.type === 'toolName');

      expect(token.token).toBe(ToolNameToken);
      expect(token.operators.map(({ value }) => value)).toEqual(['=']);
      expect(token.unique).toBe(true);
    });

    it('offers the dashboard agent classes on the agent class token, with = only', () => {
      const token = findFilteredSearch()
        .props('availableTokens')
        .find((t) => t.type === 'agentClass');

      expect(token.options).toEqual([
        { value: 'INTERNAL_DAP', title: 'DAP' },
        { value: 'EXTERNAL', title: 'Connected' },
      ]);
      expect(token.operators.map(({ value }) => value)).toEqual(['=']);
      expect(token.unique).toBe(true);
    });

    it('offers a free-text flow type token, with = and !=', () => {
      const token = findFilteredSearch()
        .props('availableTokens')
        .find((t) => t.type === 'flowType');

      expect(token).toMatchObject({ title: 'Flow type', icon: 'flow-ai', unique: true });
      expect(token.options).toBeUndefined();
      expect(token.operators.map(({ value }) => value)).toEqual(['=', '!=']);
    });

    it('offers the connected agent types and the GitLab MCP server, without GitLab Duo', () => {
      const token = findFilteredSearch()
        .props('availableTokens')
        .find((t) => t.type === 'agentType');

      expect(token.operators).toEqual(OPERATORS_IS);
      expect(token.options).toEqual([
        { value: 'claude-code', title: 'Claude' },
        { value: 'claude-ai', title: 'Claude.ai' },
        { value: 'cursor', title: 'Cursor' },
        { value: 'opencode', title: 'OpenCode' },
        { value: 'codex', title: 'Codex' },
        { value: 'unknown', title: 'GitLab MCP server' },
      ]);
    });

    it.each`
      description                  | glFeatures
      ${'the sessions API is off'} | ${{ aiGovernanceSessionsApi: false, aiGovernanceAuditEventsFilters: true }}
      ${'the filters flag is off'} | ${{ aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false }}
    `('hides the agent token when $description', ({ glFeatures }) => {
      createComponent({ provide: { glFeatures } });

      const types = findFilteredSearch()
        .props('availableTokens')
        .map((t) => t.type);

      expect(types).not.toContain('agentType');
    });

    describe('triggeredByUserId token config', () => {
      it('uses groupFullPath as fullPath in group mode', () => {
        createComponent({
          provide: { groupId: 'gid://gitlab/Group/1', groupFullPath: 'my-group' },
        });

        const token = findFilteredSearch()
          .props('availableTokens')
          .find((t) => t.type === 'triggeredByUserId');

        expect(token.fullPath).toBe('my-group');
        expect(token.isProject).toBe(false);
      });

      it('uses projectFullPath as fullPath in project mode', () => {
        createComponent({ provide: { projectFullPath: 'my-group/my-project' } });

        const token = findFilteredSearch()
          .props('availableTokens')
          .find((t) => t.type === 'triggeredByUserId');

        expect(token.fullPath).toBe('my-group/my-project');
        expect(token.isProject).toBe(true);
      });

      it('sets valueField to id', () => {
        createComponent();

        const token = findFilteredSearch()
          .props('availableTokens')
          .find((t) => t.type === 'triggeredByUserId');

        expect(token.valueField).toBe('id');
      });

      it('sets defaultUsers to empty array', () => {
        createComponent();

        const token = findFilteredSearch()
          .props('availableTokens')
          .find((t) => t.type === 'triggeredByUserId');

        expect(token.defaultUsers).toEqual([]);
      });
    });
  });

  describe('handleSubmit', () => {
    it('blurs the active token input so the token completes', () => {
      const input = document.createElement('input');
      input.classList.add('gl-filtered-search-token-segment-input');
      findFilteredSearch().element.appendChild(input);
      jest.spyOn(input, 'blur');

      findFilteredSearch().vm.$emit('submit');

      expect(input.blur).toHaveBeenCalled();
    });

    it('emits filter event with variables for = operator', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'name',
          value: {
            data: 'False Positive Detection',
            operator: '=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        name: 'False Positive Detection',
      });
    });

    it('emits filter event with not variables for != operator', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'name',
          value: {
            data: 'Code Review Assistant',
            operator: '!=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        not: {
          name: 'Code Review Assistant',
        },
      });
    });

    it('handles multiple filters with mixed operators', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'name',
          value: {
            data: 'Agent 1',
            operator: '=',
          },
        },
        {
          type: 'status',
          value: {
            data: 'active',
            operator: '!=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        name: 'Agent 1',
        not: {
          status: 'active',
        },
      });
    });

    it('ignores filters without value data', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'name',
          value: {},
        },
        {
          type: 'status',
          value: {
            data: 'active',
            operator: '=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        status: 'active',
      });
    });

    it('emits empty object when no filters applied', () => {
      findFilteredSearch().vm.$emit('input', []);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({});
    });

    it('routes triggeredByUserId with = operator to triggeredByUserId variable', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'triggeredByUserId',
          value: {
            data: 'gid://gitlab/User/42',
            operator: '=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        triggeredByUserId: 'gid://gitlab/User/42',
      });
    });

    it('routes triggeredByUserId with != operator to not.triggeredByUserId variable', () => {
      findFilteredSearch().vm.$emit('input', [
        {
          type: 'triggeredByUserId',
          value: {
            data: 'gid://gitlab/User/42',
            operator: '!=',
          },
        },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        not: {
          triggeredByUserId: 'gid://gitlab/User/42',
        },
      });
    });

    it.each`
      operator | expected
      ${'='}   | ${{ flowType: 'chat' }}
      ${'!='}  | ${{ not: { flowType: 'chat' } }}
    `('emits flowType as $expected for the $operator operator', ({ operator, expected }) => {
      findFilteredSearch().vm.$emit('input', [
        { type: 'flowType', value: { data: 'chat', operator } },
      ]);

      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')[0][0]).toEqual(expected);
    });
  });

  describe('when clearing filter', () => {
    it('emits filter event with empty object when clear is clicked', () => {
      findFilteredSearch().vm.$emit('clear');

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(wrapper.emitted('filter')[0][0]).toEqual({});
    });
  });

  describe('seeding from the URL', () => {
    it('pre-applies known filter params from the query string on load', async () => {
      setWindowLocation(
        '?tab=agent-artifacts&triggeredByUserId=gid://gitlab/User/7&projectPath=g/p&toolName=Bash&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
      );
      createComponent({ provide: { groupId: 'gid://gitlab/Group/1' } });

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'triggeredByUserId', value: { data: 'gid://gitlab/User/7', operator: '=' } },
        { type: 'projectPath', value: { data: 'g/p', operator: '=' } },
        { type: 'toolName', value: { data: 'Bash', operator: '=' } },
        { type: 'startTimeAfter', value: { data: '2026-10-12', operator: '=' } },
        { type: 'agentClass', value: { data: 'EXTERNAL', operator: '=' } },
      ]);

      // The filter is emitted after the initial render so the table applies it.
      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        triggeredByUserId: 'gid://gitlab/User/7',
        projectPath: 'g/p',
        toolName: 'Bash',
        startTimeAfter: '2026-10-12',
        agentClass: 'EXTERNAL',
      });
    });

    it('skips a URL filter type whose token is unavailable in the current mode', async () => {
      setWindowLocation(
        '?tab=agent-artifacts&triggeredByUserId=gid://gitlab/User/7&projectPath=g/p',
      );
      // Project mode has no projectPath token, so only triggeredByUserId seeds.
      createComponent({ provide: { projectFullPath: 'g/p' } });

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'triggeredByUserId', value: { data: 'gid://gitlab/User/7', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        triggeredByUserId: 'gid://gitlab/User/7',
      });
    });

    it('pre-applies the agent type from the Most used agents card link', async () => {
      setWindowLocation('?tab=agent-artifacts&agentType=claude-code');
      createComponent();

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'agentType', value: { data: 'claude-code', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({ agentType: 'claude-code' });
    });

    it('drops the agent type from the URL when the filters flag is off', async () => {
      setWindowLocation('?tab=agent-artifacts&agentType=claude-code&agentClass=EXTERNAL');
      createComponent({
        provide: {
          glFeatures: { aiGovernanceSessionsApi: true, aiGovernanceAuditEventsFilters: false },
        },
      });

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({ agentClass: 'EXTERNAL' });
    });

    it('seeds the tool action from the URL, as the Tool calls by action card links it', async () => {
      setWindowLocation('?tab=agent-artifacts&toolRisk=DESTROY&startTimeAfter=2026-10-12');
      createComponent();

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'toolRisk', value: { data: 'DESTROY', operator: '=' } },
        { type: 'startTimeAfter', value: { data: '2026-10-12', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        toolRisk: 'DESTROY',
        startTimeAfter: '2026-10-12',
      });
    });

    it('drops a toolRisk from the URL when its token is hidden', () => {
      setWindowLocation('?tab=agent-artifacts&toolRisk=DESTROY&agentClass=EXTERNAL');
      createComponent({ provide: { clickHouseEnabled: false } });

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'agentClass', value: { data: 'EXTERNAL', operator: '=' } },
      ]);
    });

    it('drops a toolName from the URL without ClickHouse, so the table does not fail', async () => {
      setWindowLocation('?tab=agent-artifacts&toolName=Bash&agentClass=EXTERNAL');
      createComponent({ provide: { clickHouseEnabled: false } });

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'agentClass', value: { data: 'EXTERNAL', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({ agentClass: 'EXTERNAL' });
    });

    it('does not seed or emit when no known filter params are present', () => {
      setWindowLocation('?tab=agent-artifacts');
      createComponent();

      expect(findFilteredSearch().props('value')).toEqual([]);
      expect(wrapper.emitted('filter')).toBeUndefined();
    });

    it('pre-applies the flow type from the query string', async () => {
      setWindowLocation('?tab=agent-artifacts&flowType=chat');
      createComponent();

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'flowType', value: { data: 'chat', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({ flowType: 'chat' });
    });

    it('skips the flow type when the aiGovernanceSessionsApi flag is disabled', () => {
      setWindowLocation('?tab=agent-artifacts&flowType=chat');
      createComponent({ provide: { glFeatures: { aiGovernanceSessionsApi: false } } });

      expect(findFilteredSearch().props('value')).toEqual([]);
      expect(wrapper.emitted('filter')).toBeUndefined();
    });
  });

  describe('seeding from initialFilters', () => {
    it('pre-applies the filters it is given instead of the URL params', async () => {
      setWindowLocation('?tab=dashboard&projectPath=g/from-url');
      createComponent({
        provide: { groupId: 'gid://gitlab/Group/1' },
        props: { initialFilters: { projectPath: 'g/p', agentClass: 'EXTERNAL' } },
      });

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'projectPath', value: { data: 'g/p', operator: '=' } },
        { type: 'agentClass', value: { data: 'EXTERNAL', operator: '=' } },
      ]);

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        projectPath: 'g/p',
        agentClass: 'EXTERNAL',
      });
    });

    it('pre-applies the flow type with the agent class and date window', async () => {
      createComponent({
        props: {
          initialFilters: {
            agentClass: 'INTERNAL_DAP',
            flowType: 'code_review/v1',
            startTimeAfter: '2026-10-12',
          },
        },
      });

      await nextTick();
      expect(wrapper.emitted('filter')[0][0]).toEqual({
        agentClass: 'INTERNAL_DAP',
        flowType: 'code_review/v1',
        startTimeAfter: '2026-10-12',
      });
    });

    it('seeds nothing from the URL when it is given no filters', () => {
      setWindowLocation('?tab=dashboard&projectPath=g/from-url');
      createComponent({
        provide: { groupId: 'gid://gitlab/Group/1' },
        props: { initialFilters: {} },
      });

      expect(findFilteredSearch().props('value')).toEqual([]);
      expect(wrapper.emitted('filter')).toBeUndefined();
    });
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();
    const APPLY_FILTER_EVENT = 'apply_filter_on_ai_audit_events_report';

    const submitFilters = (filters) => {
      findFilteredSearch().vm.$emit('input', filters);
      findFilteredSearch().vm.$emit('submit');
    };

    it('tracks one apply event per applied filter, labelled by filter type', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      submitFilters([
        { type: 'startTimeAfter', value: { data: '2026-01-01', operator: '=' } },
        { type: 'startTimeBefore', value: { data: '2026-02-01', operator: '=' } },
        { type: 'projectPath', value: { data: 'g/p', operator: '!=' } },
        { type: 'triggeredByUserId', value: { data: 'gid://gitlab/User/42', operator: '=' } },
        { type: 'toolName', value: { data: 'Bash', operator: '=' } },
        { type: 'toolRisk', value: { data: 'DESTROY', operator: '=' } },
        { type: 'agent', value: { data: 'cursor', operator: '=' } },
        { type: 'flowType', value: { data: 'chat', operator: '!=' } },
      ]);

      expect(trackEventSpy.mock.calls).toEqual([
        [APPLY_FILTER_EVENT, { label: 'created_after' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'created_before' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'project' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'triggered_by' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'tool_name' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'tool_risk' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'agent' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'flow_type' }, undefined],
      ]);
      expect(wrapper.emitted('filter')).toHaveLength(1);
    });

    it('tracks the agent token under the agent label, whichever name the token has', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      submitFilters([{ type: 'agentType', value: { data: 'cursor', operator: '=' } }]);
      submitFilters([{ type: 'agent', value: { data: 'cursor', operator: '=' } }]);

      expect(trackEventSpy).toHaveBeenCalledTimes(2);
      expect(trackEventSpy).toHaveBeenNthCalledWith(
        1,
        APPLY_FILTER_EVENT,
        { label: 'agent' },
        undefined,
      );
      expect(trackEventSpy).toHaveBeenNthCalledWith(
        2,
        APPLY_FILTER_EVENT,
        { label: 'agent' },
        undefined,
      );
    });

    it('tracks a token type it does not know under its snake_case name', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      submitFilters([{ type: 'someNewToken', value: { data: 'x', operator: '=' } }]);

      expect(trackEventSpy).toHaveBeenCalledWith(
        APPLY_FILTER_EVENT,
        { label: 'some_new_token' },
        undefined,
      );
    });

    it('tracks nothing for filters without a value or for an empty submit', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      submitFilters([{ type: 'projectPath', value: {} }]);
      submitFilters([]);

      expect(trackEventSpy).not.toHaveBeenCalled();
      expect(wrapper.emitted('filter')).toHaveLength(2);
    });

    it('tracks only the filters added or changed since the last search', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      const project = (data) => ({ type: 'projectPath', value: { data, operator: '=' } });
      const user = {
        type: 'triggeredByUserId',
        value: { data: 'gid://gitlab/User/42', operator: '=' },
      };

      submitFilters([project('g/a')]);
      submitFilters([project('g/a'), user]);
      submitFilters([project('g/b'), user]);

      expect(trackEventSpy.mock.calls).toEqual([
        [APPLY_FILTER_EVENT, { label: 'project' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'triggered_by' }, undefined],
        [APPLY_FILTER_EVENT, { label: 'project' }, undefined],
      ]);
    });

    it('counts a filter again when it is applied after a clear', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      const filters = [{ type: 'projectPath', value: { data: 'g/a', operator: '=' } }];

      submitFilters(filters);
      findFilteredSearch().vm.$emit('clear');
      submitFilters(filters);

      expect(trackEventSpy).toHaveBeenCalledTimes(2);
    });

    it('does not track a clear', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      findFilteredSearch().vm.$emit('clear');

      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it('does not track the filters seeded from the URL', async () => {
      setWindowLocation(
        '?tab=agent-artifacts&triggeredByUserId=gid://gitlab/User/7&toolName=Bash&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
      );
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);

      await nextTick();

      expect(wrapper.emitted('filter')).toHaveLength(1);
      expect(trackEventSpy).not.toHaveBeenCalled();
    });

    it('does not count the filters seeded from the URL on a later search', async () => {
      setWindowLocation('?tab=agent-artifacts&triggeredByUserId=gid://gitlab/User/7');
      createComponent();
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      await nextTick();

      submitFilters([
        { type: 'triggeredByUserId', value: { data: 'gid://gitlab/User/7', operator: '=' } },
        { type: 'startTimeAfter', value: { data: '2026-01-01', operator: '=' } },
      ]);

      expect(trackEventSpy.mock.calls).toEqual([
        [APPLY_FILTER_EVENT, { label: 'created_after' }, undefined],
      ]);
    });
  });

  describe('Status token', () => {
    const violationsFeatures = {
      aiGovernanceSessionsApi: true,
      aiGovernanceAuditEventsFilters: true,
      aiGovernanceViolations: true,
    };
    const findStatusToken = () =>
      findFilteredSearch()
        .props('availableTokens')
        .find((token) => token.type === 'violationStatus');

    it('offers sessions with or without a violation, with = only, once per search', () => {
      createComponent({ provide: { glFeatures: violationsFeatures } });

      expect(findStatusToken()).toMatchObject({
        title: 'Status',
        unique: true,
        options: [
          { value: 'has_violation', title: 'Has violation' },
          { value: 'no_violations', title: 'No violations' },
        ],
      });
      expect(findStatusToken().operators.map(({ value }) => value)).toEqual(['=']);
    });

    it.each`
      description                     | provide
      ${'the violations flag is off'} | ${{ glFeatures: { ...violationsFeatures, aiGovernanceViolations: false } }}
      ${'the sessions API is off'}    | ${{ glFeatures: { ...violationsFeatures, aiGovernanceSessionsApi: false } }}
      ${'ClickHouse is off'}          | ${{ glFeatures: violationsFeatures, clickHouseEnabled: false }}
    `('is hidden when $description', ({ provide }) => {
      createComponent({ provide });

      expect(findStatusToken()).toBeUndefined();
    });

    it.each`
      status             | hasViolation
      ${'has_violation'} | ${true}
      ${'no_violations'} | ${false}
    `('sends $status as hasViolation: $hasViolation', async ({ status, hasViolation }) => {
      createComponent({ provide: { glFeatures: violationsFeatures } });

      findFilteredSearch().vm.$emit('input', [
        { type: 'violationStatus', value: { data: status, operator: '=' } },
      ]);
      await nextTick();
      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')[0][0]).toEqual({ hasViolation });
    });

    it('pre-applies the status from the dashboard link', async () => {
      setWindowLocation('?tab=agent-artifacts&violationStatus=has_violation');
      createComponent({ provide: { glFeatures: violationsFeatures } });
      await nextTick();

      expect(findFilteredSearch().props('value')).toEqual([
        { type: 'violationStatus', value: { data: 'has_violation', operator: '=' } },
      ]);
      expect(wrapper.emitted('filter')[0][0]).toEqual({ hasViolation: true });
    });

    it('does not filter by a value that is not one of its options', async () => {
      createComponent({ provide: { glFeatures: violationsFeatures } });

      findFilteredSearch().vm.$emit('input', [
        { type: 'violationStatus', value: { data: 'true', operator: '=' } },
      ]);
      await nextTick();
      findFilteredSearch().vm.$emit('submit');

      expect(wrapper.emitted('filter')[0][0]).toEqual({});
    });

    it('drops an unknown value from the link, so no chip shows', async () => {
      setWindowLocation('?tab=agent-artifacts&violationStatus=true');
      createComponent({ provide: { glFeatures: violationsFeatures } });
      await nextTick();

      expect(findFilteredSearch().props('value')).toEqual([]);
      expect(wrapper.emitted('filter')).toBeUndefined();
    });
  });
});
