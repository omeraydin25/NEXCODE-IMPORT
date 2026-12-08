import { serialize, builders, roundTrip } from '../../serialization_utils';

const {
  paragraph,
  heading,
  table,
  tableRow,
  tableHeader,
  tableCell,
  bold,
  italic,
  code,
  link,
  strike,
  taskList,
  taskItem,
  hardBreak,
  bulletList,
  orderedList,
  blockquote,
  image,
  codeBlock,
  emoji,
  horizontalRule,
  listItem,
} = builders;

it('correctly serializes a table with inline content', () => {
  expect(
    serialize(
      table(
        // each table cell must contain at least one paragraph
        tableRow(
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
        ),
        tableRow(
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
        ),
        tableRow(
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
        ),
      ),
    ).trim(),
  ).toBe(
    `
| header | header | header |
|--------|--------|--------|
| cell | cell | cell |
| cell | cell | cell |
    `.trim(),
  );
});

it('correctly serializes a table with inline content with alignment', () => {
  expect(
    serialize(
      table(
        // each table cell must contain at least one paragraph
        tableRow(
          tableHeader({ align: 'center' }, paragraph('header')),
          tableHeader({ align: 'right' }, paragraph('header')),
          tableHeader({ align: 'left' }, paragraph('header')),
        ),
        tableRow(
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
        ),
        tableRow(
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell')),
        ),
      ),
    ).trim(),
  ).toBe(
    `
| header | header | header |
|:------:|-------:|--------|
| cell | cell | cell |
| cell | cell | cell |
    `.trim(),
  );
});

it('correctly serializes a table with a pipe in a cell', () => {
  expect(
    serialize(
      table(
        tableRow(
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
        ),
        tableRow(
          tableCell(paragraph('cell')),
          tableCell(paragraph('cell | cell')),
          tableCell(paragraph(bold('a|b|c'))),
        ),
      ),
    ).trim(),
  ).toBe(
    `
| header | header | header |
|--------|--------|--------|
| cell | cell \\| cell | **a\\|b\\|c** |
      `.trim(),
  );
});

