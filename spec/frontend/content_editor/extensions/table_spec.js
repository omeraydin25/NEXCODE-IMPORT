import { builders } from 'prosemirror-test-builder';
import { DOMParser, DOMSerializer } from '@tiptap/pm/model';
import createEventHub from '~/helpers/event_hub_factory';
import Bold from '~/content_editor/extensions/bold';
import BulletList from '~/content_editor/extensions/bullet_list';
import ListItem from '~/content_editor/extensions/list_item';
import Table from '~/content_editor/extensions/table';
import TableCell from '~/content_editor/extensions/table_cell';
import TableRow from '~/content_editor/extensions/table_row';
import TableHeader from '~/content_editor/extensions/table_header';
import { createTestEditor } from '../test_utils';

const eventHub = createEventHub();

describe('content_editor/extensions/table', () => {
  let tiptapEditor;
  let doc;
  let p;
  let table;
  let tableHeader;
  let tableCell;
  let tableRow;
  let initialDoc;
  let mockAlert;

  beforeEach(() => {
    tiptapEditor = createTestEditor({
      extensions: [
        Table.configure({ eventHub }),
        TableCell,
        TableRow,
        TableHeader,
        BulletList,
        Bold,
        ListItem,
      ],
    });

    ({
      doc,
      paragraph: p,
      table,
      tableCell,
      tableHeader,
      tableRow,
    } = builders(tiptapEditor.schema));

    initialDoc = doc(
      table(
        { isMarkdown: true },
        tableRow(tableHeader(p('This is')), tableHeader(p('a table'))),
        tableRow(tableCell(p('this is')), tableCell(p('the first row'))),
      ),
    );

    mockAlert = jest.fn();
  });

  it('triggers a warning (just once) if the table is markdown, but the changes in the document will render an HTML table instead', () => {
    tiptapEditor.commands.setContent(initialDoc.toJSON());

    eventHub.$on('alert', mockAlert);

    tiptapEditor.commands.setTextSelection({ from: 20, to: 22 });
    tiptapEditor.commands.toggleBulletList();

    jest.advanceTimersByTime(1001);
    expect(mockAlert).toHaveBeenCalledWith({
      message: expect.any(String),
      variant: 'warning',
    });

    mockAlert.mockReset();

    tiptapEditor.commands.setTextSelection({ from: 4, to: 6 });
    tiptapEditor.commands.toggleBulletList();

    jest.advanceTimersByTime(1001);
    expect(mockAlert).not.toHaveBeenCalled();
  });

  it('does not trigger a warning if the table is markdown, and the changes in the document can generate a markdown table', () => {
    tiptapEditor.commands.setContent(initialDoc.toJSON());

    tiptapEditor.on('alert', mockAlert);

    tiptapEditor.commands.setTextSelection({ from: 20, to: 22 });
    tiptapEditor.commands.toggleBold();

    jest.advanceTimersByTime(1001);
    expect(mockAlert).not.toHaveBeenCalled();
  });

  it('does not trigger any warnings if the table is not markdown', () => {
    initialDoc = doc(
      table(
        tableRow(tableHeader(p('This is')), tableHeader(p('a table'))),
        tableRow(tableCell(p('this is')), tableCell(p('the first row'))),
      ),
    );

    tiptapEditor.commands.setContent(initialDoc.toJSON());

    tiptapEditor.on('alert', mockAlert);

    tiptapEditor.commands.setTextSelection({ from: 20, to: 22 });
    tiptapEditor.commands.toggleBulletList();

    jest.advanceTimersByTime(1001);
    expect(mockAlert).not.toHaveBeenCalled();
  });

  describe('HTML attributes', () => {
    const createElement = (tagName, attributes = {}, children = []) => {
      const element = document.createElement(tagName);

      Object.entries(attributes).forEach(([name, value]) => element.setAttribute(name, value));
      element.append(...children);

      return element;
    };

    describe('when parsing a table', () => {
      let parsedTable;
      let parsedRow;
      let parsedHeader;
      let parsedCell;

      beforeEach(() => {
        const container = createElement('div', {}, [
          createElement('table', { dir: 'rtl', lang: 'ar', align: 'center', width: '100' }, [
            createElement('tbody', {}, [
              createElement(
                'tr',
                { dir: 'ltr', lang: 'en', align: 'right', valign: 'top', class: 'pasted' },
                [
                  createElement(
                    'th',
                    {
                      dir: 'rtl',
                      lang: 'ar',
                      valign: 'top',
                      'data-sourcepos': '1:1-1:5',
                      style: 'color: red',
                    },
                    ['Name'],
                  ),
                  createElement('td', { dir: 'ltr', lang: 'en', valign: 'bottom', height: '20' }, [
                    'Ahmed',
                  ]),
                ],
              ),
            ]),
          ]),
        ]);

        parsedTable = DOMParser.fromSchema(tiptapEditor.schema).parse(container).firstChild;
        parsedRow = parsedTable.firstChild;
        [parsedHeader, parsedCell] = parsedRow.content.content;
      });

      it('keeps direction, language and alignment on the table', () => {
        expect(parsedTable.attrs.htmlAttributes).toEqual({
          dir: 'rtl',
          lang: 'ar',
          align: 'center',
        });
      });

      it('keeps direction, language and alignment on the row', () => {
        expect(parsedRow.attrs.htmlAttributes).toEqual({
          dir: 'ltr',
          lang: 'en',
          align: 'right',
          valign: 'top',
        });
      });

      it('keeps direction, language and vertical alignment on cells', () => {
        expect(parsedHeader.attrs.htmlAttributes).toEqual({
          dir: 'rtl',
          lang: 'ar',
          valign: 'top',
        });
        expect(parsedCell.attrs.htmlAttributes).toEqual({
          dir: 'ltr',
          lang: 'en',
          valign: 'bottom',
        });
      });
    });

    describe('when parsing a table with sections', () => {
      let parsedRows;

      beforeEach(() => {
        const container = createElement('div', {}, [
          createElement('table', {}, [
            createElement('thead', { lang: 'en', class: 'pasted' }, [
              createElement('tr', {}, [createElement('th', {}, ['Name'])]),
            ]),
            createElement('tbody', { dir: 'rtl', align: 'right', height: '20' }, [
              createElement('tr', {}, [createElement('td', {}, ['Ahmed'])]),
              createElement('tr', {}, [createElement('td', {}, ['Fatima'])]),
            ]),
            createElement('tbody', {}, [
              createElement('tr', {}, [createElement('td', {}, ['Omar'])]),
            ]),
            createElement('tfoot', { valign: 'top' }, [
              createElement('tr', {}, [createElement('td', {}, ['Total'])]),
            ]),
          ]),
        ]);

        parsedRows = DOMParser.fromSchema(tiptapEditor.schema).parse(container).firstChild.content
          .content;
      });

      it('keeps each row’s section, its position and its supported attributes', () => {
        expect(parsedRows.map((row) => row.attrs.section)).toEqual([
          { tag: 'thead', index: 0, htmlAttributes: { lang: 'en' } },
          { tag: 'tbody', index: 1, htmlAttributes: { dir: 'rtl', align: 'right' } },
          { tag: 'tbody', index: 1, htmlAttributes: { dir: 'rtl', align: 'right' } },
          { tag: 'tbody', index: 2, htmlAttributes: {} },
          { tag: 'tfoot', index: 3, htmlAttributes: { valign: 'top' } },
        ]);
      });
    });

    describe('when parsing a row outside a section', () => {
      it('does not give the row a section', () => {
        const container = createElement('div', {}, [
          createElement('table', {}, [
            createElement('tr', {}, [createElement('td', {}, ['Ahmed'])]),
          ]),
        ]);

        expect(
          DOMParser.fromSchema(tiptapEditor.schema).parse(container).firstChild.firstChild.attrs
            .section,
        ).toBeNull();
      });
    });

    describe('when parsing a table with the direction the backend sets on every table', () => {
      it('does not keep the direction', () => {
        const container = createElement('div', {}, [
          createElement('table', { dir: 'auto' }, [
            createElement('tbody', {}, [
              createElement('tr', {}, [createElement('td', {}, ['Ahmed'])]),
            ]),
          ]),
        ]);

        expect(
          DOMParser.fromSchema(tiptapEditor.schema).parse(container).firstChild.attrs
            .htmlAttributes,
        ).toEqual({});
      });
    });

    describe('when rendering a table', () => {
      let rendered;

      beforeEach(() => {
        const fragment = DOMSerializer.fromSchema(tiptapEditor.schema).serializeFragment(
          doc(
            table(
              { htmlAttributes: { dir: 'rtl', lang: 'ar' } },
              tableRow(
                {
                  htmlAttributes: { align: 'right' },
                  section: { tag: 'tbody', index: 0, htmlAttributes: { dir: 'ltr' } },
                },
                tableHeader({ htmlAttributes: { lang: 'en' } }, p('Name')),
                tableCell({ htmlAttributes: { dir: 'ltr' } }, p('Ahmed')),
              ),
            ),
          ).content,
        );

        rendered = createElement('div', {}, [fragment]);
      });

      it('renders attributes on the table', () => {
        const element = rendered.querySelector('table');

        expect(element.getAttribute('dir')).toBe('rtl');
        expect(element.getAttribute('lang')).toBe('ar');
      });

      it('renders attributes on the row', () => {
        expect(rendered.querySelector('tr').getAttribute('align')).toBe('right');
      });

      it('does not render the row’s section', () => {
        expect(rendered.querySelector('tr').getAttributeNames()).toEqual(['align']);
      });

      it('renders attributes on cells', () => {
        expect(rendered.querySelector('th').getAttribute('lang')).toBe('en');
        expect(rendered.querySelector('td').getAttribute('dir')).toBe('ltr');
      });
    });
  });

  describe('sticky headers', () => {
    beforeEach(() => {
      initialDoc = doc(
        table(
          tableRow(tableHeader(p('This is')), tableHeader(p('a table'))),
          tableRow(tableCell(p('this is')), tableCell(p('the first row'))),
        ),
      );
    });

    it('wraps table in div with data-sticky-header attribute', () => {
      tiptapEditor.commands.setContent(initialDoc.toJSON());

      expect(tiptapEditor.getHTML()).toContain('data-sticky-header');
    });

    it('wraps table in div with shadow overlay wrapper class', () => {
      tiptapEditor.commands.setContent(initialDoc.toJSON());

      expect(tiptapEditor.getHTML()).toContain('gl-table-shadow-overlay');
    });

    it('wraps table in div with the markdown-table class for the readable width layout', () => {
      tiptapEditor.commands.setContent(initialDoc.toJSON());

      expect(tiptapEditor.getHTML()).toContain('<div class="markdown-table">');
    });

    it('includes table element', () => {
      tiptapEditor.commands.setContent(initialDoc.toJSON());

      expect(tiptapEditor.getHTML()).toContain('<table>');
    });

    it('includes tbody element', () => {
      tiptapEditor.commands.setContent(initialDoc.toJSON());

      expect(tiptapEditor.getHTML()).toContain('<tbody>');
    });
  });
});
