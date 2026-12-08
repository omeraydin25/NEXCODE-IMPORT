import { TableCell } from '@tiptap/extension-table-cell';
import { VueNodeViewRenderer } from '@tiptap/vue-2';
import TableCellBodyWrapper from '../components/wrappers/table_cell_body.vue';
import { htmlAttributes } from '../services/html_attributes';

export default TableCell.extend({
  content: 'block+',

  addAttributes() {
    return {
      ...this.parent?.(),
      align: {
        default: null,
        parseHTML: (element) => element.getAttribute('align') || element.style.textAlign || null,
        renderHTML: () => '',
      },
      ...htmlAttributes(['dir', 'lang', 'valign']),
    };
  },

  addNodeView() {
    return VueNodeViewRenderer(TableCellBodyWrapper);
  },
});
