import { shallowMount } from '@vue/test-utils';

import { nextTick } from 'vue';
import { stubComponent } from 'helpers/stub_component';
import { listObj } from 'jest/boards/mock_data';
import BoardColumn from '~/boards/components/board_column.vue';
import BoardListHeader from 'ee_else_ce/boards/components/board_list_header.vue';
import BoardList from '~/boards/components/board_list.vue';
import { ListType } from '~/boards/constants';
import BoardAddNewColumnBetween from '~/boards/components/board_add_new_column_between.vue';
import BoardAddNewColumn from '~/boards/components/board_add_new_column.vue';

describe('Board Column Component', () => {
  let wrapper;

  const createComponent = ({
    listType = ListType.backlog,
    collapsed = false,
    highlightedLists = [],
    canAdminList,
    last,
  } = {}) => {
    const listMock = {
      ...listObj,
      listType,
      collapsed,
    };

    if (listType === ListType.assignee) {
      delete listMock.label;
      listMock.assignee = {};
    }

    wrapper = shallowMount(BoardColumn, {
      propsData: {
        list: listMock,
        boardId: 'gid://gitlab/Board/1',
        listQueryVariables: {},
        filters: {},
        highlightedLists,
        canAdminList,
        last,
        columnIndex: 0,
      },
      stubs: {
        BoardListHeader: stubComponent(BoardListHeader, { props: ['listDragDisabled'] }),
        BoardAddNewColumnBetween,
      },
    });
  };

  const isExpandable = () => wrapper.find('.is-expandable').exists();
  const isCollapsed = () => wrapper.find('.is-collapsed').exists();
  const findList = () => wrapper.findComponent(BoardList);
  const findAddColumnBetween = () =>
    wrapper.find('[data-testid="board-add-new-column-between-button"]');

  describe('Given different list types', () => {
    it('is expandable when List Type is `backlog`', () => {
      createComponent({ listType: ListType.backlog });

      expect(isExpandable()).toBe(true);
    });
  });

  it('passes the list drag state to the header', async () => {
    createComponent({ listType: ListType.label });
    const findHeader = () => wrapper.findComponent(BoardListHeader);

    expect(findHeader().props('listDragDisabled')).toBe(false);

    await wrapper.setProps({ listDragDisabled: true });
    expect(findHeader().props('listDragDisabled')).toBe(true);
  });

  describe('expanded / collapsed column', () => {
    it('has class is-collapsed when list is collapsed', () => {
      createComponent({ collapsed: false });

      expect(isCollapsed()).toBe(false);
    });

    it('does not have class is-collapsed when list is expanded', () => {
      createComponent({ collapsed: true });

      expect(isCollapsed()).toBe(true);
    });
  });

  describe('add new column between button', () => {
    it('BoardAddNewColumnBetween is rendered if use can admin list, the list is not last, and the new list form is not showing', () => {
      createComponent({
        canAdminList: true,
        last: false,
      });

      expect(findAddColumnBetween().exists()).toBe(true);
    });

    it('BoardAddNewColumnBetween is not rendered if use cannot admin list', () => {
      createComponent({
        canAdminList: false,
        last: false,
      });

      expect(findAddColumnBetween().exists()).toBe(false);
    });

    it('BoardAddNewColumnBetween is not rendered if list is last', () => {
      createComponent({
        canAdminList: true,
        showNewListForm: false,
        last: true,
      });

      expect(findAddColumnBetween().exists()).toBe(false);
    });

    it('reports when the form between columns opens and closes', async () => {
      createComponent({
        canAdminList: true,
        last: false,
      });

      expect(findAddColumnBetween().exists()).toBe(true);

      await findAddColumnBetween().trigger('click');

      expect(findAddColumnBetween().exists()).toBe(false);
      expect(wrapper.emitted('set-add-column-form-visibility')).toEqual([[true]]);

      wrapper.findComponent(BoardAddNewColumn).vm.$emit('set-add-column-form-visibility', false);
      await nextTick();

      expect(findAddColumnBetween().exists()).toBe(true);
      expect(wrapper.emitted('set-add-column-form-visibility')).toEqual([[true], [false]]);
    });

    it('reports that the open form closes when its column is destroyed', async () => {
      createComponent({ canAdminList: true, last: false });

      await findAddColumnBetween().trigger('click');
      expect(wrapper.emitted('set-add-column-form-visibility')).toEqual([[true]]);

      wrapper.destroy();

      expect(wrapper.emitted('set-add-column-form-visibility')).toContainEqual([false]);
    });
  });

  it('emits `cannot-find-active-item` when `BoardList` emits `cannot-find-active-item`', () => {
    createComponent();

    findList().vm.$emit('cannot-find-active-item');

    expect(wrapper.emitted('cannot-find-active-item')).toHaveLength(1);
  });

  it('emits `drag-start` and `drag-stop` event when the board list emits the same', () => {
    createComponent();

    findList().vm.$emit('drag-start');

    expect(wrapper.emitted('drag-start')).toHaveLength(1);

    findList().vm.$emit('drag-stop');

    expect(wrapper.emitted('drag-stop')).toHaveLength(1);
  });

  it('passes focused prop to BoardList', () => {
    createComponent();

    expect(findList().props('focused')).toBe(false);
  });

  it('bubbles up focus-adjacent event from BoardList', () => {
    createComponent();

    findList().vm.$emit('focus-adjacent', 1);

    expect(wrapper.emitted('focus-adjacent')).toEqual([[1]]);
  });
});
