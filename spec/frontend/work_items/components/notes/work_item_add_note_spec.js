import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import { mockTracking } from 'helpers/tracking_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { typePolicies } from '~/lib/graphql';
import { config as issuableClientConfig } from '~/graphql_shared/issuable_client';
import { visitUrl } from '~/lib/utils/url_utility';
import { clearDraft, getDraft, updateDraft } from '~/lib/utils/autosave';
import WorkItemAddNote from '~/work_items/components/notes/work_item_add_note.vue';
import WorkItemCommentLocked from '~/work_items/components/notes/work_item_comment_locked.vue';
import WorkItemCommentForm from '~/work_items/components/notes/work_item_comment_form.vue';
import createNoteMutation from '~/work_items/graphql/notes/create_work_item_note.mutation.graphql';
import { TRACKING_CATEGORY_SHOW } from '~/work_items/constants';
import { findNotesWidget } from '~/work_items/utils';
import workItemByIidQuery from '~/work_items/graphql/work_item_by_iid.query.graphql';
import workItemNotesByIidQuery from '~/work_items/graphql/notes/work_item_notes_by_iid.query.graphql';
import getWorkItemTreeQuery from '~/work_items/graphql/work_item_tree.query.graphql';
import DiscussionReplyPlaceholder from '~/notes/components/discussion_reply_placeholder.vue';
import ResolveDiscussionButton from '~/notes/components/resolve_discussion_button.vue';
import { refetchDecisionLogIfQuickActionApplied } from 'ee_else_ce/work_items/utils/decision_log';
import {
  createWorkItemNoteResponse,
  mockWorkItemNotesByIidResponse,
  workItemByIidResponseFactory,
  workItemQueryResponse,
} from 'ee_else_ce_jest/work_items/mock_data';

jest.mock('~/lib/utils/confirm_via_gl_modal/confirm_via_gl_modal');
jest.mock('~/lib/utils/autosave');
jest.mock('ee_else_ce/work_items/utils/decision_log', () => ({
  ...jest.requireActual('ee_else_ce/work_items/utils/decision_log'),
  refetchDecisionLogIfQuickActionApplied: jest.fn(),
}));

jest.mock('~/lib/utils/url_utility', () => {
  const actual = jest.requireActual('~/lib/utils/url_utility');
  return {
    ...actual,
    visitUrl: jest.fn(),
  };
});

const workItemId = workItemQueryResponse.data.workItem.id;

