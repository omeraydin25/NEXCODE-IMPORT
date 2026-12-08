import { builders } from 'prosemirror-test-builder';
import Table from '~/content_editor/extensions/table';
import TableCell from '~/content_editor/extensions/table_cell';
import TableHeader from '~/content_editor/extensions/table_header';
import TableRow from '~/content_editor/extensions/table_row';
import { createTestEditor } from '../test_utils';

describe('content_editor/extensions/table_row', () => {
  const head = { tag: 'thead', index: 0, htmlAttributes: {} };
  const body = { tag: 'tbody', index: 1, htmlAttributes: { dir: 'rtl' } };
  const foot = { tag: 'tfoot', index: 2, htmlAttributes: {} };

  let tiptapEditor;
  let doc;
  let p;
  let table;
  let tableRow;
  let tableHeader;
  let tableCell;

  const sections = () => {
    const found = [];

    tiptapEditor.state.doc.descendants((node) => {
      if (node.type.name === 'tableRow') found.push(node.attrs.section);

      return node.type.name !== 'tableRow';
    });

    return found;
  };

  const selectCell = (text) => {
    tiptapEditor.state.doc.descendants((node, pos) => {
      if (node.isText && node.text === text) tiptapEditor.commands.setTextSelection(pos);
    });
  };

  beforeEach(() => {
    tiptapEditor = createTestEditor({ extensions: [Table, TableRow, TableHeader, TableCell] });

    ({
      doc,
      paragraph: p,
      table,
      tableRow,
      tableHeader,
      tableCell,
    } = builders(tiptapEditor.schema));
  });

  afterEach(() => {
    tiptapEditor.destroy();
  });

  describe('when the table has sections', () => {
    beforeEach(() => {
      tiptapEditor.commands.setContent(
        doc(
          table(
            tableRow({ section: head }, tableHeader(p('Name'))),
            tableRow({ section: body }, tableCell(p('Ahmed'))),
            tableRow({ section: foot }, tableCell(p('Total'))),
          ),
        ).toJSON(),
      );
    });

    describe('when adding a row after a row', () => {
      beforeEach(() => {
        selectCell('Ahmed');
        tiptapEditor.commands.addRowAfter();
      });

      it('puts the new row in the previous row’s section', () => {
        expect(sections()).toEqual([head, body, body, foot]);
      });
    });

    describe('when adding a row before the first row', () => {
      beforeEach(() => {
        selectCell('Name');
        tiptapEditor.commands.addRowBefore();
      });

      it('puts the new row in the next row’s section', () => {
        expect(sections()).toEqual([head, head, body, foot]);
      });
    });

    describe('when adding a row before the first row of a later section', () => {
      beforeEach(() => {
        selectCell('Total');
        tiptapEditor.commands.addRowBefore();
      });

      it('puts the new row in the previous row’s section', () => {
        expect(sections()).toEqual([head, body, body, foot]);
      });
    });

    describe('when editing a cell', () => {
      beforeEach(() => {
        selectCell('Ahmed');
        tiptapEditor.commands.insertContent('!');
      });

      it('leaves every row’s section alone', () => {
        expect(sections()).toEqual([head, body, foot]);
      });
    });
  });

  describe('when the table has no sections', () => {
    beforeEach(() => {
      tiptapEditor.commands.insertTable({ rows: 2, cols: 1 });
      tiptapEditor.commands.addRowAfter();
    });

    it('leaves the rows without sections', () => {
      expect(sections()).toEqual([null, null, null]);
    });
  });
});
