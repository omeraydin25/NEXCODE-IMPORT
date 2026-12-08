import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlAvatarLabeled, GlCollapsibleListbox } from '@gitlab/ui';
import { stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import setWindowLocation from 'helpers/set_window_location_helper';
import MemoryGroupSelector from 'ee/ai/user_memory/components/memory_group_selector.vue';
import getMemoryGroups from 'ee/ai/user_memory/graphql/queries/get_memory_groups.query.graphql';
import { acme, beta, groupsResponse as response } from '../mock_data';

Vue.use(VueApollo);

const manyGroups = (n) =>
  Array.from({ length: n }, (_, i) => ({
    ...acme,
    id: `gid://gitlab/Group/${i + 1}`,
    name: `Group ${i + 1}`,
    fullPath: `group-${i + 1}`,
  }));
const listItemStub = stubComponent(GlCollapsibleListbox, {
  props: ['items'],
  template: `<div><div v-for="item in items" :key="item.value">
    <slot name="list-item" :item="item"></slot></div><slot name="footer"></slot></div>`,
});
const toggleStub = stubComponent(GlCollapsibleListbox, {
  template: `<div><slot name="toggle"></slot></div>`,
});

describe('MemoryGroupSelector', () => {
  let wrapper;
  let handler;
  let accessible;

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findToggle = () => wrapper.findComponentByTestId('group-toggle');
  const groupParam = () => new URLSearchParams(window.location.search).get('group_id');

  const createComponent = async (props = {}, stubs = {}) => {
    wrapper = shallowMountExtended(MemoryGroupSelector, {
      apolloProvider: createMockApollo([[getMemoryGroups, handler]]),
      propsData: props,
      stubs: { GlCollapsibleListbox: toggleStub, ...stubs },
    });
    await waitForPromises();
  };

  beforeEach(() => {
    accessible = [acme, beta];
    handler = jest.fn(({ ids, search }) => {
      if (ids) return Promise.resolve(response(accessible.filter((g) => ids.includes(g.id))));
      return Promise.resolve(
        response(accessible.filter((g) => !search || g.name.includes(search))),
      );
    });
  });

  describe('initial group', () => {
    it('shows the selected group avatar inside a tertiary toggle button', async () => {
      await createComponent({ defaultGroupId: beta.id });

      expect(wrapper.findComponentByTestId('group-toggle-avatar').props()).toMatchObject({
        src: '/b.png',
        entityId: 2,
        entityName: 'Beta',
        shape: 'rect',
      });
      expect(findToggle().props('category')).toBe('tertiary');
      expect(findToggle().text()).toBe('Memory for: Beta');
      expect(findListbox().props('isCheckCentered')).toBe(true);
    });

    it('tells assistive technology that the toggle opens a listbox', async () => {
      await createComponent({ defaultGroupId: acme.id });

      expect(findToggle().attributes('aria-haspopup')).toBe('listbox');
      expect(findToggle().attributes('aria-expanded')).toBe('false');

      await findListbox().vm.$emit('shown');
      expect(findToggle().attributes('aria-expanded')).toBe('true');

      await findListbox().vm.$emit('hidden');
      expect(findToggle().attributes('aria-expanded')).toBe('false');
    });

    it('shows no toggle avatar when no group is selected', async () => {
      await createComponent();

      expect(wrapper.findComponentByTestId('group-toggle-avatar').exists()).toBe(false);
    });

    it('uses the group from the URL', async () => {
      setWindowLocation('?group_id=2');
      await createComponent({ defaultGroupId: acme.id });

      expect(findListbox().props('selected')).toBe(beta.id);
      expect(findToggle().text()).toBe('Memory for: Beta');
      expect(wrapper.emitted('change')).toEqual([[beta]]);
      expect(findAlert().exists()).toBe(false);
    });

    it('uses the Default group and writes it to the URL without a new history entry', async () => {
      const replaceState = jest.spyOn(window.history, 'replaceState');
      const pushState = jest.spyOn(window.history, 'pushState');
      await createComponent({ defaultGroupId: acme.id });

      expect(findToggle().text()).toBe('Memory for: Acme Corp');
      expect(groupParam()).toBe('1');
      expect(replaceState).toHaveBeenCalled();
      expect(pushState).not.toHaveBeenCalled();
    });

    it.each(['99', 'abc'])(
      'warns and falls back to the Default group for group_id=%s',
      async (id) => {
        setWindowLocation(`?group_id=${id}`);
        await createComponent({ defaultGroupId: acme.id });

        expect(findAlert().props('variant')).toBe('warning');
        expect(findAlert().text()).toContain('is not available to you');
        expect(wrapper.emitted('change')).toEqual([[acme]]);
        expect(groupParam()).toBe('1');
      },
    );

    it('selects nothing when there is no URL group and no Default group', async () => {
      await createComponent();

      expect(findToggle().text()).toBe('Select a top-level group');
      expect(wrapper.emitted('change')).toEqual([[null]]);
      expect(groupParam()).toBeNull();
    });

    it('shows an error when the groups cannot load', async () => {
      handler = jest.fn().mockRejectedValue(new Error('boom'));
      await createComponent({ defaultGroupId: acme.id });

      expect(findAlert().props('variant')).toBe('danger');
      expect(findAlert().text()).toContain('Unable to load your top-level groups');
    });
  });

  describe('list', () => {
    it('lists member top-level groups with avatars', async () => {
      await createComponent();

      expect(handler).toHaveBeenCalledWith({ search: '' });
      expect(findListbox().props('items')).toEqual([
        {
          value: acme.id,
          text: 'Acme Corp',
          fullPath: 'acme-corp',
          avatarUrl: null,
          entityId: 1,
        },
        {
          value: beta.id,
          text: 'Beta',
          fullPath: 'beta',
          avatarUrl: '/b.png',
          entityId: 2,
        },
      ]);
    });

    it('shows the header', async () => {
      await createComponent();

      expect(findListbox().props('headerText')).toBe('Switch top-level group');
    });

    it('shows the group count', async () => {
      await createComponent({}, { GlCollapsibleListbox: listItemStub });

      expect(wrapper.findByTestId('group-count').text()).toBe('2 groups');
    });

    it('shows two-line rows with the full path', async () => {
      await createComponent({}, { GlCollapsibleListbox: listItemStub });
      const rows = wrapper.findAllComponents(GlAvatarLabeled);

      expect(rows.at(1).props()).toMatchObject({ label: 'Beta', subLabel: 'beta' });
    });

    it('does not offer search with fewer than 8 groups', async () => {
      accessible = manyGroups(7);
      await createComponent();

      expect(findListbox().props('searchable')).toBe(false);
    });

    it('offers search with 8 or more groups and keeps it while a search narrows the list', async () => {
      accessible = manyGroups(8);
      await createComponent();

      expect(findListbox().props()).toMatchObject({
        searchable: true,
        searchPlaceholder: 'Search groups',
        noResultsText: 'No results found',
      });

      findListbox().vm.$emit('search', 'Group 2');
      await waitForPromises();

      expect(findListbox().props('items')).toHaveLength(1);
      expect(findListbox().props('searchable')).toBe(true);
    });

    it('searches on the server', async () => {
      await createComponent();
      findListbox().vm.$emit('search', 'Bet');
      await waitForPromises();

      expect(handler).toHaveBeenLastCalledWith({ search: 'Bet' });
      expect(findListbox().props('items')).toHaveLength(1);
    });

    it('keeps the full list for terms shorter than three characters', async () => {
      await createComponent();
      findListbox().vm.$emit('search', 'Be');
      await waitForPromises();

      expect(handler).toHaveBeenLastCalledWith({ search: '' });
      expect(findListbox().props('items')).toHaveLength(2);
    });

    it('restores the full list when a term is shortened below three characters', async () => {
      await createComponent();
      findListbox().vm.$emit('search', 'Bet');
      await waitForPromises();
      expect(findListbox().props('items')).toHaveLength(1);

      findListbox().vm.$emit('search', 'Be');
      await waitForPromises();

      expect(findListbox().props('items')).toHaveLength(2);
    });
  });

  describe('with exactly one group', () => {
    beforeEach(() => {
      accessible = [acme];
    });

    it('shows plain text instead of a dropdown', async () => {
      await createComponent({ defaultGroupId: acme.id });

      expect(findListbox().exists()).toBe(false);
      expect(wrapper.findComponentByTestId('single-group').props()).toMatchObject({
        label: 'Memory for: Acme Corp',
        entityName: 'Acme Corp',
        shape: 'rect',
      });
    });

    it('selects the group when there is no Default group', async () => {
      await createComponent();

      expect(wrapper.emitted('change').at(-1)).toEqual([acme]);
      expect(groupParam()).toBe('1');
    });
  });

  describe('selecting a group', () => {
    it('switches to the selected group', async () => {
      await createComponent({ defaultGroupId: acme.id });
      await findListbox().vm.$emit('select', beta.id);
      await waitForPromises();

      expect(wrapper.emitted('change').at(-1)).toEqual([beta]);
      expect(findListbox().props('selected')).toBe(beta.id);
      expect(groupParam()).toBe('2');
    });

    it('does nothing when the current group is selected again', async () => {
      await createComponent({ defaultGroupId: acme.id });
      findListbox().vm.$emit('select', acme.id);
      await waitForPromises();

      expect(wrapper.emitted('change')).toHaveLength(1);
    });
  });

  describe('recheckAccess', () => {
    it('keeps the group when the user still has access', async () => {
      await createComponent({ defaultGroupId: acme.id });
      await wrapper.vm.recheckAccess();

      expect(findAlert().exists()).toBe(false);
      expect(wrapper.emitted('change')).toHaveLength(1);
    });

    it('clears the group and refetches the list when access is lost', async () => {
      await createComponent({ defaultGroupId: acme.id });
      accessible = [beta, { ...beta, id: 'gid://gitlab/Group/3', name: 'Gamma' }];
      handler.mockClear();
      await wrapper.vm.recheckAccess();
      await waitForPromises();

      expect(findAlert().props('variant')).toBe('danger');
      expect(findAlert().text()).toContain('You no longer have access to this top-level group');
      expect(wrapper.emitted('change').at(-1)).toEqual([null]);
      expect(groupParam()).toBeNull();
      expect(handler).toHaveBeenCalledWith({ search: '' });
    });

    it('selects the last group left after access to the current one is lost', async () => {
      await createComponent({ defaultGroupId: acme.id });
      accessible = [beta];
      await wrapper.vm.recheckAccess();
      await waitForPromises();

      expect(wrapper.emitted('change').slice(-2)).toEqual([[null], [beta]]);
      expect(wrapper.findComponentByTestId('single-group').props('label')).toBe('Memory for: Beta');
    });

    it('keeps a group the user picked while the check was running', async () => {
      await createComponent({ defaultGroupId: acme.id });
      let finishCheck;
      handler.mockImplementationOnce(
        () =>
          new Promise((resolve) => {
            finishCheck = () => resolve(response([]));
          }),
      );
      const check = wrapper.vm.recheckAccess();
      findListbox().vm.$emit('select', beta.id);
      finishCheck();
      await check;

      expect(findAlert().exists()).toBe(false);
      expect(wrapper.emitted('change').at(-1)).toEqual([beta]);
      expect(findToggle().text()).toBe('Memory for: Beta');
    });

    it('keeps the group when the check itself fails', async () => {
      await createComponent({ defaultGroupId: acme.id });
      handler.mockRejectedValue(new Error('network'));
      await wrapper.vm.recheckAccess();

      expect(findAlert().exists()).toBe(false);
      expect(wrapper.emitted('change')).toHaveLength(1);
    });
  });
});
