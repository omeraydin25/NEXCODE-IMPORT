import { GlButton } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import SelectionBar from 'ee/packages_and_registries/artifact_registry/repositories/versions/selection_bar.vue';

describe('ArtifactRegistrySelectionBar', () => {
  let wrapper;

  const findBar = () => wrapper.findByTestId('selection-bar');
  const findStatus = () => wrapper.findByTestId('selection-status');
  const findAnnouncement = () => wrapper.findByTestId('selection-announcement');
  const findOffer = () => wrapper.findComponentByTestId('select-matching');
  const findClear = () => wrapper.findComponentByTestId('clear-selection');
  const findDelete = () => wrapper.findComponentByTestId('delete-selection');
  const findButtonTexts = () => wrapper.findAllComponents(GlButton).wrappers.map((b) => b.text());

  const createComponent = (props = {}) => {
    wrapper = mountExtended(SelectionBar, {
      propsData: { family: 'packages', selectedCount: 20, ...props },
    });
  };

  describe('when nothing is selected', () => {
    beforeEach(() => {
      createComponent({ selectedCount: 0 });
    });

    it('renders no bar', () => {
      expect(findBar().exists()).toBe(false);
    });

    it('keeps its live region mounted and silent', () => {
      expect(findAnnouncement().attributes()).toMatchObject({
        'aria-live': 'polite',
        'aria-atomic': 'true',
      });
      expect(findAnnouncement().text()).toBe('');
    });
  });

  describe('when rows are selected', () => {
    beforeEach(() => {
      createComponent({ selectedCount: 1000 });
    });

    it('shows the formatted selected count', () => {
      expect(findStatus().text()).toBe('1,000 selected');
    });

    it('announces the selected count', () => {
      expect(findAnnouncement().text()).toBe('1,000 selected');
    });

    it('hides the visible count from screen readers, which hear the live region', () => {
      expect(findStatus().attributes('aria-hidden')).toBe('true');
    });

    it('holds Clear all and one destructive Delete, and no other action', () => {
      expect(findButtonTexts()).toEqual(['Clear all', 'Delete']);
      expect(findDelete().props()).toMatchObject({ variant: 'danger', disabled: false });
    });

    it('emits clear from Clear all', async () => {
      await findClear().vm.$emit('click');

      expect(wrapper.emitted('clear')).toEqual([[]]);
    });

    it('emits delete from Delete', async () => {
      await findDelete().vm.$emit('click');

      expect(wrapper.emitted('delete')).toEqual([[]]);
    });
  });

  describe.each`
    family          | clearLabel                        | deleteLabel
    ${'packages'}   | ${'Clear all selected versions'}  | ${'Delete selected versions'}
    ${'containers'} | ${'Clear all selected manifests'} | ${'Delete selected manifests'}
  `('on the $family list', ({ family, clearLabel, deleteLabel }) => {
    beforeEach(() => {
      createComponent({ family });
    });

    it('names what Clear all and Delete act on, starting with their visible text', () => {
      expect(findClear().attributes('aria-label')).toBe(clearLabel);
      expect(findDelete().attributes('aria-label')).toBe(deleteLabel);
    });
  });

  describe('the offer', () => {
    it.each`
      family          | filtered | matchingCount                     | offer
      ${'packages'}   | ${false} | ${{ count: 574, hasMore: false }} | ${'Select all 574 versions'}
      ${'packages'}   | ${true}  | ${{ count: 574, hasMore: false }} | ${'Select all 574 matching versions'}
      ${'packages'}   | ${false} | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all versions'}
      ${'packages'}   | ${true}  | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all matching versions'}
      ${'containers'} | ${false} | ${{ count: 16, hasMore: false }}  | ${'Select all 16 manifests'}
      ${'containers'} | ${true}  | ${{ count: 16, hasMore: false }}  | ${'Select all 16 matching manifests'}
      ${'containers'} | ${false} | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all manifests'}
      ${'containers'} | ${true}  | ${{ count: 1000, hasMore: true }} | ${'Select first 1,000 of all matching manifests'}
    `(
      'reads "$offer" on the first page of $family, filtered: $filtered',
      ({ family, filtered, matchingCount, offer }) => {
        createComponent({ family, filtered, matchingCount, firstPage: true });

        expect(findOffer().text()).toBe(offer);
        expect(findButtonTexts()).toEqual([offer, 'Clear all', 'Delete']);
      },
    );

    describe('on a page other than the first, with more than 1,000 matching rows', () => {
      beforeEach(() => {
        createComponent({ matchingCount: { count: 1000, hasMore: true }, firstPage: false });
      });

      it('renders no offer', () => {
        expect(findOffer().exists()).toBe(false);
      });
    });

    describe('on a page other than the first, with 1,000 matching rows or fewer', () => {
      beforeEach(() => {
        createComponent({ matchingCount: { count: 40, hasMore: false }, firstPage: false });
      });

      it('renders the offer', () => {
        expect(findOffer().text()).toBe('Select all 40 versions');
      });
    });

    describe('when the count resolved null', () => {
      beforeEach(() => {
        createComponent({ matchingCount: null, firstPage: true });
      });

      it('renders no offer and no alert', () => {
        expect(findOffer().exists()).toBe(false);
        expect(findButtonTexts()).toEqual(['Clear all', 'Delete']);
        expect(wrapper.find('[role="alert"]').exists()).toBe(false);
      });
    });

    describe('when the offer is chosen', () => {
      beforeEach(async () => {
        createComponent({ matchingCount: { count: 574, hasMore: false }, firstPage: true });

        await findOffer().vm.$emit('click');
      });

      it('emits select-matching', () => {
        expect(wrapper.emitted('select-matching')).toEqual([[]]);
      });
    });
  });

  describe('while the selection read is in flight', () => {
    beforeEach(() => {
      createComponent({
        selecting: true,
        matchingCount: { count: 574, hasMore: false },
        firstPage: true,
      });
    });

    it('reads Selecting…', () => {
      expect(findStatus().text()).toBe('Selecting…');
    });

    it('announces Selecting…', () => {
      expect(findAnnouncement().text()).toBe('Selecting…');
    });

    it('disables Delete', () => {
      expect(findDelete().props('disabled')).toBe(true);
    });

    it('hides the offer, so the read cannot start twice', () => {
      expect(findOffer().exists()).toBe(false);
    });
  });

  describe('when the selection read resolves', () => {
    beforeEach(async () => {
      createComponent({ selecting: true, selectedCount: 20 });

      await wrapper.setProps({ selecting: false, selectedCount: 998 });
    });

    it('shows and announces the number the read returned', () => {
      expect(findStatus().text()).toBe('998 selected');
      expect(findAnnouncement().text()).toBe('998 selected');
      expect(findDelete().props('disabled')).toBe(false);
    });
  });
});