it('correctly renders a table with checkboxes', () => {
  expect(
    serialize(
      table(
        // each table cell must contain at least one paragraph
        tableRow(
          tableHeader(paragraph('')),
          tableHeader(paragraph('Item')),
          tableHeader(paragraph('Description')),
        ),
        tableRow(
          tableCell(taskList(taskItem(paragraph('')))),
          tableCell(paragraph('Item 1')),
          tableCell(paragraph('Description 1')),
        ),
        tableRow(
          tableCell(taskList(taskItem(paragraph('some text')))),
          tableCell(paragraph('Item 2')),
          tableCell(paragraph('Description 2')),
        ),
      ),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<th></th>
<th>Item</th>
<th>Description</th>
</tr>
<tr>
<td>

* [ ]
</td>
<td>Item 1</td>
<td>Description 1</td>
</tr>
<tr>
<td>

* [ ] some text
</td>
<td>Item 2</td>
<td>Description 2</td>
</tr>
</table>
    `.trim(),
  );
});

it('correctly serializes a table with line breaks', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('header')), tableHeader(paragraph('header'))),
        tableRow(
          tableCell(paragraph('cell with', hardBreak(), 'line', hardBreak(), 'breaks')),
          tableCell(paragraph('cell')),
        ),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
      ),
    ).trim(),
  ).toBe(
    `
| header | header |
|--------|--------|
| cell with<br>line<br>breaks | cell |
| cell | cell |
    `.trim(),
  );
});

it('correctly serializes two consecutive tables', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('header')), tableHeader(paragraph('header'))),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
      ),
      table(
        tableRow(tableHeader(paragraph('header')), tableHeader(paragraph('header'))),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
      ),
    ).trim(),
  ).toBe(
    `
| header | header |
|--------|--------|
| cell | cell |
| cell | cell |

| header | header |
|--------|--------|
| cell | cell |
| cell | cell |
    `.trim(),
  );
});

it('correctly serializes a table with block content', () => {
  expect(
    serialize(
      table(
        tableRow(
          tableHeader(paragraph('examples of')),
          // if a node contains special characters, it should be escaped and rendered as block
          tableHeader(paragraph('block content*')),
          tableHeader(paragraph('in tables')),
          tableHeader(paragraph('in content editor')),
        ),
        tableRow(
          tableCell(heading({ level: 1 }, 'heading 1')),
          tableCell(heading({ level: 2 }, 'heading 2')),
          tableCell(paragraph(bold('just bold'))),
          tableCell(paragraph(bold('bold'), ' ', italic('italic'), ' ', code('code'))),
        ),
        tableRow(
          tableCell(
            paragraph('all marks in three paragraphs:'),
            paragraph('the ', bold('quick'), ' ', italic('brown'), ' ', code('fox')),
            paragraph(
              link({ href: '/home' }, 'jumps'),
              ' over the ',
              strike('lazy'),
              ' ',
              emoji({ name: 'dog' }),
            ),
          ),
          tableCell(
            paragraph(image({ src: 'img.jpg', alt: 'some image' }), hardBreak(), 'image content'),
          ),
          tableCell(blockquote('some text', hardBreak(), hardBreak(), 'in a multiline blockquote')),
          tableCell(
            codeBlock(
              { language: 'javascript' },
              'var a = 2;\nvar b = 3;\nvar c = a + d;\n\nconsole.log(c);',
            ),
          ),
        ),
        tableRow(
          tableCell(bulletList(listItem('item 1'), listItem('item 2'), listItem('item 2'))),
          tableCell(orderedList(listItem('item 1'), listItem('item 2'), listItem('item 2'))),
          tableCell(
            paragraph('paragraphs separated by'),
            horizontalRule(),
            paragraph('a horizontal rule'),
          ),
          tableCell(
            table(
              tableRow(tableHeader(paragraph('table')), tableHeader(paragraph('inside'))),
              tableRow(tableCell(paragraph('another')), tableCell(paragraph('table'))),
            ),
          ),
        ),
      ),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<th>examples of</th>
<th>

block content\\*
</th>
<th>in tables</th>
<th>in content editor</th>
</tr>
<tr>
<td>

# heading 1
</td>
<td>

## heading 2
</td>
<td>

**just bold**
</td>
<td>

**bold** _italic_ \`code\`
</td>
</tr>
<tr>
<td>

all marks in three paragraphs:

the **quick** _brown_ \`fox\`

[jumps](/home) over the ~~lazy~~ :dog:
</td>
<td>

![some image](img.jpg)<br>image content
</td>
<td>

> some text\\
> \\
> in a multiline blockquote
</td>
<td>

\`\`\`javascript
var a = 2;
var b = 3;
var c = a + d;

console.log(c);
\`\`\`
</td>
</tr>
<tr>
<td>

* item 1
* item 2
* item 2
</td>
<td>

1. item 1
2. item 2
3. item 2
</td>
<td>

paragraphs separated by

---

a horizontal rule
</td>
<td>

| table | inside |
|-------|--------|
| another | table |

</td>
</tr>
</table>
    `.trim(),
  );
});

it('correctly renders content after a markdown table', () => {
  expect(
    serialize(
      table(tableRow(tableHeader(paragraph('header'))), tableRow(tableCell(paragraph('cell')))),
      heading({ level: 1 }, 'this is a heading'),
    ).trim(),
  ).toBe(
    `
| header |
|--------|
| cell |

# this is a heading
    `.trim(),
  );
});

it('correctly renders a table with a wiki link (with a pipe) in one of the cells', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('Header')), tableHeader(paragraph('Content'))),
        tableRow(
          tableCell(paragraph('Wiki Link')),
          tableCell(
            paragraph(
              link(
                {
                  isGollumLink: true,
                  isWikiPage: true,
                  href: '/gitlab-org/gitlab-test/-/wikis/link/to/some/wiki/page',
                  canonicalSrc: 'docs/changelog',
                },
                'Changelog',
              ),
            ),
          ),
        ),
      ),
    ).trim(),
  ).toBe(
    `
| Header | Content |
|--------|---------|
| Wiki Link | [[Changelog\\|docs/changelog]] |
    `.trim(),
  );
});

it('correctly renders content after an html table', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('header'))),
        tableRow(tableCell(blockquote('hi'), paragraph('there'))),
      ),
      heading({ level: 1 }, 'this is a heading'),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<th>header</th>
</tr>
<tr>
<td>

> hi

there
</td>
</tr>
</table>

# this is a heading
      `.trim(),
  );
});

describe('when an html table cell holds inline content that needs escaping', () => {
  const escapedTable = () =>
    table(
      tableRow(tableHeader(paragraph('header'))),
      tableRow(tableCell(paragraph('one'), paragraph('two'))),
      tableRow(tableCell(paragraph('a*b'))),
    );

  describe('in a blockquote', () => {
    it('prefixes every line', () => {
      expect(serialize(blockquote(paragraph('before'), escapedTable()))).toBe(
        `
