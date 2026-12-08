import { GlCollapse, GlIcon } from '@gitlab/ui';
import { extendedWrapper, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentSessionRow from 'ee/ai/shared/widgets/agent_session_row.vue';
import SoftwareFactoryStage from 'ee/work_items/components/software_factory/software_factory_stage.vue';
import {
  STAGE_DEFINITIONS,
  STAGE_STATUS_ACTIVE,
} from 'ee/work_items/components/software_factory/constants';
import { buildStages } from 'ee/work_items/components/software_factory/utils';
import { buildSession } from 'ee_jest/ai/mocks';

const STAGES = buildStages(STAGE_DEFINITIONS, 'Planning breakdown');
const [triageStage, planStage, buildStage] = STAGES;

const sessions = [
  buildSession({ id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1' }),
  buildSession({ id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/2' }),
];

describe('SoftwareFactoryStage', () => {
  let wrapper;

  const createComponent = ({ stage, ...props }) => {
    wrapper = shallowMountExtended(SoftwareFactoryStage, { propsData: { stage, ...props } });
  };

  const findToggle = () => wrapper.findByTestId('stage-toggle');
  const findCollapse = () => wrapper.findComponent(GlCollapse);
  const findSteps = () => wrapper.findAllByTestId('stage-step');
  const findStepPart = (index, testId) =>
    extendedWrapper(findSteps().at(index)).findByTestId(testId);
  const findSessionRows = () => wrapper.findAllComponents(AgentSessionRow);

  it('shows the pending indicator on a stage after the current one', () => {
    createComponent({ stage: buildStage });

    expect(wrapper.findByTestId('stage-status-pending').exists()).toBe(true);
  });

  it('shows the label of a stage that is not current, without a status', () => {
    createComponent({ stage: triageStage });

    expect(wrapper.findByTestId('stage-label').text()).toBe('Triage');
    expect(wrapper.findByTestId('stage-status-text').exists()).toBe(false);
  });

  it('shows the work item status on the current stage, in blue', () => {
    createComponent({ stage: planStage });

    expect(wrapper.findByTestId('stage-status-text').text()).toBe('Planning breakdown');
    expect(wrapper.findByTestId('stage-status-text').classes()).toContain('gl-text-status-info');
    expect(wrapper.findByTestId('stage-status-active-dot').classes()).toContain('gl-bg-blue-500');
  });

  describe('the color of the current stage', () => {
    const session = (id, status, createdAt = '2026-01-15T09:00:00Z') =>
      buildSession({ id: `gid://gitlab/Ai::DuoWorkflows::Workflow/${id}`, status, createdAt });
    const OLDER = '2026-01-15T09:00:00Z';
    const NEWER = '2026-01-15T10:00:00Z';
    const findBlock = () => wrapper.findByTestId('stage-plan');
    const findHalo = () => wrapper.findByTestId('stage-status-active');
    const findDot = () => wrapper.findByTestId('stage-status-active-dot');
    const findStatusText = () => wrapper.findByTestId('stage-status-text');
    const findCurrentStepBox = () => findStepPart(0, 'stage-step-pending');

    describe.each`
      description                                      | stageSessions                                                   | color
      ${'it has no sessions'}                          | ${[]}                                                           | ${'blue'}
      ${'a session is running'}                        | ${[session(1, 'RUNNING')]}                                      | ${'blue'}
      ${'one session runs and another finished'}       | ${[session(1, 'FINISHED'), session(2, 'RUNNING')]}              | ${'blue'}
      ${'one session runs and another awaits input'}   | ${[session(1, 'INPUT_REQUIRED'), session(2, 'RUNNING')]}        | ${'blue'}
      ${'a failed session was retried and runs'}       | ${[session(1, 'FAILED', OLDER), session(2, 'RUNNING', NEWER)]}  | ${'blue'}
      ${'an older session runs and the newest failed'} | ${[session(1, 'RUNNING', OLDER), session(2, 'FAILED', NEWER)]}  | ${'blue'}
      ${'its only session finished'}                   | ${[session(1, 'FINISHED')]}                                     | ${'orange'}
      ${'a session is awaiting input'}                 | ${[session(1, 'INPUT_REQUIRED')]}                               | ${'orange'}
      ${'a session awaits plan approval'}              | ${[session(1, 'PLAN_APPROVAL_REQUIRED')]}                       | ${'orange'}
      ${'a session awaits tool call approval'}         | ${[session(1, 'TOOL_CALL_APPROVAL_REQUIRED')]}                  | ${'orange'}
      ${'one session finished and another awaits'}     | ${[session(1, 'FINISHED'), session(2, 'INPUT_REQUIRED')]}       | ${'orange'}
      ${'every session has stopped'}                   | ${[session(1, 'FAILED', OLDER), session(2, 'STOPPED', NEWER)]}  | ${'orange'}
      ${'a failed session was retried and finished'}   | ${[session(1, 'FAILED', OLDER), session(2, 'FINISHED', NEWER)]} | ${'orange'}
      ${'its only session failed'}                     | ${[session(1, 'FAILED')]}                                       | ${'red'}
      ${'its newest session failed'}                   | ${[session(1, 'FAILED', NEWER), session(2, 'FINISHED', OLDER)]} | ${'red'}
    `('when $description', ({ stageSessions, color }) => {
      beforeEach(() => {
        createComponent({ stage: planStage, sessions: stageSessions });
      });

      it(`is ${color}`, () => {
        const expected = {
          blue: {
            block: 'gl-bg-feedback-info',
            halo: 'gl-bg-status-info',
            dot: 'gl-bg-blue-500',
            text: 'gl-text-status-info',
            border: 'gl-border-blue-500',
          },
          orange: {
            block: 'gl-bg-feedback-warning',
            halo: 'gl-bg-status-warning',
            dot: 'gl-bg-orange-500',
            text: 'gl-text-status-warning',
            border: 'gl-border-orange-500',
          },
          red: {
            block: 'gl-bg-feedback-danger',
            halo: 'gl-bg-status-danger',
            dot: 'gl-bg-red-500',
            text: 'gl-text-status-danger',
            border: 'gl-border-red-500',
          },
        }[color];

        expect(findBlock().classes()).toContain(expected.block);
        expect(findHalo().classes()).toContain(expected.halo);
        expect(findDot().classes()).toContain(expected.dot);
        expect(findStatusText().classes()).toContain(expected.text);
        expect(findCurrentStepBox().classes()).toContain(expected.border);
      });
    });

    it('changes from blue to orange when the running session stops', async () => {
      createComponent({ stage: planStage, sessions: [session(1, 'RUNNING')] });
      expect(findDot().classes()).toContain('gl-bg-blue-500');

      await wrapper.setProps({ sessions: [session(1, 'FINISHED')] });

      expect(findDot().classes()).toContain('gl-bg-orange-500');
      expect(findDot().classes()).not.toContain('gl-bg-blue-500');
    });

    it('does not color a stage that is not current', () => {
      createComponent({ stage: triageStage, sessions: [session(1, 'FINISHED')] });

      expect(findHalo().exists()).toBe(false);
      expect(wrapper.findByTestId('stage-triage').classes()).not.toContain(
        'gl-bg-feedback-warning',
      );
      expect(wrapper.findByTestId('stage-status-done').exists()).toBe(true);
    });
  });

  describe('the state for screen readers', () => {
    const session = (status) =>
      buildSession({ id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1', status });
    const findStateText = () => wrapper.findByTestId('stage-state-text');

    it.each`
      description                                     | stage          | stageSessions                  | text
      ${'a stage before the current one'}             | ${triageStage} | ${[]}                          | ${'Completed'}
      ${'a stage after the current one'}              | ${buildStage}  | ${[]}                          | ${'Not started'}
      ${'the current stage while it runs'}            | ${planStage}   | ${[session('RUNNING')]}        | ${'Current stage'}
      ${'the current stage while it waits'}           | ${planStage}   | ${[session('INPUT_REQUIRED')]} | ${'Current stage, waiting'}
      ${'the current stage after its session failed'} | ${planStage}   | ${[session('FAILED')]}         | ${'Current stage, session failed'}
    `('describes $description as "$text"', ({ stage, stageSessions, text }) => {
      createComponent({ stage, sessions: stageSessions });

      expect(findStateText().text()).toBe(text);
      expect(findStateText().classes()).toContain('gl-sr-only');
      expect(findToggle().element.contains(findStateText().element)).toBe(true);
    });
  });

  it('marks a stage before the current one with a checkmark', () => {
    createComponent({ stage: triageStage });

    expect(wrapper.findComponentByTestId('stage-status-done').props('name')).toBe(
      'check-circle-filled',
    );
  });

  it.each(STAGES.map((stage) => [stage.key, stage]))(
    'makes the %s stage collapsible and lists its steps',
    (key, stage) => {
      createComponent({ stage });

      expect(findCollapse().exists()).toBe(true);
      expect(findToggle().attributes('aria-controls')).toBe(findCollapse().attributes('id'));
      expect(findSteps().wrappers.map((step) => step.text())).toEqual(
        stage.steps.map(({ text }) => text),
      );
    },
  );

  describe('the active stage', () => {
    beforeEach(() => {
      createComponent({ stage: planStage });
    });

    it('starts expanded', () => {
      expect(findCollapse().props('visible')).toBe(true);
      expect(findToggle().attributes('aria-expanded')).toBe('true');
    });

    it('highlights its current step', () => {
      expect(findStepPart(0, 'stage-step-pending').classes()).toContain('gl-border-blue-500');
      expect(findStepPart(0, 'stage-step-text').element.parentElement.classList).toContain(
        'gl-text-default',
      );
    });

    it('collapses when toggled', async () => {
      await findToggle().trigger('click');

      expect(findCollapse().props('visible')).toBe(false);
      expect(findToggle().attributes('aria-expanded')).toBe('false');
    });
  });

  describe('a stage that is not active', () => {
    beforeEach(() => {
      createComponent({ stage: buildStage });
    });

    it('does not highlight a step', () => {
      expect(findStepPart(0, 'stage-step-pending').classes()).toContain('gl-border-strong');
    });

    it('starts collapsed and expands when toggled', async () => {
      expect(findCollapse().props('visible')).toBe(false);

      await findToggle().trigger('click');

      expect(findCollapse().props('visible')).toBe(true);
    });
  });

  it('expands when it becomes the current stage', async () => {
    createComponent({ stage: buildStage });
    expect(findCollapse().props('visible')).toBe(false);

    await wrapper.setProps({ stage: { ...buildStage, status: STAGE_STATUS_ACTIVE } });

    expect(findCollapse().props('visible')).toBe(true);
  });

  describe('a step that is done', () => {
    const mergeRequests = [
      {
        id: 'gid://gitlab/MergeRequest/1',
        reference: '!1',
        webPath: '/group/project/-/merge_requests/1',
      },
      {
        id: 'gid://gitlab/MergeRequest/2',
        reference: '!2',
        webPath: '/group/project/-/merge_requests/2',
      },
    ];
    const findLinks = () => wrapper.findAllByTestId('stage-step-merge-request-link');

    beforeEach(() => {
      createComponent({
        stage: {
          ...buildStage,
          steps: buildStage.steps.map((step, index) =>
            index === 0 ? { ...step, done: true, mergeRequests } : step,
          ),
        },
      });
    });

    it('is checked off', () => {
      expect(findStepPart(0, 'stage-step-done').exists()).toBe(true);
      expect(findStepPart(1, 'stage-step-done').exists()).toBe(false);
      expect(findStepPart(1, 'stage-step-pending').exists()).toBe(true);
    });

    it('tells screen readers that it is completed', () => {
      expect(findStepPart(0, 'stage-step-done-text').text()).toBe('Completed');
      expect(findStepPart(0, 'stage-step-done-text').classes()).toContain('gl-sr-only');
      expect(findStepPart(1, 'stage-step-done-text').exists()).toBe(false);
    });

    it('shows a success check and strikes through its text', () => {
      expect(findSteps().at(0).findComponent(GlIcon).props('variant')).toBe('success');
      expect(findStepPart(0, 'stage-step-text').classes()).toContain('gl-line-through');
      expect(findStepPart(1, 'stage-step-text').classes()).not.toContain('gl-line-through');
    });

    it('links to its merge requests directly after its text', () => {
      expect(findLinks().wrappers.map((link) => [link.text(), link.attributes('href')])).toEqual(
        mergeRequests.map(({ reference, webPath }) => [reference, webPath]),
      );
      expect(findSteps().at(0).text()).toMatch(/^Completed\s*Create the merge request\s*!1\s*!2$/);
      findLinks().wrappers.forEach((link) => {
        expect(link.element.parentElement.textContent).toMatch(/^\s*Create the merge request/);
      });
    });
  });

  describe('the agent name', () => {
    const findAgentName = () => wrapper.findByTestId('stage-agent-name');
    const agentSession = (id, title, createdAt) =>
      buildSession({ id: `gid://gitlab/Ai::DuoWorkflows::Workflow/${id}`, title, createdAt });

    describe('when the current stage has sessions', () => {
      beforeEach(() => {
        createComponent({
          stage: planStage,
          sessions: [
            agentSession(1, 'Developer', '2026-01-15T09:00:00Z'),
            agentSession(2, 'Generate Workplan', '2026-01-15T10:00:00Z'),
          ],
        });
      });

      it('names its newest session next to the stage name, as the session row does', () => {
        expect(findAgentName().text()).toBe('Generate Workplan');
      });
    });

    describe('when the current stage has no sessions', () => {
      beforeEach(() => {
        createComponent({ stage: planStage });
      });

      it('shows no agent name', () => {
        expect(findAgentName().exists()).toBe(false);
      });
    });

    describe('when the stage is not current', () => {
      beforeEach(() => {
        createComponent({ stage: buildStage, sessions });
      });

      it('shows no agent name', () => {
        expect(findAgentName().exists()).toBe(false);
      });
    });
  });

  describe('sessions', () => {
    it('lists the sessions of the stage', () => {
      createComponent({ stage: buildStage, sessions });

      expect(findSessionRows().wrappers.map((row) => row.props('session'))).toEqual(sessions);
      expect(wrapper.findByTestId('stage-sessions').text()).toContain('Sessions');
    });

    describe('when the stage has no sessions', () => {
      beforeEach(() => {
        createComponent({ stage: buildStage });
      });

      it('hides the sessions section completely', () => {
        expect(wrapper.findByTestId('stage-sessions').exists()).toBe(false);
        expect(findSessionRows()).toHaveLength(0);
      });
    });
  });
});