describe('Work item add note', () => {
  /** @type {import('helpers/vue_test_utils_helper').ExtendedWrapper} */
  let wrapper;

  Vue.use(VueApollo);

  const mutationSuccessHandler = jest.fn().mockResolvedValue(createWorkItemNoteResponse());
  let workItemResponseHandler;
  let apolloProvider;

  const findCommentForm = () => wrapper.findComponent(WorkItemCommentForm);
  const findErrorAlert = () => wrapper.findComponentByTestId('error-alert');
  const findReplyPlaceholder = () => wrapper.findComponent(DiscussionReplyPlaceholder);
  const findSuccessAlert = () => wrapper.findComponentByTestId('success-alert');
  const findWorkItemLockedComponent = () => wrapper.findComponent(WorkItemCommentLocked);
  const findResolveDiscussionButton = () => wrapper.findComponent(ResolveDiscussionButton);

  const createComponent = async ({
    mutationHandler = mutationSuccessHandler,
    canCreateNote = true,
    emailParticipantsWidgetPresent = true,
    workItemIid = '1',
    signedIn = true,
    isEditing = true,
    isInternalThread = false,
    isNewDiscussion = false,
    isDiscussionResolved = false,
    isDiscussionResolvable = false,
    isResolving = false,
    isWorkItemConfidential = false,
    parentId = null,
    hideFullscreenMarkdownButton = false,
    archived = false,
  } = {}) => {
    const workItemResponse = workItemByIidResponseFactory({
      canCreateNote,
      emailParticipantsWidgetPresent,
      archived,
    });
    workItemResponseHandler = jest.fn().mockResolvedValue(workItemResponse);

    if (signedIn) {
      window.gon.current_user_id = '1';
      window.gon.current_user_avatar_url = 'avatar.png';
    }

    apolloProvider = createMockApollo(
      [
        [workItemByIidQuery, workItemResponseHandler],
        [createNoteMutation, mutationHandler],
      ],
      {},
      {
        // The work items app runs on the `issuable_client` cache config. Its
        // `WorkItem.features` merge is what keeps `notes.discussions` alive across
        // writes from different queries, so the cache must be configured the same
        // way here for cache-update assertions to be meaningful.
        typePolicies: { ...typePolicies, ...issuableClientConfig.cacheConfig.typePolicies },
      },
    );

    wrapper = shallowMountExtended(WorkItemAddNote, {
      apolloProvider,
      propsData: {
        fullPath: 'test-project-path',
        workItemId: workItemResponse.data.namespace.workItem.id,
        workItemIid,
        workItemType: 'Task',
        markdownPreviewPath: '/group/project/preview_markdown?target_type=WorkItem',
        uploadsPath: 'http://127.0.0.1:3000/test-project-path/uploads',
        autocompleteDataSources: {},
        isInternalThread,
        isNewDiscussion,
        isDiscussionResolved,
        isDiscussionResolvable,
        isResolving,
        isWorkItemConfidential,
        parentId,
        hideFullscreenMarkdownButton,
      },
    });

    await waitForPromises();

    if (isEditing) {
      findReplyPlaceholder().vm.$emit('focus');
    }
  };

  it('passes the thread participants to the comment form', async () => {
    await createComponent();
    await wrapper.setProps({ threadParticipants: ['arlie'] });

    expect(findCommentForm().props('threadParticipants')).toEqual(['arlie']);
  });

  describe('adding a comment', () => {
    describe.each`
      isInternalComment
      ${false}
      ${true}
    `('when internal comment is $isInternalComment', ({ isInternalComment }) => {
      it('calls update widgets mutation', async () => {
        const noteText = 'updated desc';
        await createComponent({ isEditing: true, signedIn: true });

        findCommentForm().vm.$emit('submit-form', {
          commentText: noteText,
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(mutationSuccessHandler).toHaveBeenCalledWith({
          input: {
            noteableId: workItemId,
            body: noteText,
            discussionId: null,
            internal: isInternalComment,
          },
        });
      });

      it('tracks adding comment', async () => {
        await createComponent();
        const trackingSpy = mockTracking(undefined, wrapper.element, jest.spyOn);

        findCommentForm().vm.$emit('submit-form', {
          commentText: 'test',
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(trackingSpy).toHaveBeenCalledWith(TRACKING_CATEGORY_SHOW, 'add_work_item_comment', {
          category: TRACKING_CATEGORY_SHOW,
          label: 'item_comment',
          property: 'type_Task',
          extra: { viewContext: 'full_screen' },
        });
      });

      describe('when the comment form is submitted', () => {
        beforeEach(async () => {
          await createComponent({ isEditing: true, signedIn: true });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'some text',
            isNoteInternal: isInternalComment,
          });
          await nextTick();
        });

        it('emits `replying` immediately so the comment can be shown in a pending state', () => {
          expect(wrapper.emitted('replying')).toEqual([['some text', isInternalComment]]);
        });

        it('clears the draft so the editor remounts empty', () => {
          expect(clearDraft).toHaveBeenCalledWith('gid://gitlab/WorkItem/1-comment');
        });
      });

      describe('when the mutation succeeds', () => {
        beforeEach(async () => {
          await createComponent({ isEditing: true, signedIn: true });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'some text',
            isNoteInternal: isInternalComment,
          });
          await waitForPromises();
        });

        it('emits `replied` event and hides form', () => {
          expect(wrapper.emitted('replied')).toEqual([
            [expect.objectContaining({ id: createWorkItemNoteResponse().data.createNote.note.id })],
          ]);
        });

        it('clears a draft', () => {
          expect(clearDraft).toHaveBeenCalledWith('gid://gitlab/WorkItem/1-comment');
        });

        it('hides the reply form', () => {
          expect(findCommentForm().exists()).toBe(false);
        });
      });

      describe('when the mutation succeeds after a reply was typed while saving', () => {
        beforeEach(async () => {
          await createComponent({ isEditing: true, signedIn: true });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'some text',
            isNoteInternal: isInternalComment,
          });
          await nextTick();
          getDraft.mockReturnValueOnce('next reply');
          clearDraft.mockClear();
          await waitForPromises();
        });

        it('keeps the reply form open with its draft', () => {
          expect(findCommentForm().exists()).toBe(true);
          expect(clearDraft).not.toHaveBeenCalled();
        });
      });

      describe('when the mutation succeeds for a new discussion', () => {
        let commentFormElement;

        beforeEach(async () => {
          await createComponent({ isNewDiscussion: true, isEditing: false });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'some text',
            isNoteInternal: isInternalComment,
          });
          await nextTick();
          commentFormElement = findCommentForm().element;
          clearDraft.mockClear();
          await waitForPromises();
        });

        it('remounts the form again so a leftover editor value cannot survive the save', () => {
          expect(findCommentForm().element).not.toBe(commentFormElement);
          expect(clearDraft).toHaveBeenCalledWith('gid://gitlab/WorkItem/1-comment');
        });

        it('stops submitting so the comment button is enabled again', () => {
          expect(findCommentForm().props('isSubmitting')).toBe(false);
        });
      });

      describe('when the mutation succeeds for a new discussion after a comment was typed while saving', () => {
        let commentFormElement;

        beforeEach(async () => {
          await createComponent({ isNewDiscussion: true, isEditing: false });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'some text',
            isNoteInternal: isInternalComment,
          });
          await nextTick();
          commentFormElement = findCommentForm().element;
          getDraft.mockReturnValue('next comment');
          clearDraft.mockClear();
          await waitForPromises();
        });

        afterEach(() => {
          getDraft.mockReset();
        });

        it('keeps the form with the text typed meanwhile', () => {
          expect(findCommentForm().element).toBe(commentFormElement);
          expect(clearDraft).not.toHaveBeenCalled();
        });
      });

      describe('when the mutation returns an error', () => {
        beforeEach(async () => {
          await createComponent({
            isEditing: true,
            mutationHandler: jest
              .fn()
              .mockResolvedValue(createWorkItemNoteResponse({ errors: ['eror'] })),
          });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'updated desc',
            isNoteInternal: isInternalComment,
          });
          await waitForPromises();
        });

        it('shows the error inline', () => {
          expect(findErrorAlert().text()).toBe('eror');
        });

        it('emits `replied` to clear the reply placeholder', () => {
          expect(wrapper.emitted('replied')).toEqual([[]]);
        });
      });

      describe('when the mutation fails', () => {
        beforeEach(async () => {
          await createComponent({
            isEditing: true,
            mutationHandler: jest.fn().mockRejectedValue(new Error('eror')),
          });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'updated desc',
            isNoteInternal: isInternalComment,
          });
          await waitForPromises();
        });

        it('shows the error inline', () => {
          expect(findErrorAlert().text()).toBe('eror');
        });

        it('restores the comment as initial-value', () => {
          expect(findCommentForm().props('initialValue')).toBe('updated desc');
        });

        it('restores the internal note flag', () => {
          expect(updateDraft).toHaveBeenCalledWith(
            'gid://gitlab/WorkItem/1-internal-note',
            isInternalComment,
          );
        });
      });

      describe('when the mutation fails after a comment was typed while saving', () => {
        beforeEach(async () => {
          await createComponent({
            isEditing: true,
            mutationHandler: jest.fn().mockRejectedValue(new Error('eror')),
          });

          findCommentForm().vm.$emit('submit-form', {
            commentText: 'updated desc',
            isNoteInternal: isInternalComment,
          });
          await nextTick();
          getDraft.mockReturnValueOnce('next comment');
          clearDraft.mockClear();
          await waitForPromises();
        });

        it('restores the failed comment followed by the new one', () => {
          expect(findCommentForm().props('initialValue')).toBe('updated desc\n\nnext comment');
        });

        it('clears the draft so the joined text is used', () => {
          expect(clearDraft).toHaveBeenCalledWith('gid://gitlab/WorkItem/1-comment');
        });
      });

      it('ignores errors when mutation returns additional information as errors for quick actions', async () => {
        await createComponent({
          isEditing: true,
          mutationHandler: jest.fn().mockResolvedValue(
            createWorkItemNoteResponse({
              errors: ['Commands only Removed assignee @foobar.', 'Command names ["unassign"]'],
            }),
          ),
        });

        findCommentForm().vm.$emit('submit-form', {
          commentText: 'updated desc',
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(clearDraft).toHaveBeenCalledWith('gid://gitlab/WorkItem/1-comment');
      });

      it('renders success alert on successful quick action', async () => {
        await createComponent({
          isEditing: true,
          mutationHandler: jest
            .fn()
            .mockResolvedValue(createWorkItemNoteResponse({ messages: ['Added ~"Label" label.'] })),
        });

        findCommentForm().vm.$emit('submit-form', {
          commentText: '/label ~Label',
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(findSuccessAlert().text()).toBe('Added ~"Label" label.');
        expect(findSuccessAlert().props('variant')).toBe('info');
      });

      it('renders error alert on unsuccessful quick action', async () => {
        await createComponent({
          isEditing: true,
          mutationHandler: jest
            .fn()
            .mockResolvedValue(
              createWorkItemNoteResponse({ errorMessages: ['Failed to apply commands.'] }),
            ),
        });

        findCommentForm().vm.$emit('submit-form', {
          commentText: '/label doesnotexist',
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(findErrorAlert().text()).toBe('Failed to apply commands.');
        expect(findErrorAlert().props('variant')).toBe('danger');
      });

      it('renders the quick action error inline instead of a page-level error when the response carries both', async () => {
        await createComponent({
          isEditing: true,
          mutationHandler: jest.fn().mockResolvedValue(
            createWorkItemNoteResponse({
              errorMessages: [
                'Work item type cannot be changed to incident when linked to a parent epic.',
              ],
              messages: ['Type changed successfully.'],
              errors: [
                'Validation Work item type cannot be changed to incident when linked to a parent epic.',
              ],
            }),
          ),
        });

        findCommentForm().vm.$emit('submit-form', {
          commentText: '/type Incident',
          isNoteInternal: isInternalComment,
        });
        await waitForPromises();

        expect(findErrorAlert().text()).toBe(
          'Work item type cannot be changed to incident when linked to a parent epic.',
        );
        expect(findSuccessAlert().exists()).toBe(false);
        expect(wrapper.emitted('error')).toBeUndefined();
        expect(visitUrl).not.toHaveBeenCalled();
      });

      it('refetches widgets when work item type is updated', async () => {
        await createComponent({
          isEditing: true,
          mutationHandler: jest.fn().mockResolvedValue(
            createWorkItemNoteResponse({
              errors: ['Commands only Type changed successfully.', 'Command names ["type"]'],
            }),
          ),
        });

        expect(workItemResponseHandler).toHaveBeenCalled();
      });

      it('emits error to parent when the comment form emits error', async () => {
        await createComponent({ isEditing: true, signedIn: true });
        const error = 'error';

        findCommentForm().vm.$emit('error', error);

        expect(wrapper.emitted('error')).toEqual([[error]]);
      });

      it('sends confidential prop to work item comment form', async () => {
        await createComponent({ isWorkItemConfidential: true });

        expect(findCommentForm().props('isWorkItemConfidential')).toBe(true);
      });

      it('emits focus event on comment form focus event', async () => {
        await createComponent({ isEditing: true });

        findCommentForm().vm.$emit('focus');

        expect(wrapper.emitted('focus')).toHaveLength(1);
      });

      it('emits blur event on comment form blur event', async () => {
        await createComponent({ isEditing: true });

        findCommentForm().vm.$emit('blur');

        expect(wrapper.emitted('blur')).toHaveLength(1);
      });
    });

    describe('when the work item type is changed to incident', () => {
      it.each`
        command                                  | shouldPerformReload
        ${'/promote_to_incident'}                | ${true}
        ${'/type Incident'}                      | ${true}
        ${'/type incident'}                      | ${true}
        ${'/promote_to Incident'}                | ${true}
        ${'/promote_to incident'}                | ${true}
        ${'/convert_to_ticket user@example.com'} | ${true}
        ${'/promote_to Epic'}                    | ${false}
        ${'/type Issue'}                         | ${false}
        ${'/type Task'}                          | ${false}
        ${'No quick action'}                     | ${false}
      `(
        'calls visitUrl $shouldPerformReload when note was added with command: $command',
        async ({ command, shouldPerformReload }) => {
          await createComponent({
            isEditing: true,
            mutationHandler: jest.fn().mockResolvedValue(
              createWorkItemNoteResponse({
                messages: ['Message does not matter because its localized'],
              }),
            ),
          });

          findCommentForm().vm.$emit('submit-form', {
            commentText: command,
          });

          await waitForPromises();

          if (shouldPerformReload) {
            expect(visitUrl).toHaveBeenCalled();
          } else {
            expect(visitUrl).not.toHaveBeenCalled();
          }
        },
      );
    });
  });

  describe('time tracking refetch', () => {
    let refetchQueriesSpy;

    const submitComment = async (commentText, response) => {
      await createComponent({
        isEditing: true,
        mutationHandler: jest.fn().mockResolvedValue(createWorkItemNoteResponse(response)),
      });
      refetchQueriesSpy = jest.spyOn(apolloProvider.defaultClient, 'refetchQueries');

      findCommentForm().vm.$emit('submit-form', { commentText });
      await waitForPromises();
    };

    describe.each(['/estimate 1h', '/spend 1h', '/remove_estimate', '/remove_time_spent'])(
      'when the %s quick action succeeds',
      (command) => {
        beforeEach(() => submitComment(command, { messages: ['Applied.'] }));

        it('refetches the time tracking widget', () => {
          expect(refetchQueriesSpy).toHaveBeenCalledWith({ include: ['workItemTimeTracking'] });
        });
      },
    );

    describe('when a time tracking quick action fails', () => {
      beforeEach(() => submitComment('/estimate 1h', { errorMessages: ['Failed.'] }));

      it('does not refetch the time tracking widget', () => {
        expect(refetchQueriesSpy).not.toHaveBeenCalled();
      });
    });

    describe('when another quick action succeeds', () => {
      beforeEach(() => submitComment('/label ~Label', { messages: ['Applied.'] }));

      it('does not refetch the time tracking widget', () => {
        expect(refetchQueriesSpy).not.toHaveBeenCalled();
      });
    });
  });

  describe('decision log refetch', () => {
    const submitComment = async (response) => {
      await createComponent({
        isEditing: true,
        mutationHandler: jest.fn().mockResolvedValue(createWorkItemNoteResponse(response)),
      });

      findCommentForm().vm.$emit('submit-form', { commentText: '/decision We will use REST' });
      await waitForPromises();
    };

    describe('when the quick action succeeds', () => {
      beforeEach(() => submitComment({ messages: ['Recorded the decision.'] }));

      it('asks the decision log to refetch', () => {
        expect(refetchDecisionLogIfQuickActionApplied).toHaveBeenCalledWith({
          apolloClient: apolloProvider.defaultClient,
          commentText: '/decision We will use REST',
        });
      });
    });

    describe('when the quick action fails', () => {
      beforeEach(() => submitComment({ errorMessages: ['Failed.'] }));

      it('does not ask the decision log to refetch', () => {
        expect(refetchDecisionLogIfQuickActionApplied).not.toHaveBeenCalled();
      });
    });
  });

  it('calls the work item query', async () => {
    await createComponent();

    expect(workItemResponseHandler).toHaveBeenCalled();
  });

  it('skips calling the work item query when missing workItemIid', async () => {
    await createComponent({ workItemIid: '', isEditing: false });

    expect(workItemResponseHandler).not.toHaveBeenCalled();
  });

  it('wrapper adds `internal-note` class when internal thread', async () => {
    await createComponent({ isInternalThread: true });

    expect(wrapper.attributes('class')).toContain('internal-note');
  });

  describe('when the notes query is cached', () => {
    // The cache read in `addDiscussionToCache` must resolve the same branch of
    // `workItemNotesByIidQuery` that `work_item_notes.vue` wrote, otherwise the
    // read misses, the update is silently skipped, and the new note only ever
    // reaches the list via the (racy) `workItemNoteCreated` subscription.
    // See https://gitlab.com/gitlab-org/quality/test-failure-issues/-/work_items/43757
    const notesQueryVariables = {
      fullPath: 'test-project-path',
      iid: '1',
    };

    const readCachedDiscussionIds = () => {
      const cached = apolloProvider.clients.defaultClient.cache.readQuery({
        query: workItemNotesByIidQuery,
        variables: notesQueryVariables,
      });
      const notesWidget = findNotesWidget(cached.namespace.workItem);

      return notesWidget.discussions.nodes.map(({ id }) => id);
    };

    const seedNotesCache = (id) => {
      const { workItem } = mockWorkItemNotesByIidResponse.data.namespace;

      apolloProvider.clients.defaultClient.cache.writeQuery({
        query: workItemNotesByIidQuery,
        variables: notesQueryVariables,
        data: {
          namespace: {
            __typename: 'Project',
            id: 'gid://gitlab/Project/1',
            workItem: {
              ...workItem,
              id,
              iid: '1',
            },
          },
        },
      });
    };

    it('adds the newly created note to the cached discussions', async () => {
      await createComponent();
      seedNotesCache(wrapper.props('workItemId'));

      const discussionIdsBefore = readCachedDiscussionIds();

      findCommentForm().vm.$emit('submit-form', { commentText: 'Main comment' });
      await waitForPromises();

      expect(readCachedDiscussionIds()).toEqual([
        ...discussionIdsBefore,
        'gid://gitlab/Discussion/c872ba2d7d3eb780d2255138d67ca8b04f65b122',
      ]);
    });

    it('keeps the cached discussions when the work item is refetched after a type change', async () => {
      await createComponent({
        mutationHandler: jest.fn().mockResolvedValue(
          createWorkItemNoteResponse({
            errors: ['Commands only Type changed successfully.', 'Command names ["type"]'],
          }),
        ),
      });
      seedNotesCache(wrapper.props('workItemId'));

      const discussionIdsBefore = readCachedDiscussionIds();
      const fetchesBefore = workItemResponseHandler.mock.calls.length;

      workItemResponseHandler.mockResolvedValue(
        workItemByIidResponseFactory({
          updatedAt: '2023-01-01T13:00:00Z',
          features: {},
        }),
      );
      findCommentForm().vm.$emit('submit-form', { commentText: '/type Issue' });
      await waitForPromises();

      expect(readCachedDiscussionIds()).toEqual([
        ...discussionIdsBefore,
        'gid://gitlab/Discussion/c872ba2d7d3eb780d2255138d67ca8b04f65b122',
      ]);
      expect(workItemResponseHandler.mock.calls.length).toBeGreaterThan(fetchesBefore);
    });
  });

  describe('when work item `createNote` permission is false', () => {
    it('cannot add comment', async () => {
      await createComponent({ isEditing: false, canCreateNote: false });

      expect(findCommentForm().exists()).toBe(false);
    });

    describe('when project is not archived', () => {
      it('shows locked component', async () => {
        await createComponent({ isEditing: false, canCreateNote: false, archived: false });

        expect(findWorkItemLockedComponent().exists()).toBe(true);
      });
    });

    describe('when project is archived', () => {
      it('does not show locked component', async () => {
        await createComponent({ isEditing: false, canCreateNote: false, archived: true });

        expect(findWorkItemLockedComponent().exists()).toBe(false);
      });
    });
  });

  describe('email participants', () => {
    it('sets `hasEmailParticipantsWidget` prop to `true` for comment form by default', async () => {
      await createComponent();

      expect(findCommentForm().props('hasEmailParticipantsWidget')).toBe(true);
    });

    describe('when email participants widget is not available', () => {
      it('sets `hasEmailParticipantsWidget` prop to `false` for comment form', async () => {
        await createComponent({ emailParticipantsWidgetPresent: false });

        expect(findCommentForm().props('hasEmailParticipantsWidget')).toBe(false);
      });
    });
  });

  describe('Resolve Discussion button', () => {
    it('renders resolve discussion button when discussion is resolvable', async () => {
      await createComponent({ isDiscussionResolvable: true, isEditing: false });

      expect(findResolveDiscussionButton().exists()).toBe(true);
    });

    it('does not render resolve discussion button when discussion is not resolvable', async () => {
      await createComponent({ isDiscussionResolvable: false, isEditing: false });

      expect(findResolveDiscussionButton().exists()).toBe(false);
    });

    it('does not render resolve discussion button when it is a new discussion', async () => {
      await createComponent({
        isDiscussionResolvable: false,
        isEditing: false,
        isNewDiscussion: true,
      });

      expect(findResolveDiscussionButton().exists()).toBe(false);
    });

    it('emits `resolve` event when resolve discussion button is clicked', async () => {
      await createComponent({ isDiscussionResolvable: true, isEditing: false });

      findResolveDiscussionButton().vm.$emit('on-click');

      expect(wrapper.emitted('resolve')).toHaveLength(1);
    });

    it('emits `resolve` with the reply when the comment form resolves on submit', async () => {
      await createComponent({ isDiscussionResolvable: true });

      findCommentForm().vm.$emit('toggle-resolve-discussion');

      expect(wrapper.emitted('resolve')).toEqual([[{ withReply: true }]]);
    });

    it('passes correct props to resolve discussion button', async () => {
      await createComponent({
        isDiscussionResolvable: true,
        isDiscussionResolved: false,
        isResolving: true,
        isEditing: false,
      });

      expect(findResolveDiscussionButton().props()).toMatchObject({
        isResolving: true,
        buttonTitle: 'Resolve thread',
      });
    });

    describe('when the discussion is resolved', () => {
      beforeEach(async () => {
        await createComponent({
          isDiscussionResolvable: true,
          isDiscussionResolved: true,
          isEditing: false,
        });
      });

      it('emits `resolve` to reopen the thread when the button is clicked', () => {
        findResolveDiscussionButton().vm.$emit('on-click');

        expect(wrapper.emitted('resolve')).toEqual([[]]);
      });
    });
  });

  it('passes the `parentId` prop down to the `WorkItemCommentForm` component', async () => {
    await createComponent({ parentId: 'example-id' });

    expect(findCommentForm().props('parentId')).toBe('example-id');
  });

  it('passes hideFullscreenMarkdownButton to comment form', async () => {
    await createComponent({ hideFullscreenMarkdownButton: true });

    expect(findCommentForm().props('hideFullscreenMarkdownButton')).toBe(true);
  });

  it('marks the comment form as a reply form', async () => {
    await createComponent();

    expect(findCommentForm().props('isReplyForm')).toBe(true);
  });

  describe('when a child hierarchy quick action is applied', () => {
    const successfulChildActionResponse = createWorkItemNoteResponse({
      messages: ['Added child item #2.'],
    });

    let mutationHandler;
    let refetchQueries;

    beforeEach(async () => {
      mutationHandler = jest.fn().mockResolvedValue(successfulChildActionResponse);
      await createComponent({ mutationHandler });
      refetchQueries = jest
        .spyOn(apolloProvider.clients.defaultClient, 'refetchQueries')
        .mockResolvedValue([]);
    });

    it.each(['/add_child #2', '/remove_child #2', '/ADD_CHILD 2'])(
      'refetches the work item tree query after %s succeeds',
      async (commentText) => {
        findCommentForm().vm.$emit('submit-form', { commentText });
        await waitForPromises();

        expect(refetchQueries).toHaveBeenCalledWith({ include: [getWorkItemTreeQuery] });
      },
    );

    it.each(['/label ~Label', '/add_children #2', '/add_childhood #2'])(
      'does not refetch the tree for %s',
      async (commentText) => {
        findCommentForm().vm.$emit('submit-form', { commentText });
        await waitForPromises();

        expect(refetchQueries).not.toHaveBeenCalled();
      },
    );

    describe('when /add_child fails', () => {
      beforeEach(async () => {
        mutationHandler.mockResolvedValue(
          createWorkItemNoteResponse({
            errorMessages: ['Failed to add child item.'],
            messages: ['Added child item #2.'],
          }),
        );

        findCommentForm().vm.$emit('submit-form', { commentText: '/add_child #2' });
        await waitForPromises();
      });

      it('does not refetch the tree', () => {
        expect(refetchQueries).not.toHaveBeenCalled();
      });
    });
  });
});
