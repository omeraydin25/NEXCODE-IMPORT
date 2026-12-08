import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { waitFor, within } from '@testing-library/vue';
import { http, HttpResponse } from 'msw';
import { useConsoleWatcherThrowsImmediately } from 'helpers/console_watcher';
import workItemDecisionsFixture from 'test_fixtures/graphql/work_items/integration/work_item_decisions.query.graphql.json';
import namespaceWorkItemFeaturesFixture from 'test_fixtures/graphql/work_items/integration/namespace_work_item_features.query.graphql.json';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import * as urlUtility from '~/lib/utils/url_utility';
import WorkItemsRoot from '~/work_items/components/app.vue';
import { createRouter } from '~/work_items/router';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import { eventHub, TOGGLE_SESSION } from 'ee/ai/events/panel';
import {
  findCloseWorkItemAction,
  findIssueToEdit,
  findReopenWorkItemAction,
  findWorkItemDetail,
  findWorkItemTitle,
  selectIssue,
  createPortalElement,
} from 'ee_jest/integration/work_items/test_helpers';
import { setFeatureFlags, setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import {
  snapshotRequests,
  capturedRequests,
  expectGraphQLCalls,
  lastRequestVariables,
  captureRequest,
} from 'ee_jest/integration/core/operation_helpers';
import { server } from 'ee_jest/integration/server';
import { buildWorkplanFlowAvailabilityResponse } from 'ee_jest/work_items/mock_data';
import {
  duoChatAvailable,
  getConfiguredFlows,
  getDuoWorkflowStatusCheck,
  namespaceWorkItemFeatures,
  workItemAgentPlan,
  workItemNotesByIidFeatures,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  assignRouter,
  fullMount,
  getText,
  waitAndClick,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
  waitForElementToBeNull,
} from 'ee_jest/integration/helpers/test_helpers';
import { FORBIDDEN_LIST_REFETCHES } from '../drawer_shared_test_helpers';

Vue.use(VueApollo);

describe('Work item workplan integration test', () => {
  // Opening the workplan from the drawer calls `window.open`, which jsdom lacks. These tests
  // need that throw to open the panel inline: https://gitlab.com/gitlab-org/gitlab/-/work_items/638263
  useConsoleWatcherThrowsImmediately();

  const { bindInternalEventDocument } = useMockInternalEventsTracking();
  let trackEventSpy;
  const viewEvents = () =>
    trackEventSpy.mock.calls.filter(([event]) => event === 'view_work_item_workplan');
  const router = assignRouter(createRouter, {
    fullPath: 'gitlab-org/gitlab',
    routerPath: 'work_items',
  });

  const withinDrawer = () => within(document.getElementById('contextual-panel-portal'));
  const findInlineRow = () => withinDrawer().queryByTestId('workplan-inline-row');
  const findOpenButton = () => withinDrawer().queryByTestId('open-workplan-button');
  const findRenderedPlan = () => withinDrawer().queryByTestId('workplan-rendered');
  const findEmptyState = () => withinDrawer().queryByTestId('workplan-empty-state');
  const findWorkplanEditor = () => withinDrawer().queryByTestId('workplan-editor');
  const findCreateWorkplanDropdown = () => withinDrawer().queryByTestId('create-workplan-dropdown');
  const findPlanCta = () => withinDrawer().queryByTestId('work-item-plan-cta');
  const findPanelEditButton = () => withinDrawer().queryByTestId('panel-edit-button');
  const findSaveButton = () => withinDrawer().queryByTestId('save-workplan-button');
  const findEditorTextarea = () => findWorkplanEditor()?.querySelector('textarea');
  const findDuoQuestionOption = () =>
    withinDrawer().queryAllByTestId('duo-question-option')[0] ?? null;
  const findMediumReadiness = () => withinDrawer().queryByLabelText('Readiness: Medium');
  const findSessionButton = () => withinDrawer().queryByTestId('view-workplan-session-button');
  const findContinueButton = () => withinDrawer().queryByTestId('continue-workplan-button');
  const findInlineQuestionsMenu = () => {
    const row = findInlineRow();
    return row ? within(row).queryByTestId('workplan-questions-menu') : null;
  };
  const findInlineQuestionsMenuToggle = () => {
    const menu = findInlineQuestionsMenu();
    return menu ? within(menu).queryByTestId('base-dropdown-toggle') : null;
  };
  const findResolveAllQuestionsItem = () => {
    const menu = findInlineQuestionsMenu();
    return menu ? within(menu).queryByTestId('resolve-all-questions-item') : null;
  };
  const findRegenerateWorkplanItem = () => withinDrawer().queryByTestId('regenerate-workplan-item');
  const findImplementButton = () =>
    withinDrawer()
      .queryByTestId('work-item-plan-cta-implement')
      ?.querySelector('button:not([disabled], [aria-disabled="true"])') ?? null;
  const findDeleteWorkplanItem = () => withinDrawer().queryByTestId('delete-workplan-item');
  const findActionsDropdownToggle = () => {
    const dropdown = withinDrawer().queryByTestId('work-item-actions-dropdown');
    return dropdown ? within(dropdown).queryByTestId('base-dropdown-toggle') : null;
  };
  const mountAndOpenWorkItem = async ({
    glFeatures = {},
    fullPath = 'gitlab-org/gitlab',
    appRouter = router,
    stubs = {},
  } = {}) => {
    setFeatureFlags(glFeatures);

    fullMount(WorkItemsRoot, {
      router: appRouter,
      stubs,
      propsData: {
        rootPageFullPath: fullPath,
      },
      apolloProvider,
      provide: {
        isGroup: false,
        fullPath,
        groupPath: 'gitlab-org',
        workItemType: 'Issue',
        isSignedIn: true,
        initialSort: 'created_desc',
        isServiceDeskSupported: false,
      },
    });

    await waitForElement(findIssueToEdit);
    await selectIssue();
  };

  // The comment form and the development widget load after the workplan shows. Waiting for them
  // in setup keeps their responses out of the waits that follow a user action.
  const waitForDrawerToLoad = async () => {
    await waitForAssertion(() => {
      expect(capturedRequests.workItemEmailParticipantsByIid).toBeDefined();
      expect(window.pendingRequests).toBe(0);
      expect(window.pendingApolloRequests).toBe(0);
    });
  };

  beforeAll(() => {
    createPortalElement();
  });

  beforeEach(async () => {
    ({ trackEventSpy } = bindInternalEventDocument());
    await apolloProvider.defaultClient.cache.reset();
  });

  describe('when the work item has no agent plan widget', () => {
    setupBeforeEach(async () => {
      await mountAndOpenWorkItem();
    });

    it('does not render the workplan', async () => {
      await waitForElement(findWorkItemDetail);

      expect(findInlineRow()).toBe(null);
    });
  });

  describe('when the work item has an agent plan widget with AI disabled', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeatures).withAgentPlanAiDisabled();
      await mountAndOpenWorkItem();
      await waitForElement(findWorkItemDetail);
      await waitForElement(findPlanCta);
    });

    it('does not render the workplan but shows the Plan CTA', () => {
      expect(findPlanCta()).not.toBe(null);
      expect(findInlineRow()).toBe(null);
    });

    describe('when the user clicks the Plan CTA', () => {
      beforeEach(async () => {
        await waitAndClick(findPlanCta);
      });

      it('reveals the workplan and hides the CTA', async () => {
        await waitForElement(findInlineRow);

        expect(findPlanCta()).toBe(null);
      });
    });

    describe('when the user selects Create manually from the Plan CTA', () => {
      let visitUrlSpy;

      beforeEach(async () => {
        visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});
        const dropdownToggle = await waitForElement(() =>
          within(withinDrawer().queryByTestId('work-item-plan-cta-dropdown')).queryByTestId(
            'base-dropdown-toggle',
          ),
        );
        dropdownToggle.click();
        await waitForElement(() =>
          dropdownToggle.getAttribute('aria-expanded') === 'true' ? dropdownToggle : null,
        );
        await waitAndClick(() =>
          withinDrawer().queryByTestId('work-item-plan-cta-create-manually'),
        );
      });

      it('turns on planning and opens the workplan editor on the work item page', async () => {
        await waitForElement(findInlineRow);

        expect(findPlanCta()).toBe(null);
        await waitForAssertion(() => {
          expect(visitUrlSpy).toHaveBeenCalledWith(
            expect.stringMatching(/\?show=workplan&workplan_state=edit$/),
          );
        });
      });
    });
  });

  describe('when the work item has an agent plan widget with AI disabled and the Developer flow can run', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeatures).withAgentPlanAiDisabled();
      setQueryVariant(getDuoWorkflowStatusCheck).flowAllowed();
      setQueryVariant(getConfiguredFlows).withDeveloperFlow();
      await mountAndOpenWorkItem();
      await waitForElement(findPlanCta);
      const dropdownToggle = await waitForElement(() =>
        within(withinDrawer().queryByTestId('work-item-plan-cta-dropdown')).queryByTestId(
          'base-dropdown-toggle',
        ),
      );
      dropdownToggle.click();
      await waitForElement(() =>
        dropdownToggle.getAttribute('aria-expanded') === 'true' ? dropdownToggle : null,
      );
      await waitForElement(findImplementButton);
    });

    describe('when the user selects Implement from the Plan CTA', () => {
      beforeEach(async () => {
        server.use(
          http.post(/\/api\/v4\/ai\/duo_workflows\/workflows$/, async ({ request }) => {
            captureRequest('startDuoWorkflow', request, await request.clone().json());
            return HttpResponse.json({ id: 7 });
          }),
        );
        await waitAndClick(findImplementButton);
      });

      it('starts the Developer flow for the work item and leaves planning off', async () => {
        await waitForAssertion(() => {
          expect(lastRequestVariables('startDuoWorkflow')).toMatchObject({
            workflow_definition: 'developer/v1',
            source: 'work_item_to_merge_request',
            goal: expect.stringMatching(/^@\S* assigned you to solve the following issue: /),
          });
        });

        expect(findPlanCta()).not.toBe(null);
        expect(findInlineRow()).toBe(null);
      });
    });
  });

  describe('when the work item has an agent plan widget with AI disabled and no update permission', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeatures).withAgentPlanAiDisabledNoUpdate();
      await mountAndOpenWorkItem();
    });

    it('renders neither the workplan nor the Plan CTA', async () => {
      await waitForElement(findWorkItemDetail);

      expect(findInlineRow()).toBe(null);
      expect(findPlanCta()).toBe(null);
    });
  });

  describe('when the work item has an agent plan widget', () => {
    describe('when the user has update permission', () => {
      describe('when there is no saved workplan', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlan();
          await mountAndOpenWorkItem();
          // The create action appears once the standalone agent-plan query settles.
          await waitForElement(findCreateWorkplanDropdown);
        });

        it('shows the workplan inline row with a create action', () => {
          expect(getText(findInlineRow())).toContain('Not yet created');
        });

        describe('when the user opens the panel through the create dropdown', () => {
          beforeEach(async () => {
            const dropdownToggle = await waitForElement(() =>
              within(findCreateWorkplanDropdown()).queryByTestId('base-dropdown-toggle'),
            );
            dropdownToggle.click();
            // Opening the dropdown can re-render its items, so a click before that lands on a stale item.
            await waitForElement(() =>
              dropdownToggle.getAttribute('aria-expanded') === 'true' ? dropdownToggle : null,
            );
            await waitAndClick(() => withinDrawer().queryByTestId('create-workplan-dropdown-item'));
          });

          it('opens the panel directly in edit mode, skipping the empty state', async () => {
            await waitForElement(() => withinDrawer().queryByTestId('workplan-panel'));
            await waitForElement(findWorkplanEditor);

            expect(findWorkplanEditor()).not.toBe(null);
            expect(findEmptyState()).toBe(null);
            expect(viewEvents()).toHaveLength(0);
          });
        });
      });

      describe('when there is a saved workplan', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
          setQueryVariant(workItemAgentPlan).withContent();
          await mountAndOpenWorkItem();
          // "Ready for review" appears once the standalone agent-plan query resolves with content.
          await waitForElement(findOpenButton);
        });

        it('shows the workplan inline row ready to review', () => {
          expect(getText(findInlineRow())).toContain('Ready for review');
          expect(viewEvents()).toHaveLength(0);
          expect(snapshotRequests()).not.toHaveProperty('workItemAgentPlanContent');
        });

        describe('when the user opens the panel', () => {
          let baseline;

          beforeEach(async () => {
            baseline = snapshotRequests();
            await waitAndClick(findOpenButton);
          });

          it('renders the saved workplan content', async () => {
            await waitForElement(findRenderedPlan);

            expect(getText(findRenderedPlan())).toContain('Existing workplan content');
            expect(viewEvents()).toHaveLength(1);
          });

          it('fetches only the workplan content', async () => {
            await waitForElement(findRenderedPlan);

            expectGraphQLCalls(baseline, {
              expect: ['workItemAgentPlanContent'],
              forbid: ['workItemAgentPlan'],
            });
          });
        });

        describe('when loading the panel content fails', () => {
          beforeEach(async () => {
            server.use(
              http.post(
                '/api/graphql',
                async ({ request }) => {
                  const { operationName } = await request.json();
                  if (operationName !== 'workItemAgentPlanContent') return undefined;

                  return HttpResponse.json({ errors: [{ message: 'Content unavailable' }] });
                },
                { once: true },
              ),
            );
            await waitAndClick(findOpenButton);
            await waitForElement(() => withinDrawer().queryByText('Workplan could not be loaded.'));
          });

          it('blocks editing until a retry loads the saved plan', async () => {
            expect(findPanelEditButton()).toBe(null);
            expect(findWorkplanEditor()).toBe(null);
            expect(findEmptyState()).toBe(null);

            within(withinDrawer().getByTestId('workplan-panel'))
              .getByRole('button', { name: 'Try again' })
              .click();
            await waitForElement(findRenderedPlan);
            expect(getText(findRenderedPlan())).toContain('Existing workplan content');

            await waitAndClick(findPanelEditButton);
            await waitForElement(findWorkplanEditor);
            await waitForElement(findEditorTextarea);
            expect(findEditorTextarea().value).toBe('Existing workplan content');
          });
        });
      });

      describe('when the drawer can open the work item page in the app', () => {
        let visitUrlSpy;

        setupBeforeEach(async () => {
          visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});
          setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
          setQueryVariant(workItemAgentPlan).withContent();
          await mountAndOpenWorkItem({
            fullPath: namespaceWorkItemFeaturesFixture.data.namespace.workItem.namespace.fullPath,
            appRouter: assignRouter(createRouter, {
              fullPath: namespaceWorkItemFeaturesFixture.data.namespace.workItem.namespace.fullPath,
              routerPath: 'work_items',
              routerLocation: '/work_items/work_items',
            }),
            stubs: { WorkItemTree: true, WorkItemRelationships: true },
          });
          await waitForElement(findInlineRow);
          await waitAndClick(findOpenButton);
        });

        it('opens the workplan on the work item page without a reload', async () => {
          await waitForElementToBeNull(findIssueToEdit);
          const renderedPlan = await waitForElement(() =>
            findIssueToEdit() ? null : document.querySelector('[data-testid="workplan-rendered"]'),
          );

          expect(getText(renderedPlan)).toContain('Existing workplan content');
          expect(window.location.search).toBe('?show=workplan');
          expect(visitUrlSpy).not.toHaveBeenCalled();
        });
      });

      describe('when the workplan is scored', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
          setQueryVariant(workItemAgentPlan).withContentAndScore();
          await mountAndOpenWorkItem();
          await waitForElement(findInlineRow);
          await waitAndClick(findOpenButton);
        });

        it('renders the score alongside the plan', async () => {
          await waitForElement(findMediumReadiness);

          expect(findMediumReadiness()).not.toBe(null);
        });

        describe('when the content is edited and saved', () => {
          let baseline;

          beforeEach(async () => {
            await waitForElement(findMediumReadiness);

            await waitAndClick(findPanelEditButton);
            await waitForElement(findWorkplanEditor);
            await waitAndSetValue(findEditorTextarea, 'Updated workplan content');

            baseline = snapshotRequests();
            await waitAndClick(findSaveButton);

            await waitForAssertion(() => {
              expect(getText(findRenderedPlan())).toContain('Updated workplan content');
            });
          });

          it('renders the updated content', () => {
            expect(getText(findRenderedPlan())).toContain('Updated workplan content');
            expect(viewEvents()).toHaveLength(1);
          });

          it('keeps the readiness score', () => {
            expect(findMediumReadiness()).not.toBe(null);
          });

          it('serves the update from the cache without refetching the plan', () => {
            // Forbidding the refetch is what proves the surviving score came from the
            // cache write rather than the server re-supplying it.
            expectGraphQLCalls(baseline, {
              expect: ['updateWorkItemAgentPlan'],
              forbid: [
                'workItemAgentPlan',
                'workItemAgentPlanContent',
                ...FORBIDDEN_LIST_REFETCHES,
              ],
            });
          });
        });
      });
    });

    describe('when the run is paused on a Duo question', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).awaitingOneOpenQuestion();
        setQueryVariant(workItemNotesByIidFeatures).duoQuestion();
        await mountAndOpenWorkItem();
        await waitForAssertion(() => {
          expect(getText(findInlineRow())).toContain('Awaiting input (1 question)');
        });
        await waitForDrawerToLoad();
      });

      // The sticky header reads the plan the widget fetched, so this proves the two agree.
      it('shows the open questions count in the sticky header', () => {
        expect(getText(withinDrawer().getByTestId('sticky-header-open-questions-count'))).toBe('1');
      });

      it('offers the questions menu in place of Continue', () => {
        expect(findInlineQuestionsMenuToggle()).not.toBe(null);
        expect(findContinueButton()).toBe(null);
      });

      describe('when every question is resolved from the inline row menu', () => {
        let baseline;

        beforeEach(async () => {
          setQueryVariant(workItemAgentPlan).awaitingAllQuestionsAnswered();
          setQueryVariant(workItemNotesByIidFeatures).duoQuestionResolved();
          baseline = snapshotRequests();

          await waitAndClick(findInlineQuestionsMenuToggle);
          await waitAndClick(findResolveAllQuestionsItem);
          await waitForAssertion(() => {
            expect(getText(findInlineRow())).toContain('All questions resolved');
          });
        });

        it('resolves the questions, refreshes their thread and refetches the Workplan without resuming the run', () => {
          expectGraphQLCalls(baseline, {
            expect: ['workItemResolveWorkplanQuestions', 'workItemNote', 'workItemAgentPlan'],
            forbid: ['workItemResumeWorkplan', ...FORBIDDEN_LIST_REFETCHES],
          });
        });

        it('resolves the decision GitLab Duo opened for the question, without an answer', async () => {
          const [decision] =
            workItemDecisionsFixture.data.namespace.workItem.features.decisionLog.decisions.nodes;

          await waitForAssertion(() => {
            expectGraphQLCalls(baseline, {
              expect: ['workItemDecisions', 'workItemDecisionResolve'],
              forbid: FORBIDDEN_LIST_REFETCHES,
            });
          });

          expect(lastRequestVariables('workItemDecisionResolve').input).toMatchObject({
            id: decision.id,
            selectedOptionIds: [],
            resolutionRationale: 'The question was resolved without an answer.',
          });
        });

        it('offers Continue in place of the questions menu', () => {
          expect(findContinueButton()).not.toBe(null);
          expect(findInlineQuestionsMenuToggle()).toBe(null);
        });

        it('moves focus to Continue', async () => {
          await waitForAssertion(() => {
            expect(document.activeElement).toBe(findContinueButton());
          });
        });

        it('shows the question thread as resolved', () => {
          expect(getText(withinDrawer().queryByTestId('duo-question-options-toggle'))).toBe(
            'Show suggested answers',
          );
        });

        it('removes the open questions from the sticky header', async () => {
          await waitForAssertion(() => {
            expect(withinDrawer().queryByTestId('sticky-header-workplan-questions')).toBeNull();
          });
        });
      });

      describe('when every question is resolved from the sticky header menu', () => {
        const findStickyHeaderQuestionsMenu = () => {
          const questions = withinDrawer().queryByTestId('sticky-header-workplan-questions');
          return questions ? within(questions).queryByTestId('workplan-questions-menu') : null;
        };

        beforeEach(async () => {
          setQueryVariant(workItemAgentPlan).awaitingAllQuestionsAnswered();
          setQueryVariant(workItemNotesByIidFeatures).duoQuestionResolved();

          await waitAndClick(() => {
            const menu = findStickyHeaderQuestionsMenu();
            return menu ? within(menu).queryByTestId('base-dropdown-toggle') : null;
          });
          await waitAndClick(() => {
            const menu = findStickyHeaderQuestionsMenu();
            return menu ? within(menu).queryByTestId('resolve-all-questions-item') : null;
          });
          await waitForAssertion(() => {
            expect(getText(findInlineRow())).toContain('All questions resolved');
          });
        });

        it('moves focus to Continue in the Workplan widget', async () => {
          await waitForAssertion(() => {
            expect(document.activeElement).toBe(findContinueButton());
          });
        });
      });

      describe('when the question is answered from its card', () => {
        let baseline;

        beforeEach(async () => {
          setQueryVariant(workItemAgentPlan).awaitingAllQuestionsAnswered();
          baseline = snapshotRequests();

          await waitAndClick(findDuoQuestionOption);
          await waitForAssertion(() => {
            expect(getText(findInlineRow())).toContain('All questions resolved');
          });
        });

        it('refetches the Workplan after posting the answer and resolving the thread', () => {
          expectGraphQLCalls(baseline, {
            expect: [
              'createWorkItemNote',
              'toggleWorkItemNoteResolveDiscussion',
              'workItemAgentPlan',
            ],
            forbid: FORBIDDEN_LIST_REFETCHES,
          });
        });

        it('resolves the decision GitLab Duo opened for the question with the picked option', async () => {
          const [decision] =
            workItemDecisionsFixture.data.namespace.workItem.features.decisionLog.decisions.nodes;
          // The card's first option, which the outer `beforeEach` clicks.
          const pickedOption = decision.options.nodes.find(
            ({ content }) => content === 'Reject immediately',
          );

          await waitForAssertion(() => {
            expectGraphQLCalls(baseline, {
              expect: ['workItemDecisions', 'workItemDecisionResolve'],
              forbid: FORBIDDEN_LIST_REFETCHES,
            });
          });

          expect(lastRequestVariables('workItemDecisionResolve').input).toMatchObject({
            id: decision.id,
            selectedOptionIds: [pickedOption.id],
            resolutionRationale: null,
          });
        });

        it('removes the open questions from the sticky header', async () => {
          await waitForAssertion(() => {
            expect(withinDrawer().queryByTestId('sticky-header-workplan-questions')).toBeNull();
          });
        });
      });
    });

    describe('when a run is generating', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).generatingWithSession();
        setQueryVariant(duoChatAvailable).available();
        await mountAndOpenWorkItem();
        await waitForElement(findSessionButton);
      });

      it('offers the session of the running run next to the status', () => {
        expect(getText(findInlineRow())).toContain('Reviewing work item...');
        expect(findSessionButton().getAttribute('aria-label')).toBe('View session');
      });
    });

    describe('when the latest run failed', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).failedWithSession();
        setQueryVariant(duoChatAvailable).available();
        await mountAndOpenWorkItem();
        await waitForElement(findSessionButton);
      });

      it('offers the session of the failed run next to the status', () => {
        expect(getText(findInlineRow())).toContain('Generation failed');
        expect(findSessionButton().getAttribute('aria-label')).toBe('View session');
      });

      it('toggles the session in the drawer', () => {
        const emitSpy = jest.spyOn(eventHub, '$emit');

        expect(findSessionButton().getAttribute('aria-pressed')).toBe('false');

        findSessionButton().click();

        expect(emitSpy).toHaveBeenCalledWith(TOGGLE_SESSION, { id: 123 });
      });
    });

    describe('when the run is paused on a question the user cannot resolve', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).awaitingOneOpenQuestionWithoutResolvePermission();
        setQueryVariant(workItemNotesByIidFeatures).duoQuestion();
        await mountAndOpenWorkItem();
        await waitForAssertion(() => {
          expect(getText(findInlineRow())).toContain('Awaiting input (1 question)');
        });
      });

      it('offers Continue instead of the questions menu', () => {
        expect(findContinueButton()).not.toBe(null);
        expect(findInlineQuestionsMenu()).toBe(null);
      });
    });

    describe('when the user has no update permission', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlanNoUpdate();
        await mountAndOpenWorkItem();
        await waitForElement(findInlineRow);
      });

      it('shows the workplan inline row without a create action', () => {
        expect(getText(findInlineRow())).toContain('No workplan');
        expect(findOpenButton()).toBe(null);
        expect(findCreateWorkplanDropdown()).toBe(null);
      });
    });

    describe('when the work item is closed', () => {
      describe('when there is no saved workplan', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlanClosed();
          await mountAndOpenWorkItem();
          await waitForElement(findWorkItemTitle);
        });

        it('renders neither the workplan nor the Plan CTA', () => {
          expect(findInlineRow()).toBe(null);
          expect(findPlanCta()).toBe(null);
        });
      });

      describe('when there is no saved workplan and the user has no update permission', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlanClosedNoUpdate();
          await mountAndOpenWorkItem();
        });

        it('shows the read-only workplan inline row', async () => {
          await waitForElement(findInlineRow);

          expect(getText(findInlineRow())).toContain('No workplan');
        });
      });

      describe('when there is a saved workplan', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withAgentPlanClosed();
          setQueryVariant(workItemAgentPlan).withContent();
          await mountAndOpenWorkItem();
          await waitAndClick(findOpenButton);
          await waitForElement(findRenderedPlan);
          await waitAndClick(() =>
            within(withinDrawer().getByTestId('panel-edit-more-actions')).queryByTestId(
              'base-dropdown-toggle',
            ),
          );
        });

        it('offers Delete but not Regenerate in the panel actions', async () => {
          await waitForElement(findDeleteWorkplanItem);

          expect(findRegenerateWorkplanItem()).toBe(null);
        });
      });

      describe('when the run is paused on a Duo question', () => {
        setupBeforeEach(async () => {
          setQueryVariant(namespaceWorkItemFeatures).withAgentPlanClosed();
          setQueryVariant(workItemAgentPlan).awaitingOneOpenQuestion();
          await mountAndOpenWorkItem();
          await waitForAssertion(() => {
            expect(getText(findInlineRow())).toContain('Awaiting input (1 question)');
          });
        });

        it('offers neither Continue nor the questions menu', () => {
          expect(findContinueButton()).toBe(null);
          expect(findInlineQuestionsMenu()).toBe(null);
        });
      });
    });

    describe('when an open work item without a saved workplan is closed', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlan();
        await mountAndOpenWorkItem();
        await waitForElement(findInlineRow);
        await waitForDrawerToLoad();
        await waitAndClick(findActionsDropdownToggle);
        await waitAndClick(findCloseWorkItemAction);
      });

      it('hides the workplan', async () => {
        await waitForElementToBeNull(findInlineRow);

        expect(findInlineRow()).toBe(null);
      });

      describe('when it is reopened', () => {
        beforeEach(async () => {
          await waitFor(() => expect(findInlineRow()).toBe(null));
          await waitAndClick(findActionsDropdownToggle);
          await waitAndClick(findReopenWorkItemAction);
        });

        it('shows the workplan again', async () => {
          await waitForAssertion(() => {
            expect(getText(findInlineRow())).toContain('Not yet created');
          });
        });
      });
    });
  });

  describe('when the user can update but cannot start a workplan flow', () => {
    let availabilityServed;

    beforeEach(() => {
      availabilityServed = false;
      server.use(
        http.post('/api/graphql', async ({ request }) => {
          const { operationName, variables } = await request.clone().json();
          if (operationName !== 'workplanFlowAvailability') return undefined;

          availabilityServed = true;
          return HttpResponse.json(
            buildWorkplanFlowAvailabilityResponse({
              workItemId: variables.workItemId,
              generateWorkItemAgentPlan: false,
            }),
          );
        }),
      );
    });

    const waitForAvailability = () =>
      waitForAssertion(() => {
        expect(availabilityServed).toBe(true);
        expect(
          apolloProvider.defaultClient.cache.extract()['Project:gid://gitlab/Project/1']
            ?.duoWorkflowStatusCheck,
        ).toBeDefined();
      });

    describe('when planning is off', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlanAiDisabled();
        await mountAndOpenWorkItem();
        await waitForElement(findWorkItemTitle);
        await waitForAvailability();
      });

      it('does not show the Plan CTA', () => {
        expect(findPlanCta()).toBe(null);
      });
    });

    describe('when there is no saved workplan', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withEmptyAgentPlan();
        await mountAndOpenWorkItem();
        await waitForAvailability();
        await waitForAssertion(() => {
          expect(getText(findInlineRow())).toContain('No workplan');
        });
      });

      it('offers neither Generate nor Create manually', () => {
        expect(withinDrawer().queryByTestId('inline-generate-button')).toBe(null);
        expect(findCreateWorkplanDropdown()).toBe(null);
      });
    });

    describe('when there is a saved workplan', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).withContent();
        await mountAndOpenWorkItem();
        await waitForAvailability();
        await waitAndClick(findOpenButton);
        await waitForElement(findRenderedPlan);
      });

      it('shows View without the Regenerate dropdown', () => {
        expect(withinDrawer().queryByTestId('view-workplan-dropdown')).toBe(null);
      });

      it('keeps Edit and Delete but not Regenerate in the panel', async () => {
        expect(findPanelEditButton()).not.toBe(null);

        await waitAndClick(() =>
          within(withinDrawer().getByTestId('panel-edit-more-actions')).queryByTestId(
            'base-dropdown-toggle',
          ),
        );
        await waitForElement(findDeleteWorkplanItem);

        expect(findRegenerateWorkplanItem()).toBe(null);
      });
    });

    describe('when the run is paused with every question answered', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).withAgentPlan();
        setQueryVariant(workItemAgentPlan).awaitingAllQuestionsAnswered();
        await mountAndOpenWorkItem();
        await waitForAvailability();
        await waitForAssertion(() => {
          expect(getText(findInlineRow())).toContain('All questions resolved');
        });
      });

      it('hides Continue', () => {
        expect(findContinueButton()).toBe(null);
      });
    });
  });

  describe('when the work item has an agent plan widget with AI disabled and is closed', () => {
    setupBeforeEach(async () => {
      setQueryVariant(namespaceWorkItemFeatures).withAgentPlanAiDisabledClosed();
      await mountAndOpenWorkItem();
      await waitForElement(findWorkItemTitle);
    });

    it('does not show the Plan CTA', () => {
      expect(findPlanCta()).toBe(null);
    });
  });
});
