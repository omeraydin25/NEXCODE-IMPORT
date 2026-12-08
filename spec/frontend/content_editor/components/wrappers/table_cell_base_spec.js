import { NodeViewWrapper, NodeViewContent } from '@tiptap/vue-2';
import { builders } from 'prosemirror-test-builder';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import TableCellBaseWrapper from '~/content_editor/components/wrappers/table_cell_base.vue';
import Table from '~/content_editor/extensions/table';
import TableCell from '~/content_editor/extensions/table_cell';
import TableHeader from '~/content_editor/extensions/table_header';
import TableRow from '~/content_editor/extensions/table_row';
import { createTestEditor } from '../../test_utils';

describe('content/components/wrappers/table_cell_base', () => {
  let wrapper;
  let editor;
  let doc;
  let p;
  let table;
  let tableRow;
  let tableCell;

  const findCell = () => {
    let found;

    editor.state.doc.descendants((node, pos) => {
      if (found === undefined && node.type.name === 'tableCell') found = { node, pos };

      return found === undefined;
    });

    return found;
  };

  const createWrapper = (content) => {
    editor.commands.setContent(content.toJSON());

    const { node, pos } = findCell();

    wrapper = mountExtended(TableCellBaseWrapper, {
      propsData: {
        cellType: 'td',
        editor,
        node,
        getPos: () => pos,
      },
      stubs: {
        NodeViewWrapper: stubComponent(NodeViewWrapper),
        NodeViewContent: stubComponent(NodeViewContent),
      },
    });
  };

  const findNodeViewWrapper = () => wrapper.findComponent(NodeViewWrapper);

  beforeEach(() => {
    editor = createTestEditor({ extensions: [Table, TableRow, TableCell, TableHeader] });

    ({ doc, paragraph: p, table, tableRow, tableCell } = builders(editor.schema));
  });

  afterEach(() => {
    editor.destroy();
  });

  describe('with a plain cell', () => {
    beforeEach(() => {
      createWrapper(doc(table(tableRow(tableCell(p('cell'))))));
    });

    it('renders a td node-view-wrapper with relative position', () => {
      expect(findNodeViewWrapper().classes()).toContain('gl-relative');
      expect(findNodeViewWrapper().props().as).toBe('td');
    });

    it('infers the direction from its content', () => {
      expect(findNodeViewWrapper().attributes('dir')).toBe('auto');
    });
  });

  describe('when the cell has HTML attributes', () => {
    beforeEach(() => {
      createWrapper(
        doc(
          table(
            { htmlAttributes: { dir: 'ltr' } },
            tableRow(tableCell({ htmlAttributes: { dir: 'rtl', lang: 'ar' } }, p('cell'))),
          ),
        ),
      );
    });

    it('uses its own direction', () => {
      expect(findNodeViewWrapper().attributes('dir')).toBe('rtl');
    });

    it('renders its other attributes', () => {
      expect(findNodeViewWrapper().attributes('lang')).toBe('ar');
    });
  });

  describe('when ancestors set a direction', () => {
    const section = (dir) => ({ tag: 'tbody', index: 0, htmlAttributes: { dir } });

    describe.each`
      ancestors                      | content                                                                                                              | expected
      ${'the row'}                   | ${() => doc(table(tableRow({ htmlAttributes: { dir: 'rtl' } }, tableCell(p('cell')))))}                              | ${'rtl'}
      ${'the section'}               | ${() => doc(table(tableRow({ section: section('rtl') }, tableCell(p('cell')))))}                                     | ${'rtl'}
      ${'the table'}                 | ${() => doc(table({ htmlAttributes: { dir: 'rtl' } }, tableRow(tableCell(p('cell')))))}                              | ${'rtl'}
      ${'the row and the section'}   | ${() => doc(table(tableRow({ htmlAttributes: { dir: 'ltr' }, section: section('rtl') }, tableCell(p('cell')))))}     | ${'ltr'}
      ${'the section and the table'} | ${() => doc(table({ htmlAttributes: { dir: 'ltr' } }, tableRow({ section: section('rtl') }, tableCell(p('cell')))))} | ${'rtl'}
    `('when $ancestors do', ({ content, expected }) => {
      beforeEach(() => {
        createWrapper(content());
      });

      it('takes the direction of the nearest one', () => {
        expect(findNodeViewWrapper().attributes('dir')).toBe(expected);
      });
    });
  });
});
