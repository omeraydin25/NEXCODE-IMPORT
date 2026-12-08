<script>
import { GlCollapsibleListbox, GlFormGroup } from '@gitlab/ui';
import { uniq, uniqueId } from 'lodash-es';
import { __, n__, s__, sprintf } from '~/locale';
import { SELECTED_ITEM_SUFFIX } from '~/explore/analytics_dashboards/components/constants';
import {
  getToggledValue,
  hasSelectionChanged,
  stripSelectedItemSuffix,
} from '~/explore/analytics_dashboards/components/utils';
import PickerFooter from '~/explore/analytics_dashboards/components/picker_footer.vue';
import WorkforceUnitPickerItem from './workforce_unit_picker_item.vue';

// Rendering every match of a large tenant would make the listbox sluggish.
const MAX_SEARCH_RESULTS = 200;
// Children listed per parent before a "show more" row, so a wide level stays quick to render.
const CHILDREN_PAGE_SIZE = 100;
const MORE_SUFFIX = '::more';
const ROOT_KEY = '::root';

export default {
  name: 'AnalyticsDashboardWorkforceUnitPicker',
  components: {
    GlCollapsibleListbox,
    GlFormGroup,
    PickerFooter,
    WorkforceUnitPickerItem,
  },
  props: {
    // Flat `{ id, name, parentId }` records. An item whose parent is missing is shown as a root.
    items: {
      type: Array,
      required: false,
      default: () => [],
    },
    // Selected IDs. Selecting an item covers everything beneath it.
    value: {
      type: Array,
      required: false,
      default: () => [],
    },
    loading: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['input'],
  data() {
    return {
      // Held back until the listbox closes, so the page reloads once per change of selection.
      pending: [],
      searchTerm: '',
      expandedById: {},
      // How many children each parent lists, keyed by parent ID or ROOT_KEY.
      shownCountById: {},
      labelId: uniqueId('workforce-unit-picker-label-'),
      toggleId: uniqueId('workforce-unit-picker-toggle-'),
    };
  },
  computed: {
    byId() {
      return new Map(this.items.map((item) => [item.id, item]));
    },
    label() {
      return s__('AnalyticsDashboards|Workforce unit');
    },
    childrenOf() {
      const children = new Map();

      this.items.forEach(({ id }) => {
        const parentId = this.parentIdOf(id);
        if (!children.has(parentId)) children.set(parentId, []);
        children.get(parentId).push(this.byId.get(id));
      });

      return children;
    },
    // Everything beneath a selected item, which is covered by it.
    coveredIds() {
      return this.idsBeneath(this.pending);
    },
    // Unselected items with a selected item somewhere beneath them.
    partialIds() {
      const partial = new Set();

      this.pending
        .filter((id) => this.byId.has(id))
        .forEach((id) => {
          const seen = new Set([id]);
          let parentId = this.parentIdOf(id);

          while (parentId && !seen.has(parentId)) {
            partial.add(parentId);
            seen.add(parentId);
            parentId = this.parentIdOf(parentId);
          }
        });

      return partial;
    },
    hasSearch() {
      return this.searchTerm.trim().length > 0;
    },
    treeRows() {
      const rows = [];
      const walk = (parentId, depth) => {
        const nodes = this.childrenOf.get(parentId) ?? [];
        const key = parentId ?? ROOT_KEY;
        const shown = this.shownCountById[key] ?? CHILDREN_PAGE_SIZE;

        nodes.slice(0, shown).forEach((node) => {
          const expandable = this.childrenOf.has(node.id);
          const expanded = expandable && this.isExpanded(node.id);

          rows.push(this.toRow(node, { depth, expandable, expanded, inTree: true }));
          if (expanded) walk(node.id, depth + 1);
        });

        if (nodes.length > shown) rows.push(this.moreRow(key, nodes.length - shown, depth));
      };

      walk(null, 0);

      return rows;
    },
    searchMatches() {
      const term = this.searchTerm.trim().toLowerCase();

      return this.items.filter(({ name }) => name.toLowerCase().includes(term));
    },
    // Matches are listed flat, each naming its parent, since a match can sit at any depth.
    searchRows() {
      return this.searchMatches
        .slice(0, MAX_SEARCH_RESULTS)
        .map((node) => this.toRow(node, { withParent: true }));
    },
    isTruncated() {
      return this.hasSearch && this.searchMatches.length > MAX_SEARCH_RESULTS;
    },
    selectedRows() {
      return this.pending
        .filter((id) => this.byId.has(id))
        .map((id) => ({
          ...this.toRow(this.byId.get(id), { withParent: true }),
          value: `${id}${SELECTED_ITEM_SUFFIX}`,
        }));
    },
    listboxItems() {
      if (this.hasSearch) return this.searchRows;
      if (!this.selectedRows.length) return this.treeRows;

      return [
        { text: s__('AnalyticsDashboards|Selected'), options: this.selectedRows },
        { text: this.label, options: this.treeRows },
      ];
    },
    // Covered rows count as selected too, or they would lose aria-selected. Picks count even
    // while a search hides their rows, or the listbox takes the toggle for an empty picker.
    // An ID the filter did not load, because its load hit the page cap, has no row but counts
    // as well, or the listbox would offer no Clear selection for a selection it cannot show.
    listboxSelected() {
      const options = [...this.selectedRows, ...(this.hasSearch ? this.searchRows : this.treeRows)];
      const unloaded = this.pending.filter((id) => !this.byId.has(id));

      return uniq([
        ...options.filter(({ selected }) => selected).map(({ value }) => value),
        ...unloaded,
      ]);
    },
    toggleText() {
      if (this.loading) return __('Loading');
      if (!this.pending.length) return s__('AnalyticsDashboards|All units');

      const [first] = this.pending;
      if (this.pending.length === 1 && this.byId.has(first)) return this.byId.get(first).name;

      return n__(
        'AnalyticsDashboards|%d unit selected',
        'AnalyticsDashboards|%d units selected',
        this.pending.length,
      );
    },
    // Options in listbox order, which is how the listbox indexes its active option.
    optionValues() {
      return this.listboxItems.flatMap((item) =>
        (item.options ?? [item]).map(({ value }) => value),
      );
    },
    summaryText() {
      return n__(
        'AnalyticsDashboards|%d unit, including its sub-units',
        'AnalyticsDashboards|%d units, including their sub-units',
        this.pending.length,
      );
    },
    searchSummary() {
      const rows = this.hasSearch ? this.searchRows : this.treeRows;

      return n__('%d result', '%d results', rows.filter(({ isMore }) => !isMore).length);
    },
  },
  watch: {
    value: {
      immediate: true,
      handler(value) {
        this.pending = this.withoutCoveredIds(value);
      },
    },
    // The units can load after the selection is given, and only then is it known what they cover.
    items() {
      this.pending = this.withoutCoveredIds(this.pending);
    },
  },
  methods: {
    // A loop of parents does not put an item beneath itself, or selecting it would lock it.
    idsBeneath(ids) {
      const beneath = new Set();

      ids.forEach((rootId) => {
        const visit = (id) =>
          (this.childrenOf.get(id) ?? []).forEach((child) => {
            if (child.id === rootId || beneath.has(child.id)) return;
            beneath.add(child.id);
            visit(child.id);
          });

        visit(rootId);
      });

      return beneath;
    },
    // A pick covers everything beneath it, so an ID under another pick adds nothing.
    withoutCoveredIds(ids) {
      const covered = this.idsBeneath(ids);

      return ids.filter((id) => !covered.has(id));
    },
    parentIdOf(id) {
      const { parentId } = this.byId.get(id);

      return this.byId.has(parentId) && parentId !== id ? parentId : null;
    },
    isExpanded(id) {
      // Top-level items start open and everything beneath them starts closed.
      return this.expandedById[id] ?? !this.parentIdOf(id);
    },
    toggleExpanded(id) {
      this.expandedById = { ...this.expandedById, [id]: !this.isExpanded(id) };
    },
    moreRow(key, remaining, depth) {
      return {
        value: `${key}${MORE_SUFFIX}`,
        text: sprintf(s__('AnalyticsDashboards|Show %{count} more'), {
          count: Math.min(remaining, CHILDREN_PAGE_SIZE),
        }),
        depth,
        isMore: true,
      };
    },
    showMore(value) {
      const key = value.slice(0, -MORE_SUFFIX.length);
      const index = this.optionValues.indexOf(value);

      this.shownCountById = {
        ...this.shownCountById,
        [key]: (this.shownCountById[key] ?? CHILDREN_PAGE_SIZE) + CHILDREN_PAGE_SIZE,
      };
      // The first newly listed child takes the place of the "show more" row.
      this.restoreActiveOption(index);
    },
    toRow(
      node,
      { depth = 0, expandable = false, expanded = false, withParent = false, inTree = false } = {},
    ) {
      const covered = this.coveredIds.has(node.id);
      const selected = this.pending.includes(node.id);
      const parent = this.byId.get(this.parentIdOf(node.id));

      return {
        value: node.id,
        text: node.name,
        depth,
        level: inTree ? depth + 1 : null,
        expandable,
        expanded,
        selected: selected || covered,
        indeterminate: !selected && !covered && this.partialIds.has(node.id),
        disabled: covered,
        parentName: withParent ? (parent?.name ?? null) : null,
      };
    },
    onSelect(values) {
      const changed = getToggledValue(values, this.listboxSelected);
      if (!changed) return;

      if (changed.endsWith(MORE_SUFFIX)) {
        this.showMore(changed);
        return;
      }

      const id = stripSelectedItemSuffix(changed);
      if (this.coveredIds.has(id)) return;

      if (this.pending.includes(id)) {
        this.pending = this.pending.filter((selectedId) => selectedId !== id);
        return;
      }

      // The new pick already covers anything beneath it.
      const beneath = this.idsBeneath([id]);
      this.pending = [...this.pending.filter((selectedId) => !beneath.has(selectedId)), id];
    },
    onReset() {
      this.pending = [];
    },
    onHidden() {
      if (hasSelectionChanged(this.pending, this.value)) this.$emit('input', [...this.pending]);
    },
    onSearch(term) {
      this.searchTerm = term;
    },
    onDone() {
      this.$refs.listbox.close();
    },
    // Tree keys on top of the listbox: Right expands, Left collapses or moves to the parent.
    // Search keeps focus in the search input, so the keys are only taken while the tree is shown.
    onKeydown(event) {
      if (this.hasSearch || !['ArrowRight', 'ArrowLeft'].includes(event.code)) return;

      const option = this.activeOptionElement(event.target);
      const value = option?.querySelector('[data-row-value]')?.dataset.rowValue;
      const row = value && this.treeRows.find((treeRow) => treeRow.value === value);
      if (!row || row.isMore) return;

      if (event.code === 'ArrowRight') {
        if (!row.expandable || row.expanded) return;
        this.toggleExpanded(row.value);
      } else if (row.expanded) {
        this.toggleExpanded(row.value);
      } else {
        const parentId = this.parentIdOf(row.value);
        if (!parentId) return;
        this.restoreActiveOption(this.optionValues.indexOf(parentId));
        event.preventDefault();
        return;
      }

      event.preventDefault();
      this.restoreActiveOption(this.optionValues.indexOf(row.value));
    },
    activeOptionElement(target) {
      if (target.getAttribute('role') === 'option') return target;

      const activeId = target.getAttribute('aria-activedescendant');
      return activeId ? document.getElementById(activeId) : null;
    },
    // The listbox clears its active option whenever its items change, so put it back once that
    // has happened. `focusItem` is an internal method of `GlCollapsibleListbox`, not public API, and
    // the timeout waits out its `items` watcher: check both when upgrading `@gitlab/ui`.
    async restoreActiveOption(index) {
      await new Promise((resolve) => {
        setTimeout(resolve);
      });
      if (index < 0 || !this.$refs.listbox) return;

      this.$refs.listbox.focusItem(index, [], true);
    },
  },
};
</script>

<template>
  <gl-form-group class="gl-mb-0 md:gl-w-30">
    <template #label>
      <span :id="labelId">{{ label }}</span>
    </template>
    <!-- Keydown bubbles up from the search input and the options inside the listbox. -->
    <div data-testid="workforce-unit-picker-keys" @keydown="onKeydown">
      <gl-collapsible-listbox
        ref="listbox"
        class="analytics-dashboards-picker"
        block
        multiple
        searchable
        fluid-width
        :items="listboxItems"
        :selected="listboxSelected"
        :toggle-text="toggleText"
        :toggle-id="toggleId"
        :toggle-aria-labelled-by="`${labelId} ${toggleId}`"
        :disabled="loading"
        :loading="loading"
        :header-text="label"
        :search-placeholder="s__('AnalyticsDashboards|Search units')"
        :no-results-text="s__('AnalyticsDashboards|No units found')"
        :reset-button-label="s__('AnalyticsDashboards|Clear selection')"
        @search="onSearch"
        @select="onSelect"
        @reset="onReset"
        @hidden="onHidden"
      >
        <template #list-item="{ item }">
          <div
            v-if="item.isMore"
            class="gl-flex gl-min-h-6 gl-items-center gl-text-link"
            :data-testid="`workforce-unit-picker-more-${item.value}`"
          >
            <span
              v-for="level in item.depth"
              :key="level"
              class="gl-ml-3 gl-w-3 gl-shrink-0"
            ></span>
            <span class="gl-pl-7">{{ item.text }}</span>
          </div>
          <workforce-unit-picker-item
            v-else
            v-bind="item"
            @toggle-expanded="toggleExpanded(item.value)"
          />
        </template>

        <template #search-summary-sr-only>
          {{ searchSummary }}
        </template>

        <template #footer>
          <div
            v-if="isTruncated"
            class="gl-border-t gl-p-3 gl-text-sm gl-text-subtle"
            data-testid="workforce-unit-picker-truncated"
          >
            {{ s__('AnalyticsDashboards|Refine your search to see more results') }}
          </div>
          <picker-footer @done="onDone">
            <span v-if="pending.length" data-testid="workforce-unit-picker-summary">
              {{ summaryText }}
            </span>
          </picker-footer>
        </template>
      </gl-collapsible-listbox>
    </div>
  </gl-form-group>
</template>
