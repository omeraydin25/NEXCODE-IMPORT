import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { GlFormCharacterCount, GlFormTextarea, GlIcon, GlLoadingIcon } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import MemoryEditor, { AUTOSAVE_DELAY_MS } from 'ee/ai/user_memory/components/memory_editor.vue';
import MemoryEmptyState from 'ee/ai/user_memory/components/memory_empty_state.vue';
import { USER_MEMORY_DISABLED_ERROR } from 'ee/ai/user_memory/constants';
import getAiUserMemory from 'ee/ai/user_memory/graphql/queries/user_memory.query.graphql';
import aiUserMemoryUpdate from 'ee/ai/user_memory/graphql/mutations/update_user_memory.mutation.graphql';

jest.mock('~/alert');

Vue.use(VueApollo);

const SCOPE = { namespaceId: 'gid://gitlab/Group/22' };
const MAX_LENGTH = 5000;
const SAVED = 'Use tabs.';
const GROUP_NAME = 'Acme Corp';
const TWO_DAYS_AGO = new Date(Date.now() - 2 * 24 * 60 * 60 * 1000).toISOString();

const memoryResponse = (content) => ({
  data: {
    currentUser: {
      __typename: 'CurrentUser',
      id: 'gid://gitlab/User/1',
      aiUserMemory:
        content === null ? null : { __typename: 'AiUserMemory', content, updatedAt: TWO_DAYS_AGO },
    },
  },
});

const updateResponse = (errors = [], content = null) => ({
  data: {
    aiUserMemoryUpdate: {
      __typename: 'AiUserMemoryUpdatePayload',
      userMemory: content && { __typename: 'AiUserMemory', content, updatedAt: TWO_DAYS_AGO },
      errors,
    },
  },
});
const saveHandler = () => jest.fn(({ content }) => Promise.resolve(updateResponse([], content)));

