import { TableRow } from '@tiptap/extension-table-row';
import { Plugin, PluginKey } from '@tiptap/pm/state';
import { htmlAttributes, pickHTMLAttributes } from '../services/html_attributes';
import Table from './table';

const ATTRIBUTES = ['dir', 'lang', 'align', 'valign'];
const SECTION_TAGS = ['THEAD', 'TBODY', 'TFOOT'];

const isSection = (element) => SECTION_TAGS.includes(element.tagName);

function parseSection(row) {
  const section = row.parentElement;
  if (!isSection(section)) return null;

  return {
    tag: section.tagName.toLowerCase(),
    index: Array.from(section.parentElement.children)
      .filter((child) => isSection(child))
      .indexOf(section),
    htmlAttributes: pickHTMLAttributes(section, ATTRIBUTES),
  };
}

function fillSections(tr, table, pos) {
  let section = null;
  table.forEach((row) => {
    section ??= row.attrs.section;
  });
  if (!section) return;

  table.forEach((row, offset) => {
    if (row.attrs.section) {
      section = row.attrs.section;
    } else {
      tr.setNodeMarkup(pos + 1 + offset, undefined, { ...row.attrs, section });
    }
  });
}

export default TableRow.extend({
  allowGapCursor: false,

  addAttributes() {
    return {
      ...this.parent?.(),
      ...htmlAttributes(ATTRIBUTES),
      section: {
        default: null,
        parseHTML: parseSection,
        renderHTML: () => ({}),
      },
    };
  },

  addProseMirrorPlugins() {
    return [
      new Plugin({
        key: new PluginKey('tableRowSections'),
        appendTransaction: (transactions, _, state) => {
          if (!transactions.some(({ docChanged }) => docChanged)) return null;

          const { tr } = state;
          state.doc.descendants((node, pos) => {
            if (node.type.name === Table.name) fillSections(tr, node, pos);
          });

          return tr.docChanged ? tr : null;
        },
      }),
    ];
  },
});
