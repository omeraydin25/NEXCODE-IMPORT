import { shallowMount } from '@vue/test-utils';
import { nextTick } from 'vue';
import BulkAssigneesDropdown from '~/sidebar/components/assignees/bulk_assignees_dropdown.vue';
import UserSelect from '~/vue_shared/components/user_select/user_select.vue';

describe('BulkAssigneesDropdown component', () => {
  let wrapper;

  const currentUser = { id: 1, username: 'root', name: 'Administrator' };
  const users = [
    { id: 'gid://gitlab/User/1', name: 'Administrator' },
    { id: 'gid://gitlab/User/2', name: 'Jane Doe' },
  ];

  const findUserSelect = () => wrapper.findComponent(UserSelect);
  const findHiddenInput = () => wrapper.find('input[name="update[assignee_ids][]"]');

  const createComponent = () => {
    wrapper = shallowMount(BulkAssigneesDropdown, {
      propsData: { fullPath: 'gitlab-org/gitlab', currentUser },
    });
  };

  beforeEach(() => {
    createComponent();
  });

  describe('with no selection', () => {
    it('leaves the hidden input empty', () => {
      expect(findHiddenInput().element.value).toBe('');
    });

    it('passes the default text and the user to the user select', () => {
      expect(findUserSelect().props()).toMatchObject({
        text: 'Select assignee',
        headerText: 'Select assignees',
        fullPath: 'gitlab-org/gitlab',
        currentUser,
        value: [],
      });
    });
  });

  describe('when users are selected', () => {
    beforeEach(async () => {
      findUserSelect().vm.$emit('input', users);
      await nextTick();
    });

    it('writes their ids to the hidden input', () => {
      expect(findHiddenInput().element.value).toBe('1,2');
    });

    it('shows their names and passes them back as the value', () => {
      expect(findUserSelect().props()).toMatchObject({
        text: 'Administrator, Jane Doe',
        value: users,
      });
    });
  });

  describe('when the selection is cleared', () => {
    beforeEach(async () => {
      findUserSelect().vm.$emit('input', users);
      await nextTick();
      findUserSelect().vm.$emit('input', []);
      await nextTick();
    });

    it('writes 0 to the hidden input, which removes all assignees', () => {
      expect(findHiddenInput().element.value).toBe('0');
    });

    it('shows Unassigned', () => {
      expect(findUserSelect().props()).toMatchObject({ text: 'Unassigned', value: [] });
    });
  });
});
