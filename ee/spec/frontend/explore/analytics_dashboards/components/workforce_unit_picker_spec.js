import { nextTick } from 'vue';
import { GlCollapsibleListbox, GlFormGroup } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import PickerFooter from '~/explore/analytics_dashboards/components/picker_footer.vue';
import WorkforceUnitPicker from 'ee/explore/analytics_dashboards/components/workforce_unit_picker.vue';

describe('WorkforceUnitPicker', () => {
  let wrapper;
  const closeListbox = jest.fn();
  const focusItem = jest.fn();

  const treeItems = [
    { id: 'acme', name: 'Acme', parentId: null },
    { id: 'eng', name: 'Engineering', parentId: 'acme' },
    { id: 'platform', name: 'Platform', parentId: 'eng' },
    { id: 'product', name: 'Product Engineering', parentId: 'eng' },
    { id: 'sales', name: 'Sales', parentId: 'acme' },
    { id: 'finance', name: 'Finance', parentId: null },
  ];

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(WorkforceUnitPicker, {
      propsData: { items: treeItems, ...props },
      stubs: {
        GlCollapsibleListbox: {
          template:
            '<div><span data-testid="summary"><slot name="search-summary-sr-only" /></span><slot name="footer" /></div>',
          props: GlCollapsibleListbox.props,
          methods: { close: closeListbox, focusItem },
        },
        GlFormGroup: { template: '<div><slot name="label" /><slot /></div>' },
      },
      attachTo: document.body,
    });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findFooter = () => wrapper.findComponent(PickerFooter);
  // Flat while searching, where the listbox has no groups.
  const options = () => findListbox().props('items');
  const treeOptions = () => {
    const groups = findListbox().props('items');

    return groups[0]?.options ? groups.at(-1).options : groups;
  };
  const rowFor = (value) => treeOptions().find((row) => row.value === value);
  const findKeyTarget = () => wrapper.findByTestId('workforce-unit-picker-keys');
  const names = () => treeOptions().map(({ text }) => text);
  const toggle = (value) => {
    findListbox().vm.$emit('select', [...findListbox().props('selected'), value]);
    return nextTick();
  };
  const untoggle = (value) => {
    findListbox().vm.$emit(
      'select',
      findListbox()
        .props('selected')
        .filter((selected) => selected !== value),
    );
    return nextTick();
  };
  // The keys act on the option that holds focus, so the row is stood up as that option.
  const press = async (code, value, { viaSearch = false } = {}) => {
    const option = document.createElement('li');
    option.setAttribute('role', 'option');
    option.id = `option-${value}`;
    option.innerHTML = `<div data-row-value="${value}"></div>`;
    findKeyTarget().element.appendChild(option);

    let target = option;
    if (viaSearch) {
      target = document.createElement('input');
      target.setAttribute('aria-activedescendant', option.id);
      findKeyTarget().element.appendChild(target);
    }

    target.dispatchEvent(new KeyboardEvent('keydown', { code, bubbles: true }));
    await nextTick();
    jest.runOnlyPendingTimers();
    await waitForPromises();
  };
  const expand = (value) => press('ArrowRight', value);
  const collapse = (value) => press('ArrowLeft', value);
  const close = () => findListbox().vm.$emit('hidden');
  const summary = () => wrapper.findByTestId('summary').text();

  beforeEach(() => {
    closeListbox.mockClear();
    focusItem.mockClear();
  });

  describe('rendering the tree', () => {
    beforeEach(() => createComponent());

    it('passes the label to the listbox and the form group', () => {
      expect(findListbox().props()).toMatchObject({
        headerText: 'Workforce unit',
        multiple: true,
        searchable: true,
      });
      expect(wrapper.findComponent(GlFormGroup).text()).toContain('Workforce unit');
    });

    it('names the toggle by the label and its own text', () => {
      const { toggleId, toggleAriaLabelledBy } = findListbox().props();
      const [labelId, textId] = toggleAriaLabelledBy.split(' ');

      expect(document.getElementById(labelId).textContent).toBe('Workforce unit');
      expect(textId).toBe(toggleId);
    });

    it('gives tree rows their level', () => {
      expect(rowFor('acme')).toMatchObject({ level: 1 });
      expect(rowFor('eng')).toMatchObject({ level: 2 });
    });

    it('lists the top-level items open and everything beneath them closed', () => {
      expect(names()).toEqual(['Acme', 'Engineering', 'Sales', 'Finance']);
      expect(rowFor('acme')).toMatchObject({ depth: 0, expandable: true, expanded: true });
      expect(rowFor('eng')).toMatchObject({ depth: 1, expandable: true, expanded: false });
      expect(rowFor('sales')).toMatchObject({ depth: 1, expandable: false });
      expect(rowFor('finance')).toMatchObject({ depth: 0, expandable: false });
    });

    it('lists the children of an expanded item beneath it', async () => {
      await expand('eng');

      expect(names()).toEqual([
        'Acme',
        'Engineering',
        'Platform',
        'Product Engineering',
        'Sales',
        'Finance',
      ]);
      expect(rowFor('platform')).toMatchObject({ depth: 2 });
    });

    it('hides the children again when the item is collapsed', async () => {
      await collapse('acme');

      expect(names()).toEqual(['Acme', 'Finance']);
    });

    it('shows an item whose parent is missing as a root', () => {
      createComponent({
        items: [...treeItems, { id: 'orphan', name: 'Orphan', parentId: 'gone' }],
      });

      expect(rowFor('orphan')).toMatchObject({ depth: 0, expandable: false });
    });

    it('shows an item that names itself as its parent as a root', () => {
      createComponent({ items: [{ id: 'loop', name: 'Loop', parentId: 'loop' }] });

      expect(names()).toEqual(['Loop']);
    });

    it('renders nothing selected', () => {
      expect(findListbox().props('selected')).toEqual([]);
      expect(findListbox().props('toggleText')).toBe('All units');
    });
  });

  describe('result count announced to screen readers', () => {
    it('counts the tree rows', () => {
      createComponent();

      expect(summary()).toBe('4 results');
    });

    it('ignores the Selected section', () => {
      createComponent({ value: ['sales', 'finance'] });

      expect(summary()).toBe('4 results');
    });

    it('ignores the "Show more" row', () => {
      const items = Array.from({ length: 101 }, (_, i) => ({
        id: `u${i}`,
        name: `Unit ${i}`,
        parentId: null,
      }));
      createComponent({ items });

      expect(summary()).toBe('100 results');
    });

    it('counts the search matches', async () => {
      createComponent();
      findListbox().vm.$emit('search', 'engineering');
      await nextTick();

      expect(summary()).toBe('2 results');
    });
  });

  describe('a wide level', () => {
    const children = Array.from({ length: 150 }, (_, i) => ({
      id: `c${i}`,
      name: `Child ${i}`,
      parentId: 'acme',
    }));
    const moreValue = 'acme::more';

    beforeEach(() => createComponent({ items: [treeItems[0], ...children] }));

    it('lists the first 100 children, then a row to show more', () => {
      expect(treeOptions()).toHaveLength(102);
      expect(treeOptions().at(-1)).toMatchObject({
        value: moreValue,
        text: 'Show 50 more',
        depth: 1,
        isMore: true,
      });
    });

    it('lists the rest when the row is picked, without changing the selection', async () => {
      await toggle(moreValue);

      expect(treeOptions()).toHaveLength(151);
      expect(rowFor(moreValue)).toBeUndefined();
      expect(findListbox().props('selected')).toEqual([]);
    });

    it('keeps the active option where the row was', async () => {
      await toggle(moreValue);
      jest.runOnlyPendingTimers();
      await waitForPromises();

      expect(focusItem).toHaveBeenCalledWith(101, [], true);
    });
  });

  describe('tree keys', () => {
    beforeEach(() => createComponent());

    // `focusItem` is stubbed in these specs, so this fails when an upgrade of `@gitlab/ui` drops it.
    it('relies on a focusItem method that GlCollapsibleListbox still has', () => {
      expect(GlCollapsibleListbox.methods.focusItem).toEqual(expect.any(Function));
    });

    it('expands a collapsed row on Right and keeps it active', async () => {
      await press('ArrowRight', 'eng');

      expect(rowFor('eng').expanded).toBe(true);
      expect(focusItem).toHaveBeenCalledWith(1, [], true);
    });

    it('finds the row from the search input while the tree is shown', async () => {
      await press('ArrowRight', 'eng', { viaSearch: true });

      expect(rowFor('eng').expanded).toBe(true);
    });

    it('collapses an expanded row on Left', async () => {
      await press('ArrowLeft', 'acme');

      expect(names()).toEqual(['Acme', 'Finance']);
      expect(focusItem).toHaveBeenCalledWith(0, [], true);
    });

    it('moves to the parent on Left from a collapsed row', async () => {
      await press('ArrowLeft', 'sales');

      expect(focusItem).toHaveBeenCalledWith(0, [], true);
      expect(rowFor('acme').expanded).toBe(true);
    });

    it('does nothing on Right for a row without children', async () => {
      await press('ArrowRight', 'sales');

      expect(focusItem).not.toHaveBeenCalled();
    });

    it('leaves the keys to the search input while searching', async () => {
      findListbox().vm.$emit('search', 'eng');
      await nextTick();
      await press('ArrowRight', 'eng', { viaSearch: true });

      expect(focusItem).not.toHaveBeenCalled();
    });
  });

  describe('selecting', () => {
    beforeEach(() => createComponent());

    it('selects an item', async () => {
      await toggle('sales');

      expect(rowFor('sales')).toMatchObject({ selected: true, indeterminate: false });
    });

    it('marks the parents of a selected item as partially selected', async () => {
      await expand('eng');
      await toggle('platform');

      expect(rowFor('platform')).toMatchObject({ selected: true });
      expect(rowFor('eng')).toMatchObject({ selected: false, indeterminate: true });
      expect(rowFor('acme')).toMatchObject({ selected: false, indeterminate: true });
      expect(rowFor('sales')).toMatchObject({ selected: false, indeterminate: false });
    });

    it('shows everything beneath a selected item as selected and locked', async () => {
      await expand('eng');
      await toggle('eng');

      expect(rowFor('eng')).toMatchObject({ selected: true, disabled: false });
      expect(rowFor('platform')).toMatchObject({ selected: true, disabled: true });
      expect(rowFor('product')).toMatchObject({ selected: true, disabled: true });
      expect(rowFor('acme')).toMatchObject({ indeterminate: true });
    });

    it('keeps locked rows in the listbox selection', async () => {
      await expand('eng');
      await toggle('eng');

      expect(findListbox().props('selected')).toEqual(
        expect.arrayContaining(['eng', 'platform', 'product']),
      );
    });

    it('does not change a locked item', async () => {
      await expand('eng');
      await toggle('eng');
      await untoggle('platform');
      close();

      expect(wrapper.emitted('input')).toEqual([[['eng']]]);
    });

    it('replaces the selection beneath an item when that item is selected', async () => {
      await expand('eng');
      await toggle('platform');
      await toggle('sales');
      await toggle('eng');
      close();

      expect(wrapper.emitted('input')).toEqual([[['sales', 'eng']]]);
    });

    it('drops a given selection that sits beneath another', () => {
      createComponent({ value: ['eng', 'platform', 'sales'] });

      expect(findListbox().props('toggleText')).toBe('2 units selected');
      expect(rowFor('eng')).toMatchObject({ selected: true, disabled: false });
      close();

      expect(wrapper.emitted('input')).toEqual([[['eng', 'sales']]]);
    });

    it('drops a selection beneath another when the value changes', async () => {
      await wrapper.setProps({ value: ['eng', 'platform'] });

      expect(findListbox().props('toggleText')).toBe('Engineering');
    });

    it('drops a selection beneath another once the items load', async () => {
      createComponent({ items: [], value: ['eng', 'platform'] });
      await wrapper.setProps({ items: treeItems });

      expect(findListbox().props('toggleText')).toBe('Engineering');
    });

    it('selects an item whose parents form a loop', async () => {
      createComponent({
        items: [
          { id: 'a', name: 'A', parentId: 'b' },
          { id: 'b', name: 'B', parentId: 'a' },
        ],
      });
      findListbox().vm.$emit('search', 'a');
      await nextTick();
      await toggle('a');

      expect(options().find(({ value }) => value === 'a')).toMatchObject({
        selected: true,
        disabled: false,
      });
      expect(findListbox().props('toggleText')).toBe('A');
    });

    it('deselects an item', async () => {
      await toggle('sales');
      await untoggle('sales');

      expect(rowFor('sales')).toMatchObject({ selected: false });
    });

    it('clears the partial state when the last item beneath is deselected', async () => {
      await toggle('sales');
      await untoggle('sales');

      expect(rowFor('acme')).toMatchObject({ indeterminate: false });
    });

    it('clears the selection on reset', async () => {
      await toggle('sales');
      findListbox().vm.$emit('reset');
      await nextTick();

      expect(rowFor('sales')).toMatchObject({ selected: false });
    });

    it('ignores a selection that changes nothing', () => {
      findListbox().vm.$emit('select', []);

      expect(findListbox().props('selected')).toEqual([]);
    });
  });

  describe('the Selected section', () => {
    beforeEach(() => createComponent({ value: ['eng', 'finance'] }));

    it('pins the selected items above the tree, naming each parent', () => {
      const [selected, tree] = findListbox().props('items');

      expect(selected.text).toBe('Selected');
      expect(selected.options.map(({ text, parentName }) => [text, parentName])).toEqual([
        ['Engineering', 'Acme'],
        ['Finance', null],
      ]);
      expect(tree.text).toBe('Workforce unit');
    });

    it('gives each pinned row a value of its own', () => {
      const [selected] = findListbox().props('items');

      expect(selected.options.map(({ value }) => value)).toEqual([
        'eng::selected',
        'finance::selected',
      ]);
      expect(findListbox().props('selected')).toEqual(
        expect.arrayContaining(['eng::selected', 'eng', 'finance::selected', 'finance']),
      );
    });

    it('deselects an item from its pinned row', async () => {
      await untoggle('eng::selected');
      close();

      expect(wrapper.emitted('input')).toEqual([[['finance']]]);
    });

    it('has no section without a selection', () => {
      createComponent();

      expect(
        findListbox()
          .props('items')
          .every((row) => !row.options),
      ).toBe(true);
    });
  });

  describe('a selected ID the units do not include', () => {
    beforeEach(() => {
      createComponent({ value: ['gone'] });
    });

    it('counts as selected for the listbox, so it offers Clear selection', () => {
      expect(findListbox().props('selected')).toEqual(['gone']);
    });

    it('is removed with the others by clearing the selection', async () => {
      findListbox().vm.$emit('reset');
      await nextTick();

      expect(findListbox().props('selected')).toEqual([]);
      expect(findListbox().props('toggleText')).toBe('All units');
    });

    it('stays selected beside a loaded unit', async () => {
      await toggle('sales');

      expect(findListbox().props('selected')).toEqual(expect.arrayContaining(['gone', 'sales']));
    });
  });

  describe('toggle text', () => {
    it('names a single selected item', () => {
      createComponent({ value: ['sales'] });

      expect(findListbox().props('toggleText')).toBe('Sales');
    });

    it('counts several selected items', () => {
      createComponent({ value: ['sales', 'eng'] });

      expect(findListbox().props('toggleText')).toBe('2 units selected');
    });

    it('counts a selected ID that is not in the list', () => {
      createComponent({ value: ['gone'] });

      expect(findListbox().props('toggleText')).toBe('1 unit selected');
    });

    it('says All units for no selection', () => {
      createComponent();

      expect(findListbox().props('toggleText')).toBe('All units');
    });

    it('says Loading while loading', () => {
      createComponent({ loading: true });

      expect(findListbox().props()).toMatchObject({
        toggleText: 'Loading',
        disabled: true,
        loading: true,
      });
    });
  });

  describe('search', () => {
    beforeEach(async () => {
      createComponent({ value: ['sales'] });
      findListbox().vm.$emit('search', 'product');
      await nextTick();
    });

    it('lists the matches flat, naming their parents and dropping the Selected section', () => {
      expect(
        options().map(({ text, depth, parentName, expandable }) => [
          text,
          depth,
          parentName,
          expandable,
        ]),
      ).toEqual([['Product Engineering', 0, 'Engineering', false]]);
    });

    it('matches regardless of case', async () => {
      findListbox().vm.$emit('search', 'SALES');
      await nextTick();

      expect(options().map(({ text }) => text)).toEqual(['Sales']);
    });

    it('keeps the picks selected when no result is one of them', () => {
      expect(findListbox().props('selected')).toEqual(['sales::selected']);
    });

    it('keeps selected items selected in the results', async () => {
      findListbox().vm.$emit('search', 'sales');
      await nextTick();

      expect(options()).toEqual([expect.objectContaining({ value: 'sales', selected: true })]);
    });

    it('returns to the tree when the search is cleared', async () => {
      findListbox().vm.$emit('search', '');
      await nextTick();

      expect(findListbox().props('items')[0].text).toBe('Selected');
    });

    it('caps the results and asks to refine the search', async () => {
      const items = Array.from({ length: 250 }, (_, i) => ({
        id: `u${i}`,
        name: `Unit ${i}`,
        parentId: null,
      }));
      createComponent({ items });
      findListbox().vm.$emit('search', 'unit');
      await nextTick();

      expect(options()).toHaveLength(200);
      expect(wrapper.findByTestId('workforce-unit-picker-truncated').text()).toBe(
        'Refine your search to see more results',
      );
    });

    it('shows no notice when every match is listed', () => {
      expect(wrapper.findByTestId('workforce-unit-picker-truncated').exists()).toBe(false);
    });
  });

  describe('committing', () => {
    beforeEach(() => createComponent());

    it('emits the selection once the listbox closes, not on each pick', async () => {
      await toggle('sales');
      await toggle('finance');

      expect(wrapper.emitted('input')).toBeUndefined();

      close();

      expect(wrapper.emitted('input')).toEqual([[['sales', 'finance']]]);
    });

    it('emits nothing when the picks cancel out', async () => {
      await toggle('sales');
      await untoggle('sales');
      close();

      expect(wrapper.emitted('input')).toBeUndefined();
    });

    it('emits nothing when it closes again without changes', async () => {
      await toggle('sales');
      close();
      await wrapper.setProps({ value: ['sales'] });
      close();

      expect(wrapper.emitted('input')).toHaveLength(1);
    });

    it('emits an empty selection after a reset', () => {
      createComponent({ value: ['sales'] });
      findListbox().vm.$emit('reset');
      close();

      expect(wrapper.emitted('input')).toEqual([[[]]]);
    });

    it('follows a change of the value', async () => {
      await wrapper.setProps({ value: ['finance'] });

      expect(rowFor('finance')).toMatchObject({ selected: true });
    });

    it('closes the listbox on Done', () => {
      findFooter().vm.$emit('done');

      expect(closeListbox).toHaveBeenCalled();
    });
  });

  describe('summary', () => {
    it('describes a single selection', () => {
      createComponent({ value: ['sales'] });

      expect(wrapper.findByTestId('workforce-unit-picker-summary').text()).toBe(
        '1 unit, including its sub-units',
      );
    });

    it('describes several selections', () => {
      createComponent({ value: ['sales', 'eng'] });

      expect(wrapper.findByTestId('workforce-unit-picker-summary').text()).toBe(
        '2 units, including their sub-units',
      );
    });

    it('is not shown without a selection', () => {
      createComponent();

      expect(wrapper.findByTestId('workforce-unit-picker-summary').exists()).toBe(false);
    });
  });
});