> before
>
> <table>
> <tr>
> <th>header</th>
> </tr>
> <tr>
> <td>
>
> one
>
> two
> </td>
> </tr>
> <tr>
> <td>
>
> a\\*b
> </td>
> </tr>
> </table>
>
`.trimStart(),
      );
    });
  });

  describe('in a list item', () => {
    it('indents every line', () => {
      expect(serialize(bulletList(listItem(paragraph('x'), escapedTable())))).toBe(
        `
* x

  <table>
  <tr>
  <th>header</th>
  </tr>
  <tr>
  <td>

  one

  two
  </td>
  </tr>
  <tr>
  <td>

  a\\*b
  </td>
  </tr>
  </table>

`.trimStart(),
      );
    });
  });
});

it('correctly serializes tables with misplaced header cells', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('cell')), tableCell(paragraph('cell'))),
        tableRow(tableCell(paragraph('cell')), tableHeader(paragraph('cell'))),
      ),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<th>cell</th>
<td>cell</td>
</tr>
<tr>
<td>cell</td>
<th>cell</th>
</tr>
</table>
      `.trim(),
  );
});

it('correctly serializes table without any headers', () => {
  expect(
    serialize(
      table(
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
        tableRow(tableCell(paragraph('cell')), tableCell(paragraph('cell'))),
      ),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<td>cell</td>
<td>cell</td>
</tr>
<tr>
<td>cell</td>
<td>cell</td>
</tr>
</table>
      `.trim(),
  );
});

it('correctly serializes table with rowspan and colspan', () => {
  expect(
    serialize(
      table(
        tableRow(
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
          tableHeader(paragraph('header')),
        ),
        tableRow(
          tableCell({ colspan: 2 }, paragraph('cell with rowspan: 2')),
          tableCell({ rowspan: 2 }, paragraph('cell')),
        ),
        tableRow(tableCell({ colspan: 2 }, paragraph('cell with rowspan: 2'))),
      ),
    ).trim(),
  ).toBe(
    `
<table>
<tr>
<th>header</th>
<th>header</th>
<th>header</th>
</tr>
<tr>
<td colspan="2">cell with rowspan: 2</td>
<td rowspan="2">cell</td>
</tr>
<tr>
<td colspan="2">cell with rowspan: 2</td>
</tr>
</table>
      `.trim(),
  );
});

it('correctly adds a space between a preceding block element and a markdown table', () => {
  expect(
    serialize(
      bulletList(listItem(paragraph('List item 1')), listItem(paragraph('List item 2'))),
      table(tableRow(tableHeader(paragraph('header'))), tableRow(tableCell(paragraph('cell')))),
    ).trim(),
  ).toBe(
    `
* List item 1
* List item 2

| header |
|--------|
| cell |
    `.trim(),
  );
});

it('correctly serializes task table items', () => {
  expect(
    serialize(
      table(
        tableRow(tableHeader(paragraph('header')), tableHeader(paragraph('header'))),
        // Task item containing empty paragraph --- this is what the editor consistently produces.
        tableRow(tableCell(taskList(taskItem(paragraph()))), tableCell(paragraph('content'))),
        // Task item (checked) with _no_ content --- theoretical but should still be handled.
        tableRow(
          tableCell(paragraph('more content')),
          tableCell(taskList(taskItem({ checked: true }))),
        ),
        // Inapplicable task items with empty paragraph or no content.
        tableRow(
          tableCell(taskList(taskItem({ inapplicable: true }))),
          tableCell(taskList(taskItem({ inapplicable: true }, paragraph()))),
          tableCell(taskList(taskItem({ inapplicable: true }, paragraph()))),
        ),
      ),
    ).trim(),
  ).toBe(
    `
| header | header |
|--------|--------|
| [ ] | content |
| more content | [x] |
| [~] | [~] | [~] |
    `.trim(),
  );
});

describe('with HTML attributes', () => {
  const headerRow = (attrs = {}) =>
    tableRow(tableHeader(attrs, paragraph('Name')), tableHeader(paragraph('City')));
  const bodyRow = (attrs = {}) =>
    tableRow(tableCell(attrs, paragraph('Ahmed')), tableCell(paragraph('Cairo')));

  const serializeToDOM = (content) =>
    new window.DOMParser().parseFromString(serialize(content), 'text/html').body;

  describe.each`
    level            | selector   | content
    ${'table'}       | ${'table'} | ${() => table({ htmlAttributes: { dir: 'rtl', lang: 'ar' } }, headerRow(), bodyRow())}
    ${'row'}         | ${'tr'}    | ${() => table(tableRow({ htmlAttributes: { dir: 'rtl', lang: 'ar' } }, tableHeader(paragraph('Name')), tableHeader(paragraph('City'))), bodyRow())}
    ${'header cell'} | ${'th'}    | ${() => table(headerRow({ htmlAttributes: { dir: 'rtl', lang: 'ar' } }), bodyRow())}
    ${'body cell'}   | ${'td'}    | ${() => table(headerRow(), bodyRow({ htmlAttributes: { dir: 'rtl', lang: 'ar' } }))}
  `('when the $level has them', ({ selector, content }) => {
    let body;

    beforeEach(() => {
      body = serializeToDOM(content());
    });

    it('serializes an HTML table', () => {
      expect(body.querySelectorAll('table')).toHaveLength(1);
    });

    it('keeps the attributes', () => {
      const element = body.querySelector(selector);

      expect(element.getAttribute('dir')).toBe('rtl');
      expect(element.getAttribute('lang')).toBe('ar');
    });
  });

  describe('when a spanning cell has them', () => {
    let cell;

    beforeEach(() => {
      cell = serializeToDOM(
        table(
          headerRow(),
          tableRow(tableCell({ colspan: 2, htmlAttributes: { dir: 'rtl' } }, paragraph('Ahmed'))),
        ),
      ).querySelector('td');
    });

    it('keeps both the span and the attributes', () => {
      expect(cell.getAttribute('colspan')).toBe('2');
      expect(cell.getAttribute('dir')).toBe('rtl');
    });
  });

  const section = (tag, index, htmlAttributes = {}) => ({ tag, index, htmlAttributes });

  describe('when sections have them', () => {
    const row = (rowSection, text) => tableRow({ section: rowSection }, tableCell(paragraph(text)));

    describe('when one section has them', () => {
      let body;

      beforeEach(() => {
        body = serializeToDOM(
          table(
            tableRow({ section: section('thead', 0) }, tableHeader(paragraph('Name'))),
            row(section('tbody', 1, { dir: 'rtl', align: 'right' }), 'Ahmed'),
            row(section('tfoot', 2, { valign: 'top' }), 'Total'),
          ),
        );
      });

      it('serializes an HTML table', () => {
        expect(body.querySelectorAll('table')).toHaveLength(1);
      });

      it('writes every section', () => {
        expect(
          Array.from(body.querySelector('table').children, (child) => [
            child.tagName,
            child.rows.length,
          ]),
        ).toEqual([
          ['THEAD', 1],
          ['TBODY', 1],
          ['TFOOT', 1],
        ]);
      });

      it('keeps the attributes of each section', () => {
        expect(body.querySelector('thead').getAttributeNames()).toEqual([]);
        expect(body.querySelector('tbody').getAttribute('dir')).toBe('rtl');
        expect(body.querySelector('tbody').getAttribute('align')).toBe('right');
        expect(body.querySelector('tfoot').getAttribute('valign')).toBe('top');
      });
    });

    describe('when adjacent sections have the same ones', () => {
      let bodies;

      beforeEach(() => {
        bodies = serializeToDOM(
          table(
            row(section('tbody', 0, { dir: 'rtl' }), 'Ahmed'),
            row(section('tbody', 0, { dir: 'rtl' }), 'Fatima'),
            row(section('tbody', 1, { dir: 'rtl' }), 'Omar'),
          ),
        ).querySelectorAll('tbody');
      });

      it('keeps the sections apart', () => {
        expect(Array.from(bodies, (tbody) => tbody.rows.length)).toEqual([2, 1]);
      });

      it('keeps the attributes of each section', () => {
        expect(Array.from(bodies, (tbody) => tbody.getAttribute('dir'))).toEqual(['rtl', 'rtl']);
      });
    });
  });

  describe('when sections have none', () => {
    describe('when nothing else has them', () => {
      it('serializes a Markdown table', () => {
        expect(
          serializeToDOM(
            table(
              tableRow({ section: section('thead', 0) }, tableHeader(paragraph('Name'))),
              tableRow({ section: section('tbody', 1) }, tableCell(paragraph('Ahmed'))),
            ),
          ).querySelector('table'),
        ).toBeNull();
      });
    });

    describe('when a row has them', () => {
      it('does not write the sections', () => {
        expect(
          serializeToDOM(
            table(
              tableRow({ section: section('thead', 0) }, tableHeader(paragraph('Name'))),
              tableRow(
                { htmlAttributes: { dir: 'rtl' }, section: section('tbody', 1) },
                tableCell(paragraph('Ahmed')),
              ),
            ),
          ).querySelector('thead'),
        ).toBeNull();
      });
    });
  });

  describe('when loaded from rendered HTML', () => {
    const createElement = (tagName, attributes = {}, children = []) => {
      const element = document.createElement(tagName);

      Object.entries(attributes).forEach(([name, value]) => element.setAttribute(name, value));
      element.append(...children);

      return element;
    };

    const renderedTable = ({
      tableAttributes = {},
      bodyAttributes = {},
      rowAttributes = {},
    } = {}) =>
      createElement('table', tableAttributes, [
        createElement('thead', {}, [
          createElement('tr', {}, [
            createElement('th', {}, ['Name']),
            createElement('th', {}, ['City']),
          ]),
        ]),
        createElement('tbody', bodyAttributes, [
          createElement('tr', rowAttributes, [
            createElement('td', {}, ['Ahmed']),
            createElement('td', {}, ['Cairo']),
          ]),
        ]),
      ]).outerHTML;

    const roundTripToDOM = async (html) =>
      new window.DOMParser().parseFromString(await roundTrip(html), 'text/html').body;

    it('keeps the attributes of a row', async () => {
      const body = await roundTripToDOM(
        renderedTable({ rowAttributes: { dir: 'rtl', lang: 'ar' } }),
      );

      expect(body.querySelectorAll('tr')[1].getAttribute('dir')).toBe('rtl');
      expect(body.querySelectorAll('tr')[1].getAttribute('lang')).toBe('ar');
    });

    it('keeps the attributes of a section', async () => {
      const body = await roundTripToDOM(
        renderedTable({ bodyAttributes: { dir: 'rtl', lang: 'ar' } }),
      );

      expect(body.querySelector('thead').getAttributeNames()).toEqual([]);
      expect(body.querySelector('tbody').getAttribute('dir')).toBe('rtl');
      expect(body.querySelector('tbody').getAttribute('lang')).toBe('ar');
    });

    describe.each`
      ancestor         | wrap
      ${'its row'}     | ${(cells) => createElement('tbody', {}, [createElement('tr', { align: 'right' }, cells)])}
      ${'its section'} | ${(cells) => createElement('tbody', { align: 'right' }, [createElement('tr', {}, cells)])}
    `('when a cell aligns left and $ancestor aligns right', ({ wrap }) => {
      let cells;

      beforeEach(async () => {
        const body = await roundTripToDOM(
          createElement('table', {}, [
            wrap([
              createElement('td', { align: 'left' }, ['Ahmed']),
              createElement('td', {}, ['Cairo']),
            ]),
          ]).outerHTML,
        );

        cells = body.querySelectorAll('td');
      });

      it('keeps the cell’s alignment', () => {
        expect(cells[0].getAttribute('align')).toBe('left');
      });

      it('does not give an alignment to a cell without one', () => {
        expect(cells[1].hasAttribute('align')).toBe(false);
      });
    });

    it('keeps the vertical alignment of a cell', async () => {
      const body = await roundTripToDOM(
        createElement('table', {}, [
          createElement('tbody', {}, [
            createElement('tr', {}, [createElement('td', { valign: 'top' }, ['Ahmed'])]),
          ]),
        ]).outerHTML,
      );

      expect(body.querySelector('td').getAttribute('valign')).toBe('top');
    });

    it('serializes a Markdown table when only unsupported attributes are present', async () => {
      const body = await roundTripToDOM(
        renderedTable({
          tableAttributes: { class: 'pasted', width: '100' },
          bodyAttributes: { class: 'pasted' },
          rowAttributes: { class: 'pasted', height: '20' },
        }),
      );

      expect(body.querySelector('table')).toBeNull();
    });
  });

  describe('when there are none', () => {
    it('serializes a Markdown table', () => {
      expect(serializeToDOM(table(headerRow(), bodyRow())).querySelector('table')).toBeNull();
    });
  });
});