describe('MemoryEditor', () => {
  let wrapper;
  let queryHandler;
  let mutationHandler;

  const createComponent = ({
    content = SAVED,
    mutation,
    groupName = GROUP_NAME,
    scope = SCOPE,
    handler = jest.fn().mockResolvedValue(memoryResponse(content)),
    attachTo,
  } = {}) => {
    queryHandler = handler;
    mutationHandler = mutation ? jest.fn().mockResolvedValue(mutation) : saveHandler();

    wrapper = mountExtended(MemoryEditor, {
      apolloProvider: createMockApollo([
        [getAiUserMemory, queryHandler],
        [aiUserMemoryUpdate, mutationHandler],
      ]),
      propsData: { scope, groupName, maxLength: MAX_LENGTH },
      stubs: { MemoryEmptyState: true },
      attachTo,
    });
  };

  const findTextarea = () => wrapper.findComponent(GlFormTextarea);
  const findCount = () => wrapper.findComponent(GlFormCharacterCount);
  const findSaveStatus = () => wrapper.findByTestId('save-status');
  const findSavedStatus = () => wrapper.findByTestId('saved-status');
  const findUndoButton = () => wrapper.findComponentByTestId('undo-button');
  const findHeading = () => wrapper.findByTestId('memory-heading');
  const findOverLimitStatus = () => wrapper.findByTestId('over-limit-status');
  const findEmptyState = () => wrapper.findComponent(MemoryEmptyState);
  const type = async (value) => {
    findTextarea().vm.$emit('input', value);
    await nextTick();
  };
  const autosave = async () => {
    jest.advanceTimersByTime(AUTOSAVE_DELAY_MS);
    await waitForPromises();
  };
  const holdNextSave = () => {
    let finish;
    mutationHandler.mockImplementationOnce(
      () =>
        new Promise((resolve) => {
          finish = resolve;
        }),
    );
    return (content) => finish(updateResponse([], content));
  };

  describe('when memory loads', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('queries memory for the namespace and shows it', () => {
      expect(queryHandler).toHaveBeenCalledWith(SCOPE);
      expect(findTextarea().props('value')).toBe(SAVED);
    });

    it('labels the textarea with a heading that names the group', () => {
      expect(findHeading().text()).toBe('What GitLab Duo remembers in Acme Corp');
      expect(findTextarea().attributes('aria-labelledby')).toBe(findHeading().attributes('id'));
    });

    it('shows when the memory was last saved, with no Undo', () => {
      expect(findSavedStatus().text()).toBe('Saved 2 days ago');
      expect(findUndoButton().exists()).toBe(false);
    });

    it('counts characters against the limit from the prop, with a thousands separator', () => {
      expect(findCount().props('limit')).toBe(MAX_LENGTH);
      expect(findCount().text()).toContain('4,991 characters remaining');
    });

    it('counts characters over the limit when the text is too long', async () => {
      await type('a'.repeat(MAX_LENGTH + 10));

      expect(findCount().text()).toContain('10 characters over limit');
    });

    describe('counts code points, as the backend does', () => {
      it('counts an emoji as 1 character', async () => {
        await type('😀'.repeat(10));

        expect(findCount().text()).toContain('4,990 characters remaining');
      });

      it('counts each code point of a joined emoji', async () => {
        await type('👨‍👩‍👧');

        expect(findCount().text()).toContain('4,995 characters remaining');
      });

      it('counts emoji over the limit by code points', async () => {
        await type('😀'.repeat(MAX_LENGTH + 1));

        expect(findCount().text()).toContain('1 character over limit');
      });

      it('shows no characters remaining at the limit', async () => {
        await type(`${'😀'.repeat(MAX_LENGTH - 1)}a`);

        expect(findCount().text()).toContain('0 characters remaining');
      });
    });
  });

  describe('autosave', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('saves after the user stops typing', async () => {
      await type('Use spaces.');

      expect(findSavedStatus().exists()).toBe(false);
      expect(mutationHandler).not.toHaveBeenCalled();

      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(1);
      expect(mutationHandler).toHaveBeenCalledWith({
        ...SCOPE,
        content: 'Use spaces.',
      });
      expect(findSavedStatus().text()).toMatch(/^Saved just now\s+·\s+Undo$/);
      expect(createAlert).not.toHaveBeenCalled();
      expect(wrapper.emitted('save')).toHaveLength(1);
    });

    it('announces the save status to assistive technology', async () => {
      await type('Use spaces.');
      await autosave();

      expect(findSaveStatus().attributes('role')).toBe('status');
      expect(findSaveStatus().text()).toContain('Saved just now');
    });

    it('shows a green check and an Undo link', async () => {
      await type('Use spaces.');
      await autosave();

      expect(findSavedStatus().findComponent(GlIcon).props()).toMatchObject({
        name: 'check',
        variant: 'success',
      });
      expect(findUndoButton().props('variant')).toBe('link');
    });

    it('sends null once when only whitespace is left and does not loop', async () => {
      await type('   ');
      await autosave();
      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(1);
      expect(mutationHandler).toHaveBeenCalledWith({ ...SCOPE, content: null });
    });

    it('does not save content over the limit and marks the field', async () => {
      await type('x'.repeat(MAX_LENGTH + 1));
      await autosave();

      expect(mutationHandler).not.toHaveBeenCalled();
      expect(findTextarea().props('state')).toBe(false);
      expect(findCount().text()).toContain('1 character over limit');
      expect(findOverLimitStatus().text()).toBe(
        'Not saved. Remove 1 character to save your changes.',
      );
      expect(findSavedStatus().exists()).toBe(false);
    });

    describe('counts code points, as the backend does', () => {
      it('saves emoji text at the limit', async () => {
        const content = '😀'.repeat(MAX_LENGTH);
        await type(content);
        await autosave();

        expect(mutationHandler).toHaveBeenCalledWith({ ...SCOPE, content });
        expect(findTextarea().props('state')).toBe(null);
        expect(findOverLimitStatus().exists()).toBe(false);
      });

      it('does not save emoji text over the limit and counts the extra code points', async () => {
        await type('😀'.repeat(MAX_LENGTH + 1));
        await autosave();

        expect(mutationHandler).not.toHaveBeenCalled();
        expect(findTextarea().props('state')).toBe(false);
        expect(findOverLimitStatus().text()).toBe(
          'Not saved. Remove 1 character to save your changes.',
        );
      });
    });

    it('saves pending edits when the editor closes', async () => {
      await type('Unsaved');

      wrapper.destroy();
      await waitForPromises();

      expect(mutationHandler).toHaveBeenCalledWith({
        ...SCOPE,
        content: 'Unsaved',
      });
    });

    it('keeps the editor and Undo visible after the user clears all text', async () => {
      await type('');
      await autosave();

      expect(findTextarea().exists()).toBe(true);
      expect(findEmptyState().exists()).toBe(false);
      expect(findUndoButton().exists()).toBe(true);
    });

    it('reschedules a save when the draft diverged while a save was in flight', async () => {
      const resolveSave = holdNextSave();

      await type('B');
      jest.advanceTimersByTime(AUTOSAVE_DELAY_MS);
      await nextTick();
      await type('A');

      resolveSave('B');
      await waitForPromises();
      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(2);
      expect(mutationHandler).toHaveBeenLastCalledWith({ ...SCOPE, content: 'A' });
    });

    it('does not save early while the user is still typing after a save returns', async () => {
      const resolveFirst = holdNextSave();

      await type('B');
      await autosave();
      await type('BC');
      jest.advanceTimersByTime(AUTOSAVE_DELAY_MS / 2);
      resolveFirst('B');
      await waitForPromises();
      await type('BCD');

      jest.advanceTimersByTime(AUTOSAVE_DELAY_MS / 2);
      await waitForPromises();

      expect(mutationHandler).toHaveBeenCalledTimes(1);

      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(2);
      expect(mutationHandler).toHaveBeenLastCalledWith({ ...SCOPE, content: 'BCD' });
    });

    it('does not re-save or lose the undo target after a raced-ahead save catches up', async () => {
      const resolveFirst = holdNextSave();

      await type('B');
      jest.advanceTimersByTime(AUTOSAVE_DELAY_MS);
      await nextTick();
      await type('A');
      await autosave();

      resolveFirst('B');
      await waitForPromises();
      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(2);
      expect(findUndoButton().exists()).toBe(true);
    });

    it('does not re-save or lose the undo target when the draft returns to the in-flight content', async () => {
      const resolveFirst = holdNextSave();

      await type('A');
      await autosave();
      await type('AB');
      await type('A');

      resolveFirst('A');
      await waitForPromises();
      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(1);

      findUndoButton().vm.$emit('click');
      await waitForPromises();

      expect(mutationHandler).toHaveBeenLastCalledWith({ ...SCOPE, content: SAVED });
    });
  });

  describe('when the page unloads', () => {
    const unloadPage = () => {
      const event = new Event('beforeunload', { cancelable: true });
      window.dispatchEvent(event);
      return event;
    };

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('does nothing when there is nothing to save', () => {
      expect(unloadPage().defaultPrevented).toBe(false);
      expect(mutationHandler).not.toHaveBeenCalled();
    });

    it('saves pending edits and warns the user', async () => {
      await type('Unsaved');

      expect(unloadPage().defaultPrevented).toBe(true);

      await waitForPromises();
      expect(mutationHandler).toHaveBeenCalledWith({ ...SCOPE, content: 'Unsaved' });
    });

    it('warns about unsaved over-limit text without trying to save it', async () => {
      await type('a'.repeat(MAX_LENGTH + 10));

      expect(unloadPage().defaultPrevented).toBe(true);

      await waitForPromises();
      expect(mutationHandler).not.toHaveBeenCalled();
    });

    it('warns about text left dirty by a failed save', async () => {
      mutationHandler.mockResolvedValue(updateResponse(['Content is too long']));
      await type('Unsaved');
      await autosave();
      expect(findTextarea().props('value')).toBe('Unsaved');

      expect(unloadPage().defaultPrevented).toBe(true);
    });
  });

  describe('when a save fails', () => {
    it('shows the payload error, keeps the draft and emits save-error', async () => {
      createComponent({ mutation: updateResponse(['Content is too long']) });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();

      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Content is too long' }),
      );
      expect(findTextarea().props('value')).toBe('Use spaces.');
      expect(findSavedStatus().exists()).toBe(false);
      expect(wrapper.emitted('save-error')).toEqual([['Content is too long']]);
      expect(wrapper.emitted('save')).toBeUndefined();
    });

    it('emits the GraphQL error message and shows a generic alert', async () => {
      createComponent({ mutation: { errors: [{ message: 'Internal error' }] } });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();

      expect(wrapper.emitted('save-error')).toEqual([['Internal error']]);
      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Could not save your memory. Try again.' }),
      );
    });

    it.each`
      case                 | mutation
      ${'a payload error'} | ${updateResponse([USER_MEMORY_DISABLED_ERROR])}
      ${'a GraphQL error'} | ${{ errors: [{ message: USER_MEMORY_DISABLED_ERROR }] }}
    `('emits memory-off as $case and leaves the alert to the page', async ({ mutation }) => {
      createComponent({ mutation });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();

      expect(wrapper.emitted('save-error')).toEqual([[USER_MEMORY_DISABLED_ERROR]]);
      expect(createAlert).not.toHaveBeenCalled();
      expect(findTextarea().props('value')).toBe('Use spaces.');
    });

    it('dismisses the alert after the next save works', async () => {
      const dismiss = jest.fn();
      createAlert.mockReturnValue({ dismiss });
      createComponent({ mutation: updateResponse(['Content is too long']) });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();

      mutationHandler.mockResolvedValue(updateResponse([], 'Use spaces!'));
      await type('Use spaces!');
      await autosave();

      expect(dismiss).toHaveBeenCalled();
      expect(findSavedStatus().exists()).toBe(true);
    });

    it('dismisses the previous alert when a second save also fails', async () => {
      const dismiss = jest.fn();
      createAlert.mockReturnValue({ dismiss });
      createComponent({ mutation: updateResponse(['Content is too long']) });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();

      await type('Use spaces!');
      await autosave();

      expect(dismiss).toHaveBeenCalledTimes(1);
      expect(createAlert).toHaveBeenCalledTimes(2);
    });
  });

  describe('when there is no memory', () => {
    beforeEach(async () => {
      createComponent({ content: null });
      await waitForPromises();
    });

    it('shows the empty state and no textarea', () => {
      expect(findEmptyState().exists()).toBe(true);
      expect(findTextarea().exists()).toBe(false);
    });

    it('opens a focused, empty textarea when the user adds memory', async () => {
      findEmptyState().vm.$emit('add');
      await nextTick();

      expect(findEmptyState().exists()).toBe(false);
      expect(findTextarea().props()).toMatchObject({ value: '', autofocus: true });
      expect(findSavedStatus().exists()).toBe(false);
    });
  });

  describe('undo', () => {
    beforeEach(async () => {
      createComponent({ attachTo: document.body });
      await waitForPromises();
      await type('Use spaces.');
      await autosave();
    });

    it('restores and saves the content from before the last save', async () => {
      findUndoButton().vm.$emit('click');
      await waitForPromises();

      expect(mutationHandler).toHaveBeenCalledTimes(2);
      expect(mutationHandler).toHaveBeenLastCalledWith({
        ...SCOPE,
        content: SAVED,
      });
      expect(findTextarea().props('value')).toBe(SAVED);
      expect(findSavedStatus().text()).toBe('Saved just now');
      expect(findUndoButton().exists()).toBe(false);
    });

    it('moves focus to the textarea, because the Undo button goes away', async () => {
      findUndoButton().vm.$emit('click');
      await waitForPromises();

      expect(document.activeElement).toBe(findTextarea().element);
    });

    it('does not queue a second save', async () => {
      findUndoButton().vm.$emit('click');
      await waitForPromises();
      await autosave();

      expect(mutationHandler).toHaveBeenCalledTimes(2);
    });

    it('shows the error and leaves the restored text unsaved when the undo fails', async () => {
      mutationHandler.mockResolvedValue(updateResponse(['Something went wrong']));

      findUndoButton().vm.$emit('click');
      await waitForPromises();

      expect(createAlert).toHaveBeenCalledWith(
        expect.objectContaining({ message: 'Something went wrong' }),
      );
      expect(findTextarea().props('value')).toBe(SAVED);
      expect(findSavedStatus().exists()).toBe(false);
    });
  });

  it('passes the group name to the empty state', async () => {
    createComponent({ content: null });
    await waitForPromises();

    expect(findEmptyState().props('groupName')).toBe(GROUP_NAME);
    expect(findHeading().exists()).toBe(false);
  });

  it('shows a loading icon and no editor while loading', () => {
    createComponent();

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
    expect(findTextarea().exists()).toBe(false);
  });

  it('shows an error and hides the editor when loading fails, so autosave cannot overwrite unseen memory', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('boom')) });
    await waitForPromises();

    expect(createAlert).toHaveBeenCalledWith(
      expect.objectContaining({ message: 'Could not load your memory. Refresh the page.' }),
    );
    expect(findTextarea().exists()).toBe(false);
  });

  it('queries and saves memory for the organization scope', async () => {
    const scope = { organizationId: 'gid://gitlab/Organizations::Organization/1' };
    createComponent({ scope, groupName: '' });
    await waitForPromises();

    expect(queryHandler).toHaveBeenCalledWith(scope);
    expect(findTextarea().props('value')).toBe(SAVED);

    await type('Use spaces.');
    await autosave();

    expect(mutationHandler).toHaveBeenCalledWith({ ...scope, content: 'Use spaces.' });
  });

  it('shows a generic heading without a group name', async () => {
    createComponent({ groupName: '' });
    await waitForPromises();

    expect(findHeading().text()).toBe('What GitLab Duo remembers');
  });
});
