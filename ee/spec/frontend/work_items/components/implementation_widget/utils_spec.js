import { buildSession } from 'ee_jest/ai/mocks';
import {
  AGENT_STEP_PILL_VARIANTS,
  BUILD_STATE,
  BUILD_STATE_VARIANTS,
} from 'ee/work_items/components/implementation_widget/constants';
import {
  canResolveOpenQuestions,
  buildWorkplanPageUrl,
  buildWorkplanQuery,
  canImplementBuild,
  getBuildStatus,
  getDeveloperSessions,
  getSessionsKey,
  getVariantColor,
  isActiveSession,
  isDeveloperSession,
  isReadinessRelevant,
  isValidReadinessScore,
  isWorkplanChangedSinceBuild,
} from 'ee/work_items/components/implementation_widget/utils';

describe('workplan utils', () => {
  describe('getVariantColor', () => {
    it.each(Object.entries(AGENT_STEP_PILL_VARIANTS))(
      'returns the "%s" color for the "%s" variant',
      (variant, expectedColor) => {
        expect(getVariantColor(variant)).toBe(expectedColor);
      },
    );

    it('uses the neutral icon color for canceled workplans', () => {
      expect(getVariantColor('neutral')).toBe('var(--gl-status-neutral-icon-color)');
    });

    describe('when the variant is unknown', () => {
      it('falls back to the placeholder color', () => {
        expect(getVariantColor('unknown')).toBe(AGENT_STEP_PILL_VARIANTS.placeholder);
      });
    });
  });

  describe('canResolveOpenQuestions', () => {
    const question = ({ answered = false, resolveNote = true } = {}) => ({
      answered,
      userPermissions: { resolveNote },
    });

    it.each`
      scenario                                      | questions                                                           | expected
      ${'there are no questions'}                   | ${[]}                                                               | ${false}
      ${'the questions are missing'}                | ${undefined}                                                        | ${false}
      ${'every question is answered'}               | ${[question({ answered: true })]}                                   | ${false}
      ${'the user cannot resolve the open one'}     | ${[question({ resolveNote: false })]}                               | ${false}
      ${'the permissions are missing'}              | ${[{ answered: false }]}                                            | ${false}
      ${'the user can resolve an open question'}    | ${[question()]}                                                     | ${true}
      ${'only an answered one could be resolved'}   | ${[question({ answered: true }), question({ resolveNote: false })]} | ${false}
      ${'one of several open ones can be resolved'} | ${[question({ resolveNote: false }), question()]}                   | ${true}
    `('returns $expected when $scenario', ({ questions, expected }) => {
      expect(canResolveOpenQuestions(questions)).toBe(expected);
    });
  });

  describe('isValidReadinessScore', () => {
    it.each([null, 0, 50, 100])('accepts %s', (score) => {
      expect(isValidReadinessScore(score)).toBe(true);
    });

    it.each([-1, 101, 50.5, undefined, NaN])('rejects %s', (score) => {
      expect(isValidReadinessScore(score)).toBe(false);
    });
  });

  describe('buildWorkplanQuery', () => {
    it.each`
      editing      | query
      ${undefined} | ${{ show: 'workplan' }}
      ${false}     | ${{ show: 'workplan' }}
      ${true}      | ${{ show: 'workplan', workplan_state: 'edit' }}
    `('returns $query when editing is $editing', ({ editing, query }) => {
      expect(buildWorkplanQuery({ editing })).toEqual(query);
    });
  });

  describe('buildWorkplanPageUrl', () => {
    it('appends show=workplan to a relative base for view mode', () => {
      expect(buildWorkplanPageUrl('/group/project/-/work_items/9')).toBe(
        '/group/project/-/work_items/9?show=workplan',
      );
    });

    it('appends the edit state to a relative base for edit mode', () => {
      expect(buildWorkplanPageUrl('/group/project/-/work_items/9', { editing: true })).toBe(
        '/group/project/-/work_items/9?show=workplan&workplan_state=edit',
      );
    });
  });

  describe('Build state', () => {
    const EARLIER = '2026-01-14T09:00:00Z';

    const buildDeveloperSession = (id, overrides = {}) =>
      buildSession({
        id: `gid://gitlab/Ai::DuoWorkflows::Workflow/${id}`,
        workflowDefinition: 'developer/v1',
        ...overrides,
      });

    const session = buildDeveloperSession(1);
    const olderActiveSession = buildDeveloperSession(2, { status: 'RUNNING', createdAt: EARLIER });
    const workplanSession = buildSession({
      id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/21',
      workflowDefinition: 'workplan/v1',
      status: 'RUNNING',
    });

    const canImplement = (state, params = {}, build = {}) =>
      canImplementBuild({
        workItemState: 'OPEN',
        build: { state, canRestart: true, ...build },
        isLoading: false,
        ...params,
      });

    describe('BUILD_STATE_VARIANTS', () => {
      describe.each(Object.entries(BUILD_STATE_VARIANTS))(
        'when the Build state is %s',
        (state, variant) => {
          it(`has a color for its ${variant} variant`, () => {
            expect(AGENT_STEP_PILL_VARIANTS).toHaveProperty(variant);
          });
        },
      );
    });

    describe('isDeveloperSession', () => {
      describe.each`
        workflowDefinition | expected
        ${'developer/v1'}  | ${true}
        ${'workplan/v1'}   | ${false}
        ${undefined}       | ${false}
        ${null}            | ${false}
      `(
        'when the workflow definition is $workflowDefinition',
        ({ workflowDefinition, expected }) => {
          it(`returns ${expected}`, () => {
            expect(isDeveloperSession({ workflowDefinition })).toBe(expected);
          });
        },
      );
    });

    describe('isActiveSession', () => {
      describe.each`
        status              | expected
        ${'CREATED'}        | ${true}
        ${'RUNNING'}        | ${true}
        ${'INPUT_REQUIRED'} | ${true}
        ${'IDLE'}           | ${false}
        ${'FINISHED'}       | ${false}
        ${'FAILED'}         | ${false}
        ${'STOPPED'}        | ${false}
      `('when the status is $status', ({ status, expected }) => {
        it(`returns ${expected}`, () => {
          expect(isActiveSession({ status })).toBe(expected);
        });
      });

      describe.each`
        status
        ${'UNKNOWN'}
        ${''}
        ${undefined}
        ${null}
      `('when the status is not a known inactive status, such as $status', ({ status }) => {
        it('treats the session as active, so Implement stays hidden', () => {
          expect(isActiveSession({ status })).toBe(true);
        });
      });
    });

    describe('getDeveloperSessions', () => {
      describe('when the sessions mix flows', () => {
        it('returns only the Developer flow sessions', () => {
          expect(getDeveloperSessions([session, workplanSession])).toEqual([session]);
        });
      });

      describe('when there are no sessions', () => {
        it('returns an empty list', () => {
          expect(getDeveloperSessions()).toEqual([]);
        });
      });
    });

    describe('getSessionsKey', () => {
      describe('when a session changes status', () => {
        it('changes the key', () => {
          expect(getSessionsKey([olderActiveSession])).not.toBe(
            getSessionsKey([{ ...olderActiveSession, status: 'FINISHED' }]),
          );
        });
      });
    });

    describe('getBuildStatus', () => {
      const buildMergeRequest = { id: 'gid://gitlab/MergeRequest/1', iid: '1', state: 'opened' };
      const aiSession = {
        buildState: 'READY_FOR_REVIEW',
        buildSession: {
          id: session.id,
          createdAt: session.createdAt,
          userPermissions: { restartDuoWorkflow: true },
          restartedAs: null,
        },
        buildMergeRequests: [buildMergeRequest],
      };

      const statusFor = (params = {}) =>
        getBuildStatus({
          aiSession,
          sessions: [session, workplanSession],
          hasError: false,
          ...params,
        });

      describe('when the build fields have loaded', () => {
        it('reads the Build state, session and merge requests from the backend', () => {
          expect(statusFor()).toEqual({
            isLoading: false,
            build: {
              state: BUILD_STATE.READY_FOR_REVIEW,
              mergeRequests: [buildMergeRequest],
              sessionId: 1,
              sessionCreatedAt: session.createdAt,
              canRestart: true,
              workplanSessionId: 21,
              hasError: false,
            },
          });
        });
      });

      describe.each`
        graphqlValue          | state
        ${'DEVELOPING'}       | ${BUILD_STATE.DEVELOPING}
        ${'AWAITING_INPUT'}   | ${BUILD_STATE.AWAITING_INPUT}
        ${'UPDATING'}         | ${BUILD_STATE.UPDATING}
        ${'FAILED'}           | ${BUILD_STATE.FAILED}
        ${'CANCELED'}         | ${BUILD_STATE.CANCELED}
        ${'NEEDS_ATTENTION'}  | ${BUILD_STATE.NEEDS_ATTENTION}
        ${'READY_FOR_REVIEW'} | ${BUILD_STATE.READY_FOR_REVIEW}
        ${'IN_REVIEW'}        | ${BUILD_STATE.IN_REVIEW}
        ${'MERGED'}           | ${BUILD_STATE.MERGED}
      `('when buildState is $graphqlValue', ({ graphqlValue, state }) => {
        it(`maps it to ${state}`, () => {
          expect(
            statusFor({ aiSession: { ...aiSession, buildState: graphqlValue } }),
          ).toMatchObject({ isLoading: false, build: { state } });
        });
      });

      describe('when buildState is null', () => {
        it('reports no implementation', () => {
          expect(
            statusFor({
              aiSession: { buildState: null, buildSession: null, buildMergeRequests: [] },
            }),
          ).toMatchObject({
            isLoading: false,
            build: {
              state: BUILD_STATE.NONE,
              mergeRequests: [],
              sessionId: null,
              sessionCreatedAt: null,
              canRestart: false,
            },
          });
        });
      });

      describe('when the build fields are missing from the response', () => {
        it('reports no implementation', () => {
          expect(statusFor({ aiSession: {} }).build).toMatchObject({
            state: BUILD_STATE.NONE,
            mergeRequests: [],
          });
        });
      });

      describe('when buildState is a value the client does not know', () => {
        it('reports no implementation', () => {
          expect(
            statusFor({ aiSession: { ...aiSession, buildState: 'UNKNOWN' } }).build.state,
          ).toBe(BUILD_STATE.NONE);
        });
      });

      describe.each`
        aiSession
        ${null}
        ${undefined}
      `(
        'when the build fields are $aiSession because they have not loaded',
        ({ aiSession: value }) => {
          it('reports the Build state as pending', () => {
            expect(statusFor({ aiSession: value })).toMatchObject({
              isLoading: true,
              build: { state: BUILD_STATE.PENDING, mergeRequests: [], sessionId: null },
            });
          });
        },
      );

      describe('when the failed session was already restarted', () => {
        it('sets canRestart to false', () => {
          const buildSessionRestarted = {
            ...aiSession.buildSession,
            restartedAs: { id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/2', webPath: '/2' },
          };

          expect(
            statusFor({ aiSession: { ...aiSession, buildSession: buildSessionRestarted } }).build
              .canRestart,
          ).toBe(false);
        });
      });

      describe.each`
        scenario                            | userPermissions                  | canRestart
        ${'the user can restart it'}        | ${{ restartDuoWorkflow: true }}  | ${true}
        ${'the user cannot restart it'}     | ${{ restartDuoWorkflow: false }} | ${false}
        ${'the permissions are not loaded'} | ${undefined}                     | ${false}
      `('when $scenario', ({ userPermissions, canRestart }) => {
        it(`sets canRestart to ${canRestart}`, () => {
          expect(
            statusFor({
              aiSession: {
                ...aiSession,
                buildSession: { ...aiSession.buildSession, userPermissions },
              },
            }).build.canRestart,
          ).toBe(canRestart);
        });
      });

      describe('when there is no active workplan session', () => {
        it('reports no workplan session', () => {
          expect(
            statusFor({ sessions: [{ ...workplanSession, status: 'FINISHED' }] }).build
              .workplanSessionId,
          ).toBe(null);
        });
      });

      describe('when loading the build fields failed', () => {
        it('reports the error', () => {
          expect(statusFor({ hasError: true }).build.hasError).toBe(true);
        });
      });
    });

    describe('isReadinessRelevant', () => {
      describe.each`
        state                           | expected
        ${BUILD_STATE.NONE}             | ${true}
        ${BUILD_STATE.FAILED}           | ${true}
        ${BUILD_STATE.CANCELED}         | ${true}
        ${BUILD_STATE.PENDING}          | ${false}
        ${BUILD_STATE.DEVELOPING}       | ${false}
        ${BUILD_STATE.READY_FOR_REVIEW} | ${false}
        ${BUILD_STATE.MERGED}           | ${false}
        ${'unknown'}                    | ${false}
        ${''}                           | ${false}
        ${undefined}                    | ${false}
        ${null}                         | ${false}
      `('when the Build state is $state', ({ state, expected }) => {
        it(`returns ${expected}`, () => {
          expect(isReadinessRelevant({ state })).toBe(expected);
        });
      });
    });

    describe('isWorkplanChangedSinceBuild', () => {
      const sessionCreatedAt = '2026-01-15T09:00:00Z';

      describe.each`
        scenario                                         | workplanUpdatedAt         | buildSessionCreatedAt | expected
        ${'the workplan changed after the session'}      | ${'2026-01-15T09:00:01Z'} | ${sessionCreatedAt}   | ${true}
        ${'the workplan changed before the session'}     | ${'2026-01-15T08:59:59Z'} | ${sessionCreatedAt}   | ${false}
        ${'the workplan changed as the session started'} | ${sessionCreatedAt}       | ${sessionCreatedAt}   | ${false}
        ${'the workplan has no content'}                 | ${null}                   | ${sessionCreatedAt}   | ${false}
        ${'there is no Developer flow session'}          | ${'2026-01-15T09:00:01Z'} | ${null}               | ${false}
      `('when $scenario', ({ workplanUpdatedAt, buildSessionCreatedAt, expected }) => {
        it(`returns ${expected}`, () => {
          expect(
            isWorkplanChangedSinceBuild({
              workplanUpdatedAt,
              build: { sessionCreatedAt: buildSessionCreatedAt },
            }),
          ).toBe(expected);
        });
      });
    });

    describe('canImplementBuild', () => {
      describe.each`
        state                           | expected
        ${BUILD_STATE.NONE}             | ${true}
        ${BUILD_STATE.CANCELED}         | ${true}
        ${BUILD_STATE.PENDING}          | ${false}
        ${BUILD_STATE.DEVELOPING}       | ${false}
        ${BUILD_STATE.FAILED}           | ${false}
        ${BUILD_STATE.READY_FOR_REVIEW} | ${false}
        ${'unknown'}                    | ${false}
        ${''}                           | ${false}
        ${undefined}                    | ${false}
        ${null}                         | ${false}
      `('when the Build state is $state', ({ state, expected }) => {
        it(`returns ${expected}`, () => {
          expect(canImplement(state)).toBe(expected);
        });
      });

      describe('when the Build state is failed and the user cannot restart the session', () => {
        it('returns true', () => {
          expect(canImplement(BUILD_STATE.FAILED, {}, { canRestart: false })).toBe(true);
        });
      });

      describe('when the Build state is still loading', () => {
        it('returns false', () => {
          expect(canImplement(BUILD_STATE.NONE, { isLoading: true })).toBe(false);
        });
      });

      describe('when the work item is closed', () => {
        it('returns false', () => {
          expect(canImplement(BUILD_STATE.NONE, { workItemState: 'CLOSED' })).toBe(false);
        });
      });
    });
  });
});
