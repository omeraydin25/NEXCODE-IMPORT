import * as testHelpers from 'ee_jest/integration/helpers/test_helpers';
import * as workItemsHelpers from 'ee_jest/integration/work_items/test_helpers';
import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { server } from 'ee_jest/integration/server';
import {
  namespaceWorkItemFeatures as namespaceWorkItemFeaturesVariants,
  workItemCrmContactsFeatures as workItemCrmContactsFeaturesVariants,
  workItemNotesByIidFeatures as workItemNotesByIidFeaturesVariants,
  workItemTreeQueryFeatures as workItemTreeQueryFeaturesVariants,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  setupWorkItemsListApollo,
  createWorkItemsListRouter,
  setupWorkItemsDrawerHooks,
  mountWorkItemsListApp,
} from '../drawer_shared_test_helpers';

setupWorkItemsListApollo();

const MULTIPLE_TASKS = [
  ['Incomplete entry 1', false],
  ['Complete entry 1', true],
  ['Incomplete entry 2', false],
  ['Complete entry 2', true],
  ['Incomplete entry 3', false],
  ['Incomplete entry 4', false],
];

describe('Work item task lists', () => {
  const router = createWorkItemsListRouter();

  setupWorkItemsDrawerHooks();

  const findCheckboxes = (container) => [
    ...(container?.querySelectorAll('input.task-list-item-checkbox') ?? []),
  ];
  const findCheckbox = (container, task) =>
    findCheckboxes(container).find(
      (checkbox) => checkbox.getAttribute('aria-label') === `Check option: ${task}`,
    ) ?? null;
  const findTasks = (container) =>
    findCheckboxes(container).map((checkbox) => [
      checkbox.getAttribute('aria-label').replace('Check option: ', ''),
      checkbox.checked,
    ]);

  const findDescription = workItemsHelpers.findDescriptionWrapper;
  const findNoteWithTaskList = () =>
    [...document.querySelectorAll('[data-testid="work-item-note-body"]')].find((body) =>
      body.querySelector('.task-list'),
    ) ?? null;

  const openWorkItem = async () => {
    mountWorkItemsListApp({ router });

    await testHelpers.waitForElement(workItemsHelpers.findIssueToEdit);
    await workItemsHelpers.selectIssue();
  };

  const waitForTask = (findContainer, task) =>
    testHelpers.waitForElement(() => findCheckbox(findContainer(), task));

  const expectEnabled = (findContainer) =>
    testHelpers.waitForAssertion(() => {
      expect(findCheckboxes(findContainer()).map((checkbox) => checkbox.disabled)).toEqual(
        findCheckboxes(findContainer()).map(() => false),
      );
    });

  describe('in the description', () => {
    describe('with several tasks', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeaturesVariants).taskListMultiple();
        await openWorkItem();
        await waitForTask(findDescription, 'Incomplete entry 1');
      });

      it('renders each task with its state, and a summary', () => {
        expect(findTasks(findDescription())).toEqual(MULTIPLE_TASKS);
        expect(testHelpers.getText(findDescription())).toContain(
          '2 of 6 checklist items completed',
        );
      });

      it('lets someone who can edit the work item check them', async () => {
        await expectEnabled(findDescription);
      });
    });

    describe('with several tasks, when the viewer cannot edit the work item', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeaturesVariants).taskListMultipleReadOnly();
        setQueryVariant(workItemCrmContactsFeaturesVariants).readOnly();
        setQueryVariant(workItemTreeQueryFeaturesVariants).readOnly();
        await openWorkItem();
        await waitForTask(findDescription, 'Complete entry 1');
      });

      it('renders the tasks disabled', () => {
        expect(findTasks(findDescription())).toEqual(MULTIPLE_TASKS);
        expect(findCheckboxes(findDescription()).every((checkbox) => checkbox.disabled)).toBe(true);
      });
    });

    describe.each`
      condition                     | variant                       | tasks                              | summary
      ${'with one incomplete task'} | ${'taskListSingleIncomplete'} | ${[['Incomplete entry 1', false]]} | ${'0 of 1 checklist item completed'}
      ${'with one complete task'}   | ${'taskListSingleComplete'}   | ${[['Complete entry 1', true]]}    | ${'1 of 1 checklist item completed'}
    `('$condition', ({ variant, tasks, summary }) => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeaturesVariants)[variant]();
        await openWorkItem();
        await waitForTask(findDescription, tasks[0][0]);
      });

      it('renders the task with its state, and a summary', () => {
        expect(findTasks(findDescription())).toEqual(tasks);
        expect(testHelpers.getText(findDescription())).toContain(summary);
      });
    });

    describe.each`
      condition                                       | variant                              | tasks                                                          | task                              | lineSource                              | lineSourcepos
      ${'with tasks in comments'}                     | ${'taskListCommented'}               | ${[['b', false]]}                                              | ${'b'}                            | ${'- [ ] b'}                            | ${'11:4-11:4'}
      ${'with a task in a code block'}                | ${'taskListCodeBlock'}               | ${[['b', false]]}                                              | ${'b'}                            | ${'- [ ] b'}                            | ${'5:4-5:4'}
      ${'with no blank line after a summary element'} | ${'taskListSummaryWithoutBlankLine'} | ${[['Task 1', false]]}                                         | ${'Task 1'}                       | ${'* [ ] Task 1'}                       | ${'6:4-6:4'}
      ${'with a task list inside a details element'}  | ${'taskListSummaryWithBlankLine'}    | ${[['People Ops: do such and such', false], ['Task 1', true]]} | ${'People Ops: do such and such'} | ${'- [ ] People Ops: do such and such'} | ${'4:4-4:4'}
    `('$condition', ({ variant, tasks, task, lineSource, lineSourcepos }) => {
      let workItemUpdates;

      const recordWorkItemUpdate = async ({ request }) => {
        if (!request.url.includes('/graphql')) return;

        const { operationName, variables } = await request.clone().json();
        if (operationName === 'workItemUpdate') workItemUpdates.push(variables.input);
      };

      setupBeforeEach(async () => {
        workItemUpdates = [];
        server.events.on('request:start', recordWorkItemUpdate);

        setQueryVariant(namespaceWorkItemFeaturesVariants)[variant]();
        await openWorkItem();
        await waitForTask(findDescription, task);
        await expectEnabled(findDescription);
      });

      afterEach(() => {
        server.events.removeListener('request:start', recordWorkItemUpdate);
      });

      it('renders only the real tasks', () => {
        expect(findTasks(findDescription())).toEqual(tasks);
      });

      it('checks the task on its own source line', async () => {
        findCheckbox(findDescription(), task).click();

        await testHelpers.waitForAssertion(() => {
          expect(workItemUpdates).toEqual([
            expect.objectContaining({
              descriptionWidget: { taskListToggle: { checked: true, lineSource, lineSourcepos } },
            }),
          ]);
        });
      });
    });
  });

  describe('in a comment', () => {
    describe('with several tasks', () => {
      setupBeforeEach(async () => {
        setQueryVariant(workItemNotesByIidFeaturesVariants).taskListMultiple();
        await openWorkItem();
        await waitForTask(findNoteWithTaskList, 'Incomplete entry 1');
      });

      it('renders each task with its state', () => {
        expect(findTasks(findNoteWithTaskList())).toEqual(MULTIPLE_TASKS);
      });

      it('lets the author check them', async () => {
        await expectEnabled(findNoteWithTaskList);
      });
    });

    describe('with several tasks, when the viewer did not write the comment', () => {
      setupBeforeEach(async () => {
        setQueryVariant(workItemNotesByIidFeaturesVariants).taskListMultipleOtherAuthor();
        await openWorkItem();
        await waitForTask(findNoteWithTaskList, 'Complete entry 1');
      });

      it('renders the tasks disabled', () => {
        expect(findTasks(findNoteWithTaskList())).toEqual(MULTIPLE_TASKS);
        expect(findCheckboxes(findNoteWithTaskList()).every((checkbox) => checkbox.disabled)).toBe(
          true,
        );
      });
    });

    describe.each`
      condition                     | variant                       | tasks
      ${'with one incomplete task'} | ${'taskListSingleIncomplete'} | ${[['Incomplete entry 1', false]]}
      ${'with one complete task'}   | ${'taskListSingleComplete'}   | ${[['Complete entry 1', true]]}
    `('$condition', ({ variant, tasks }) => {
      setupBeforeEach(async () => {
        setQueryVariant(workItemNotesByIidFeaturesVariants)[variant]();
        await openWorkItem();
        await waitForTask(findNoteWithTaskList, tasks[0][0]);
      });

      it('renders the task with its state', () => {
        expect(findTasks(findNoteWithTaskList())).toEqual(tasks);
      });
    });
  });
});
