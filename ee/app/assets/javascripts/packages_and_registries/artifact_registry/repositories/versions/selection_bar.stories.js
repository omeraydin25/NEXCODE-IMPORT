import { GlAlert, GlFormCheckbox } from '@gitlab/ui';
import BulkDeleteModal from './bulk_delete_modal.vue';
import {
  bulkDeleteIds,
  clearSelection,
  emptySelection,
  headerCheckboxState,
  isRowSelected,
  readsMatchingCount,
  resolveSelectionRead,
  settleBulkDelete,
  startSelectionRead,
  toggleAllRows,
  toggleRow,
} from './bulk_delete';
import SelectionBar from './selection_bar.vue';

export default {
  component: SelectionBar,
  title: 'ee/packages_and_registries/artifact_registry/repositories/versions/selection_bar',
};

const Template = (args, { argTypes }) => ({
  components: { SelectionBar },
  props: Object.keys(argTypes),
  template: '<selection-bar v-bind="$props" />',
});

export const PageSelection = Template.bind({});
PageSelection.args = { family: 'packages', selectedCount: 20 };

export const WithOffer = Template.bind({});
WithOffer.args = {
  ...PageSelection.args,
  matchingCount: { count: 574, hasMore: false },
  filtered: true,
  firstPage: true,
};

export const WithCappedOffer = Template.bind({});
WithCappedOffer.args = {
  family: 'containers',
  selectedCount: 20,
  matchingCount: { count: 1000, hasMore: true },
  firstPage: true,
};

export const Selecting = Template.bind({});
Selecting.args = { ...PageSelection.args, selecting: true };

export const MatchingSelection = Template.bind({});
MatchingSelection.args = { family: 'packages', selectedCount: 1000 };

// Five rendered rows of 574 matching ones, with the selection read and the delete faked, so the
// bar, the dialog and the rules can be tried together before a table mounts them.
const MATCHING_ROWS = Array.from({ length: 574 }, (_, index) => ({
  id: `01937b2e-0000-7000-8000-${String(index + 1).padStart(12, '0')}`,
  version: `1.0.${index + 1}`,
}));
const PAGE_INFO = { hasNextPage: true, hasPreviousPage: false };
const FAKE_LATENCY = 1500;

const WithDialogTemplate = (args, { argTypes }) => ({
  components: { BulkDeleteModal, GlAlert, GlFormCheckbox, SelectionBar },
  props: Object.keys(argTypes),
  data() {
    return {
      rows: MATCHING_ROWS.slice(0, 5),
      selection: emptySelection('packages'),
      dialogVisible: false,
      deleting: false,
      alert: '',
      notice: '',
    };
  },
  computed: {
    header() {
      return headerCheckboxState({ selection: this.selection, rows: this.rows });
    },
    matchingCount() {
      return readsMatchingCount({ selection: this.selection, rows: this.rows, pageInfo: PAGE_INFO })
        ? { count: MATCHING_ROWS.length, hasMore: false }
        : null;
    },
  },
  methods: {
    isRowSelected(row) {
      return isRowSelected(this.selection, row);
    },
    toggleAll(checked) {
      this.selection = toggleAllRows({ selection: this.selection, rows: this.rows, checked });
    },
    toggle(row, checked) {
      this.selection = toggleRow({ selection: this.selection, rows: this.rows, row, checked });
    },
    clear() {
      this.selection = clearSelection(this.selection);
    },
    selectMatching() {
      const selecting = startSelectionRead(this.selection);

      this.selection = selecting;
      setTimeout(() => {
        this.selection = resolveSelectionRead(this.selection, {
          generation: selecting.generation,
          nodes: MATCHING_ROWS,
        });
      }, FAKE_LATENCY);
    },
    confirm() {
      const ids = new Set(bulkDeleteIds(this.selection));

      this.deleting = true;
      setTimeout(() => {
        const outcome = settleBulkDelete({
          family: 'packages',
          payload: { errors: this.deleteErrors, deletedCount: ids.size },
        });

        this.deleting = false;
        this.alert = outcome.alert?.message ?? '';
        this.notice = outcome.notice ?? '';
        if (outcome.clearsSelection) this.selection = clearSelection(this.selection);
        if (outcome.rereads) this.rows = this.rows.filter(({ id }) => !ids.has(id));
      }, FAKE_LATENCY);
    },
  },
  template: `
    <div>
      <selection-bar
        family="packages"
        :selected-count="selection.entries.length"
        :selecting="selection.selecting"
        :matching-count="matchingCount"
        first-page
        @clear="clear"
        @select-matching="selectMatching"
        @delete="dialogVisible = true"
      />
      <gl-alert v-if="alert" variant="danger" class="gl-mb-3" @dismiss="alert = ''">{{ alert }}</gl-alert>
      <p v-if="notice" data-testid="notice">{{ notice }}</p>
      <gl-form-checkbox
        :checked="header.checked"
        :indeterminate="header.indeterminate"
        @change="toggleAll"
      >Select all on this page</gl-form-checkbox>
      <gl-form-checkbox
        v-for="row in rows"
        :key="row.id"
        :checked="isRowSelected(row)"
        class="gl-ml-5"
        @change="toggle(row, $event)"
      >{{ row.version }}</gl-form-checkbox>
      <bulk-delete-modal
        v-model="dialogVisible"
        family="packages"
        :count="selection.entries.length"
        :loading="deleting"
        @confirm="confirm"
      />
    </div>
  `,
});

export const WithDialog = WithDialogTemplate.bind({});
WithDialog.args = { deleteErrors: [] };

export const WithRefusedDelete = WithDialogTemplate.bind({});
WithRefusedDelete.args = { deleteErrors: ['This namespace is suspended.'] };
