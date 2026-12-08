import {
  buildStages,
  groupSessionsByStage,
  hasRunningSession,
  stageForSession,
  withStepProgress,
  withWorkplanWritten,
} from 'ee/work_items/components/software_factory/utils';
import {
  SESSION_SOURCE_MERGE_REQUEST,
  SESSION_SOURCE_WORK_ITEM,
  STAGE_DEFINITIONS,
} from 'ee/work_items/components/software_factory/constants';

const WORK_ITEM = SESSION_SOURCE_WORK_ITEM;
const MERGE_REQUEST = SESSION_SOURCE_MERGE_REQUEST;

describe('Software factory utils', () => {
  describe('withWorkplanWritten', () => {
    describe('when Triage is the current stage', () => {
      it('marks Triage as done and makes Plan the current stage', () => {
        const [triage, plan, build] = withWorkplanWritten(buildStages(STAGE_DEFINITIONS, 'Start'));

        expect(triage).toMatchObject({ status: 'done', statusText: null });
        expect(plan.status).toBe('active');
        expect(build.status).toBe('pending');
      });
    });

    describe('when a later stage is current', () => {
      it('leaves the stages as they are', () => {
        const stages = buildStages(STAGE_DEFINITIONS, 'In dev');

        expect(withWorkplanWritten(stages)).toBe(stages);
      });
    });
  });

  describe('withStepProgress', () => {
    const stages = buildStages(STAGE_DEFINITIONS, 'In dev');
    const mergeRequest = (
      iid,
      state,
      { pipelineStatus = null, draft = false, reviewers = [], approvedBy = [] } = {},
    ) => ({
      id: iid,
      iid,
      state,
      draft,
      reference: `!${iid}`,
      headPipeline: pipelineStatus ? { id: `pipeline-${iid}`, status: pipelineStatus } : null,
      reviewers: { nodes: reviewers },
      approvedBy: { nodes: approvedBy },
    });
    const user = { id: 'gid://gitlab/User/1' };
    const findStep = (result, stageKey, stepKey) =>
      result.find(({ key }) => key === stageKey).steps.find(({ key }) => key === stepKey);
    const createStep = (result) => findStep(result, 'build', 'create_mr');
    const pipelineStep = (mergeRequests) =>
      findStep(withStepProgress(stages, { mergeRequests }), 'verify', 'pipeline_passes');

    it('leaves the stages as they are without merge requests', () => {
      expect(withStepProgress(stages)).toEqual(stages);
      expect(withStepProgress(stages, { mergeRequests: [] })).toEqual(stages);
    });

    it('checks off creating the merge request and links the open and merged ones', () => {
      const open = mergeRequest('1', 'opened');
      const merged = mergeRequest('2', 'merged');

      const step = createStep(
        withStepProgress(stages, { mergeRequests: [open, merged, mergeRequest('3', 'closed')] }),
      );

      expect(step).toMatchObject({ done: true, mergeRequests: [open, merged] });
    });

    it('does not count closed merge requests', () => {
      expect(withStepProgress(stages, { mergeRequests: [mergeRequest('3', 'closed')] })).toEqual(
        stages,
      );
    });

    describe('the labels step', () => {
      const labelsStep = (options) =>
        findStep(withStepProgress(stages, options), 'triage', 'confirm_labels');

      describe('when the work item has a label', () => {
        it('is done', () => {
          expect(labelsStep({ hasLabels: true }).done).toBe(true);
        });
      });

      it('is not done without labels', () => {
        expect(labelsStep({ hasLabels: false }).done).toBeUndefined();
        expect(labelsStep().done).toBeUndefined();
      });

      it('changes no other step', () => {
        const result = withStepProgress(stages, { hasLabels: true });

        result.forEach((stage, index) => {
          stage.steps
            .filter(({ key }) => key !== 'confirm_labels')
            .forEach((step) => {
              expect(step).toEqual(stages[index].steps.find(({ key }) => key === step.key));
            });
        });
      });
    });

    describe('the workplan step', () => {
      const workplanStep = (options) =>
        findStep(withStepProgress(stages, options), 'plan', 'write_plan');

      describe('when the work item has a workplan', () => {
        it('is done', () => {
          expect(workplanStep({ hasWorkplan: true }).done).toBe(true);
        });
      });

      it('is not done without a workplan', () => {
        expect(workplanStep({ hasWorkplan: false }).done).toBeUndefined();
        expect(workplanStep().done).toBeUndefined();
      });

      it('changes no other step', () => {
        const result = withStepProgress(stages, { hasWorkplan: true });

        result.forEach((stage, index) => {
          stage.steps
            .filter(({ key }) => key !== 'write_plan')
            .forEach((step) => {
              expect(step).toEqual(stages[index].steps.find(({ key }) => key === step.key));
            });
        });
      });
    });

    describe('the ready step', () => {
      const readyStep = (mergeRequests) =>
        findStep(withStepProgress(stages, { mergeRequests }), 'build', 'mark_ready');

      describe.each`
        description                       | mergeRequests                                                                  | done
        ${'it is ready'}                  | ${[mergeRequest('1', 'opened')]}                                               | ${true}
        ${'every one is ready or merged'} | ${[mergeRequest('1', 'opened'), mergeRequest('2', 'merged')]}                  | ${true}
        ${'only a closed one is a draft'} | ${[mergeRequest('1', 'opened'), mergeRequest('3', 'closed', { draft: true })]} | ${true}
        ${'it is a draft'}                | ${[mergeRequest('1', 'opened', { draft: true })]}                              | ${undefined}
        ${'one of them is a draft'}       | ${[mergeRequest('1', 'opened'), mergeRequest('2', 'opened', { draft: true })]} | ${undefined}
        ${'there is only a closed one'}   | ${[mergeRequest('3', 'closed')]}                                               | ${undefined}
      `('when $description', ({ mergeRequests, done }) => {
        it(`is done: ${done}`, () => {
          expect(readyStep(mergeRequests).done).toBe(done);
        });
      });
    });

    describe.each`
      stepKey               | field           | description
      ${'assign_reviewers'} | ${'reviewers'}  | ${'has a reviewer'}
      ${'get_approval'}     | ${'approvedBy'} | ${'is approved'}
    `('the $stepKey step', ({ stepKey, field, description }) => {
      const reviewStep = (mergeRequests) =>
        findStep(withStepProgress(stages, { mergeRequests }), 'review', stepKey);
      const withUser = { [field]: [user] };

      describe(`when the merge request ${description}`, () => {
        it('is done', () => {
          expect(reviewStep([mergeRequest('1', 'opened', withUser)]).done).toBe(true);
        });
      });

      describe(`when every open and merged merge request ${description}`, () => {
        it('is done', () => {
          expect(
            reviewStep([
              mergeRequest('1', 'opened', withUser),
              mergeRequest('2', 'merged', withUser),
              mergeRequest('3', 'closed'),
            ]).done,
          ).toBe(true);
        });
      });

      describe('when one of them is missing it', () => {
        it('is not done', () => {
          expect(
            reviewStep([mergeRequest('1', 'opened', withUser), mergeRequest('2', 'opened')]).done,
          ).toBeUndefined();
        });
      });

      describe('when no merge request has it', () => {
        it('is not done', () => {
          expect(reviewStep([mergeRequest('1', 'opened')]).done).toBeUndefined();
        });
      });

      describe('when only a closed merge request has it', () => {
        it('is not done', () => {
          expect(reviewStep([mergeRequest('3', 'closed', withUser)]).done).toBeUndefined();
        });
      });
    });

    it('checks the reviewer and approval steps independently', () => {
      const result = withStepProgress(stages, {
        mergeRequests: [mergeRequest('1', 'opened', { reviewers: [user] })],
      });

      expect(findStep(result, 'review', 'assign_reviewers').done).toBe(true);
      expect(findStep(result, 'review', 'get_approval').done).toBeUndefined();
    });

    describe('the merged step', () => {
      const mergedStep = (mergeRequests) =>
        findStep(withStepProgress(stages, { mergeRequests }), 'ship', 'merge');

      describe('when every open and merged merge request is merged', () => {
        it('is done', () => {
          expect(mergedStep([mergeRequest('1', 'merged'), mergeRequest('3', 'closed')]).done).toBe(
            true,
          );
        });
      });

      describe('when one of them is still open', () => {
        it('is not done', () => {
          expect(
            mergedStep([mergeRequest('1', 'merged'), mergeRequest('2', 'opened')]).done,
          ).toBeUndefined();
        });
      });
    });

    describe('the close step', () => {
      const closeStep = (options) =>
        findStep(withStepProgress(stages, options), 'ship', 'close_work_item');

      describe('when the work item is closed', () => {
        it('is done', () => {
          expect(closeStep({ isWorkItemClosed: true }).done).toBe(true);
        });
      });

      describe('when the work item is open', () => {
        it('is not done', () => {
          expect(closeStep({ isWorkItemClosed: false }).done).toBeUndefined();
        });
      });
    });

    describe('the pipeline step', () => {
      describe.each`
        description                                   | mergeRequests                                                                                                               | done
        ${'the head pipeline succeeded'}              | ${[mergeRequest('1', 'opened', { pipelineStatus: 'SUCCESS' })]}                                                             | ${true}
        ${'the head pipeline of every one succeeded'} | ${[mergeRequest('1', 'opened', { pipelineStatus: 'SUCCESS' }), mergeRequest('2', 'merged', { pipelineStatus: 'SUCCESS' })]} | ${true}
        ${'a closed one failed'}                      | ${[mergeRequest('1', 'opened', { pipelineStatus: 'SUCCESS' }), mergeRequest('3', 'closed', { pipelineStatus: 'FAILED' })]}  | ${true}
        ${'the head pipeline failed'}                 | ${[mergeRequest('1', 'opened', { pipelineStatus: 'FAILED' })]}                                                              | ${undefined}
        ${'the head pipeline is running'}             | ${[mergeRequest('1', 'opened', { pipelineStatus: 'RUNNING' })]}                                                             | ${undefined}
        ${'one of them failed'}                       | ${[mergeRequest('1', 'opened', { pipelineStatus: 'SUCCESS' }), mergeRequest('2', 'opened', { pipelineStatus: 'FAILED' })]}  | ${undefined}
        ${'there is no head pipeline'}                | ${[mergeRequest('1', 'opened')]}                                                                                            | ${undefined}
        ${'only a closed one succeeded'}              | ${[mergeRequest('3', 'closed', { pipelineStatus: 'SUCCESS' })]}                                                             | ${undefined}
      `('when $description', ({ mergeRequests, done }) => {
        it(`is done: ${done}`, () => {
          expect(pipelineStep(mergeRequests).done).toBe(done);
        });
      });
    });

    it('changes no other step', () => {
      const result = withStepProgress(stages, {
        mergeRequests: [mergeRequest('1', 'opened', { pipelineStatus: 'SUCCESS' })],
      });
      const changedSteps = ['create_mr', 'mark_ready', 'pipeline_passes'];

      result.forEach((stage, index) => {
        stage.steps
          .filter(({ key }) => !changedSteps.includes(key))
          .forEach((step) => {
            expect(step).toEqual(stages[index].steps.find(({ key }) => key === step.key));
          });
      });
    });
  });

  describe('buildStages', () => {
    const statusesFor = (...args) =>
      buildStages(STAGE_DEFINITIONS, ...args).map(({ status }) => status);

    it.each`
      statusName              | statuses
      ${'Start'}              | ${['active', 'pending', 'pending', 'pending', 'pending', 'pending']}
      ${'Planning breakdown'} | ${['done', 'active', 'pending', 'pending', 'pending', 'pending']}
      ${'In dev'}             | ${['done', 'done', 'active', 'pending', 'pending', 'pending']}
      ${'Verify'}             | ${['done', 'done', 'done', 'active', 'pending', 'pending']}
      ${'In review'}          | ${['done', 'done', 'done', 'done', 'active', 'pending']}
      ${' in DEV '}           | ${['done', 'done', 'active', 'pending', 'pending', 'pending']}
      ${'Done'}               | ${['pending', 'pending', 'pending', 'pending', 'pending', 'pending']}
      ${''}                   | ${['pending', 'pending', 'pending', 'pending', 'pending', 'pending']}
      ${null}                 | ${['pending', 'pending', 'pending', 'pending', 'pending', 'pending']}
    `('for the status "$statusName" gives $statuses', ({ statusName, statuses }) => {
      expect(statusesFor(statusName)).toEqual(statuses);
    });

    it('shows the work item status on the current stage only', () => {
      const stages = buildStages(STAGE_DEFINITIONS, 'In dev');

      expect(stages.map(({ statusText }) => statusText)).toEqual([
        undefined,
        undefined,
        'In dev',
        undefined,
        undefined,
        undefined,
      ]);
    });

    it('keeps the steps of each definition', () => {
      expect(buildStages(STAGE_DEFINITIONS, 'In dev')).toEqual(
        STAGE_DEFINITIONS.map((definition) => expect.objectContaining(definition)),
      );
    });

    it('uses the status names it is given', () => {
      expect(statusesFor('Building', { build: 'Building' })).toEqual([
        'done',
        'done',
        'active',
        'pending',
        'pending',
        'pending',
      ]);
    });
  });

  describe('hasRunningSession', () => {
    const sessions = (...statuses) => statuses.map((status, id) => ({ id, status }));

    it.each`
      statuses                           | running
      ${[]}                              | ${false}
      ${['FINISHED']}                    | ${false}
      ${['FAILED', 'STOPPED', 'IDLE']}   | ${false}
      ${['RUNNING']}                     | ${true}
      ${['CREATED']}                     | ${true}
      ${['PAUSED']}                      | ${true}
      ${['INPUT_REQUIRED']}              | ${true}
      ${['TOOL_CALL_APPROVAL_REQUIRED']} | ${true}
      ${['FINISHED', 'RUNNING']}         | ${true}
    `('is $running for $statuses', ({ statuses, running }) => {
      expect(hasRunningSession(sessions(...statuses))).toBe(running);
    });
  });

  describe('stageForSession', () => {
    it.each`
      workflowDefinition                 | status              | source           | currentStageKey | stage
      ${'workplan/v1'}                   | ${'RUNNING'}        | ${WORK_ITEM}     | ${undefined}    | ${'triage'}
      ${'workplan/v1'}                   | ${'INPUT_REQUIRED'} | ${WORK_ITEM}     | ${undefined}    | ${'triage'}
      ${'workplan/v1'}                   | ${'FINISHED'}       | ${WORK_ITEM}     | ${undefined}    | ${'plan'}
      ${'workplan/v1'}                   | ${'FAILED'}         | ${WORK_ITEM}     | ${undefined}    | ${'plan'}
      ${'workplan/v1'}                   | ${'FINISHED'}       | ${MERGE_REQUEST} | ${undefined}    | ${'plan'}
      ${'workplan/v1'}                   | ${'FINISHED'}       | ${WORK_ITEM}     | ${'triage'}     | ${'triage'}
      ${'workplan/v1'}                   | ${'FAILED'}         | ${WORK_ITEM}     | ${'triage'}     | ${'triage'}
      ${'workplan/v1'}                   | ${'FINISHED'}       | ${WORK_ITEM}     | ${'plan'}       | ${'plan'}
      ${'workplan/v1'}                   | ${'FAILED'}         | ${WORK_ITEM}     | ${'plan'}       | ${'plan'}
      ${'developer/v1'}                  | ${'RUNNING'}        | ${WORK_ITEM}     | ${undefined}    | ${'build'}
      ${'developer/v1'}                  | ${'RUNNING'}        | ${MERGE_REQUEST} | ${undefined}    | ${'review'}
      ${'fix_pipeline/v1'}               | ${'RUNNING'}        | ${MERGE_REQUEST} | ${undefined}    | ${'verify'}
      ${'fix_pipeline/experimental'}     | ${'RUNNING'}        | ${MERGE_REQUEST} | ${undefined}    | ${'verify'}
      ${'code_review/v1'}                | ${'RUNNING'}        | ${MERGE_REQUEST} | ${undefined}    | ${'review'}
      ${'resolve_sast_vulnerability/v1'} | ${'RUNNING'}        | ${WORK_ITEM}     | ${undefined}    | ${'triage'}
      ${'fix_pipeline/v1'}               | ${'RUNNING'}        | ${WORK_ITEM}     | ${undefined}    | ${'triage'}
      ${null}                            | ${'RUNNING'}        | ${WORK_ITEM}     | ${undefined}    | ${'triage'}
      ${null}                            | ${'RUNNING'}        | ${MERGE_REQUEST} | ${undefined}    | ${'review'}
    `(
      'maps $workflowDefinition with status $status on a $source to $stage when the current stage is $currentStageKey',
      ({ workflowDefinition, status, source, currentStageKey, stage }) => {
        expect(stageForSession({ workflowDefinition, status }, source, currentStageKey)).toBe(
          stage,
        );
      },
    );
  });

  describe('groupSessionsByStage', () => {
    describe('when there are no sessions', () => {
      it('returns an empty list for every stage', () => {
        expect(groupSessionsByStage([])).toEqual({
          triage: [],
          plan: [],
          build: [],
          verify: [],
          review: [],
          ship: [],
        });
      });
    });

    it('lists a session once, in the stage of the first source that has it', () => {
      const shared = { id: '1', workflowDefinition: 'developer/v1' };
      const review = { id: '2', workflowDefinition: 'code_review/v1' };

      const groups = groupSessionsByStage([
        { source: WORK_ITEM, sessions: [shared] },
        { source: MERGE_REQUEST, sessions: [shared, review] },
      ]);

      expect(groups.build).toEqual([shared]);
      expect(groups.review).toEqual([review]);
    });

    describe('when Triage is the current stage', () => {
      it('lists a stopped Generate Workplan session under Triage', () => {
        const workplan = { id: '1', workflowDefinition: 'workplan/v1', status: 'FINISHED' };

        const groups = groupSessionsByStage(
          [{ source: WORK_ITEM, sessions: [workplan] }],
          'triage',
        );

        expect(groups.triage).toEqual([workplan]);
        expect(groups.plan).toEqual([]);
      });
    });
  });
});
