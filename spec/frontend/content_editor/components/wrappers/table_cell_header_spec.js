import { shallowMount } from '@vue/test-utils';
import TableCellBaseWrapper from '~/content_editor/components/wrappers/table_cell_base.vue';
import TableCellHeaderWrapper from '~/content_editor/components/wrappers/table_cell_header.vue';
import { createTestEditor } from '../../test_utils';

describe('content/components/wrappers/table_cell_header', () => {
  let wrapper;
  let editor;
  let node;
  let getPos;

  const createWrapper = () => {
    wrapper = shallowMount(TableCellHeaderWrapper, {
      propsData: {
        editor,
        node,
        getPos,
      },
    });
  };

  beforeEach(() => {
    node = {};
    getPos = () => 0;
    editor = createTestEditor({});
  });

  it('renders a TableCellBase component', () => {
    createWrapper();
    expect(wrapper.findComponent(TableCellBaseWrapper).props('cellType')).toEqual('th');
  });

  it('passes the node view props to TableCellBase', () => {
    createWrapper();
    const props = wrapper.findComponent(TableCellBaseWrapper).props();

    expect(props.editor).toBe(editor);
    expect(props.node).toBe(node);
    expect(props.getPos).toBe(getPos);
  });
});
