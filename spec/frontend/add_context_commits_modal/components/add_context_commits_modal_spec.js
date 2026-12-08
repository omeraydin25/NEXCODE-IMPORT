import { GlModal, GlFilteredSearch, GlTabs } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import Vue, { nextTick } from 'vue';
import { createTestingPinia } from '@pinia/testing';
import { PiniaVuePlugin } from 'pinia';
import getDiffWithCommit from 'test_fixtures/merge_request_diffs/with_commit.json';
import AddReviewItemsModal from '~/add_context_commits_modal/components/add_context_commits_modal_wrapper.vue';
import ReviewTabContainer from '~/add_context_commits_modal/components/review_tab_container.vue';
import { useAddContextCommits } from '~/add_context_commits_modal/store';

Vue.use(PiniaVuePlugin);

describe('AddContextCommitsModal', () => {
  let wrapper;
  let pinia;
  let store;
  const { commit } = getDiffWithCommit;
  const selectedCommit = { ...commit, isSelected: true };
  const deselectedCommit = { ...commit, isSelected: false };

  const createWrapper = (props = {}) => {
    wrapper = shallowMount(AddReviewItemsModal, {
      global: { plugins: [pinia] },
      propsData: {
        contextCommitsPath: '',
        targetBranch: 'main',
        mergeRequestIid: 1,
        projectId: 1,
        ...props,
      },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findTabs = () => wrapper.findComponent(GlTabs);
  const findCommitList = (tabIndex) => wrapper.findAllComponents(ReviewTabContainer).at(tabIndex);
  const findSearch = () => wrapper.findComponent(GlFilteredSearch);
  const findAuthorToken = () =>
    findSearch()
      .props('availableTokens')
      .find((token) => token.type === 'author');

  beforeEach(() => {
    pinia = createTestingPinia();
    store = useAddContextCommits();
    createWrapper();
  });

  it('renders modal with 2 tabs', () => {
    expect(wrapper.element).toMatchSnapshot();
  });

  it('an ok button labeled "Save changes"', () => {
    expect(findModal().attributes('ok-title')).toEqual('Save changes');
  });

  describe('when in first tab, renders a modal with', () => {
    it('renders the search box component', () => {
      expect(findSearch().exists()).toBe(true);
    });

    it('wires the author token to the fetchAuthors action via the `fetchUsers` config key', () => {
      const authorToken = findAuthorToken();

      expect(authorToken.fetchUsers).toEqual(expect.any(Function));
    });

    it('when user submits after entering filters in search box, then it calls action "searchCommits"', () => {
      const search = [
        'abcd',
        {
          type: 'author',
          value: { operator: '=', data: 'abhi' },
        },
        {
          type: 'committed-before-date',
          value: { operator: '=', data: '2022-10-31' },
        },
        {
          type: 'committed-after-date',
          value: { operator: '=', data: '2022-10-28' },
        },
      ];
      findSearch().vm.$emit('submit', search);
      expect(store.searchCommits).toHaveBeenCalledWith({
        search: 'abcd',
        author: 'abhi',
        committed_before: '2022-10-31',
        committed_after: '2022-10-28',
      });
    });

    it('disabled ok button when no row is selected', () => {
      expect(findModal().attributes('ok-disabled')).toBe('true');
    });

    it('enabled ok button when atleast one row is selected', async () => {
      store.selectedCommits = [{ ...commit, isSelected: true }];
      await nextTick();
      expect(findModal().attributes('ok-disabled')).toBe(undefined);
    });
  });

  describe('when in second tab, renders a modal with', () => {
    beforeEach(async () => {
      findTabs().vm.$emit('input', 1);
      await nextTick();
    });
    it('a disabled ok button when no row is selected', () => {
      expect(findModal().attributes('ok-disabled')).toBe('true');
    });

    it('an enabled ok button when atleast one row is selected', async () => {
      store.selectedCommits = [{ ...commit, isSelected: true }];
      await nextTick();
      expect(findModal().attributes('ok-disabled')).toBe(undefined);
    });

    it('a disabled ok button in first tab, when row is selected in second tab', () => {
      createWrapper({ selectedContextCommits: [commit] });
      expect(wrapper.findComponent(GlModal).attributes('ok-disabled')).toBe('true');
    });
  });

  describe('deselecting commits', () => {
    beforeEach(() => {
      store.commits = [selectedCommit];
      store.selectedCommits = [selectedCommit];
    });

    it('removes a commit from the selection immediately on the first tab', () => {
      findCommitList(0).vm.$emit('handle-commit-select', [0, false]);

      expect(store.setCommits).toHaveBeenCalledWith({ commits: [deselectedCommit] });
      expect(store.setSelectedCommits).toHaveBeenCalledWith([]);
    });

    describe('when on the second tab', () => {
      const otherCommit = { ...commit, short_id: 'other', isSelected: false };

      beforeEach(async () => {
        store.commits = [otherCommit, selectedCommit];
        findTabs().vm.$emit('input', 1);
        await nextTick();
      });

      it('keeps a deselected commit in the selection', () => {
        findCommitList(1).vm.$emit('handle-commit-select', [0, false]);

        expect(store.setCommits).toHaveBeenCalledWith({
          commits: [otherCommit, deselectedCommit],
        });
        expect(store.setSelectedCommits).toHaveBeenLastCalledWith([deselectedCommit]);
      });

      describe('when returning to the first tab', () => {
        beforeEach(async () => {
          store.commits = [otherCommit, deselectedCommit];
          store.selectedCommits = [deselectedCommit];
          findTabs().vm.$emit('input', 0);
          await nextTick();
        });

        it('removes the deselected commit from the selection', () => {
          expect(store.setSelectedCommits).toHaveBeenLastCalledWith([]);
        });
      });
    });

    it('marks an existing context commit for removal', () => {
      store.contextCommits = [selectedCommit];

      findCommitList(0).vm.$emit('handle-commit-select', [0, false]);

      expect(store.setToRemoveCommits).toHaveBeenCalledWith([commit.short_id]);
    });
  });

  describe('has an ok button when clicked calls action', () => {
    describe('when only new commits are to be added', () => {
      beforeEach(async () => {
        store.selectedCommits = [{ ...commit, isSelected: true }];
        findModal().vm.$emit('ok');
        await nextTick();
      });

      it('"createContextCommits"', () => {
        expect(store.createContextCommits).toHaveBeenCalledWith({
          commits: [{ ...commit, isSelected: true }],
          forceReload: true,
        });
      });
    });

    describe('when only added commits are to be removed', () => {
      beforeEach(async () => {
        store.toRemoveCommits = [commit.short_id];
        findModal().vm.$emit('ok');
        await nextTick();
      });

      it('"removeContextCommits"', () => {
        expect(store.removeContextCommits).toHaveBeenCalledWith(true);
      });
    });

    describe('when new commits are to be added and old commits are to be removed', () => {
      beforeEach(async () => {
        store.selectedCommits = [{ ...commit, isSelected: true }];
        store.toRemoveCommits = [commit.short_id];
        findModal().vm.$emit('ok');
        await nextTick();
      });

      it('"createContextCommits" and "removeContextCommits"', () => {
        expect(store.createContextCommits).toHaveBeenCalledWith({
          commits: [{ ...commit, isSelected: true }],
        });
        expect(store.removeContextCommits).toHaveBeenCalledWith();
      });
    });
  });

  describe('has a cancel button when clicked', () => {
    it('does not call "createContextCommits" or "removeContextCommits"', () => {
      findModal().vm.$emit('cancel');
      expect(store.createContextCommits).not.toHaveBeenCalled();
      expect(store.removeContextCommits).not.toHaveBeenCalled();
    });
  });

  describe('when model is closed by clicking the "X" button or by pressing "ESC" key', () => {
    it('does not call "createContextCommits" or "removeContextCommits"', () => {
      findModal().vm.$emit('close');
      expect(store.createContextCommits).not.toHaveBeenCalled();
      expect(store.removeContextCommits).not.toHaveBeenCalled();
    });
  });

  it('resets the tab and commit state on hide', async () => {
    findTabs().vm.$emit('input', 1);
    await nextTick();
    expect(findTabs().props('value')).toBe(1);

    findModal().vm.$emit('hide');
    await nextTick();

    expect(findTabs().props('value')).toBe(0);
    expect(store.resetModalState).toHaveBeenCalledWith();
  });
});
