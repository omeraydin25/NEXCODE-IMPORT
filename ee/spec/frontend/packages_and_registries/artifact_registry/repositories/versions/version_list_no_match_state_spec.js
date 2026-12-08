import { GlButton, GlEmptyState } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import VersionListNoMatchState from 'ee/packages_and_registries/artifact_registry/repositories/versions/version_list_no_match_state.vue';

describe('ArtifactRegistryVersionListNoMatchState', () => {
  let wrapper;

  const findEmptyState = () => wrapper.findComponent(GlEmptyState);
  const findClearFilters = () => wrapper.findComponent(GlButton);

  const createComponent = ({ format = 'MAVEN' } = {}) => {
    wrapper = mountExtended(VersionListNoMatchState, {
      propsData: { format },
    });
  };

  describe('the heading and support text', () => {
    it.each([
      ['MAVEN', 'versions'],
      ['NPM', 'versions'],
      ['DOCKER', 'manifests'],
      ['OCI', 'manifests'],
    ])('names what a %s artifact lists', (format, rows) => {
      createComponent({ format });

      expect(findEmptyState().props('title')).toBe('No results found');
      expect(findEmptyState().props('description')).toBe(
        `Edit or clear your filters to see more ${rows}.`,
      );
    });

    it('renders the search illustration rather than the empty-package one', () => {
      createComponent();

      expect(findEmptyState().props('svgPath')).toContain('empty-search');
    });
  });

  describe('the clear-filters action', () => {
    beforeEach(() => {
      createComponent();
    });

    it('is labelled for what it does', () => {
      expect(findClearFilters().text()).toBe('Clear filters');
    });

    it('asks the page to clear the filters when chosen', () => {
      findClearFilters().vm.$emit('click');

      expect(wrapper.emitted('clear-filters')).toEqual([[]]);
    });
  });
});
