import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WorkItemLoading from '~/work_items/components/work_item_loading.vue';
import WorkItemNotesLoading from '~/work_items/components/notes/work_item_notes_loading.vue';

describe('Work Item Loading spec', () => {
  let wrapper;

  const findWorkItemTwoColumnLoading = () => wrapper.findByTestId('work-item-two-column-loading');
  const findWorkItemTitleMetaLoading = () => wrapper.findByTestId('work-title-and-meta-loading');
  const findWorkItemDescriptionLoading = () =>
    wrapper.findByTestId('work-item-description-loading');
  const findWorkItemAttributesXsSmLoading = () =>
    wrapper.findByTestId('work-item-attributes-xssm-loading');
  const findWorkItemAttributesMdUpLoading = () =>
    wrapper.findByTestId('work-item-attributes-mdup-loading');
  const findWorkItemActivityPlaceholder = () =>
    wrapper.findByTestId('work-item-activity-placeholder-loading');
  const findWorkItemNotesLoading = () => wrapper.findComponent(WorkItemNotesLoading);
  const findLoaders = () =>
    findWorkItemAttributesXsSmLoading().findAll('.gl-animate-skeleton-loader');

  const createComponent = (propsData = {}) => {
    wrapper = shallowMountExtended(WorkItemLoading, { propsData });
  };

  describe('Work Item Two Column loading view', () => {
    beforeEach(() => {
      createComponent();
    });

    it('announces the loading state to screen readers', () => {
      expect(wrapper.attributes('role')).toBe('status');
      expect(wrapper.find('.gl-sr-only').text()).toBe('Loading');
    });

    it('renders the two column loading', () => {
      expect(findWorkItemTwoColumnLoading().exists()).toBe(true);
    });

    it('renders the title and meta loading skeleton', () => {
      expect(findWorkItemTitleMetaLoading().exists()).toBe(true);
    });

    it('renders the description loading skeleton', () => {
      expect(findWorkItemDescriptionLoading().exists()).toBe(true);
    });

    it('renders the attributes loading skeleton', () => {
      expect(findWorkItemAttributesXsSmLoading().exists()).toBe(true);
      expect(findWorkItemAttributesMdUpLoading().exists()).toBe(true);
      // there are two separate loaders for each attribute, one representing the label
      // and the other representing the value
      expect(findLoaders()).toHaveLength(WorkItemLoading.loader.attributesRepeat * 2);
    });

    it('renders the activity placeholder loading skeleton', () => {
      expect(findWorkItemActivityPlaceholder().exists()).toBe(true);
    });

    it('renders the notes loading skeleton', () => {
      expect(findWorkItemNotesLoading().exists()).toBe(true);
    });
  });

  describe('without the sidebar', () => {
    beforeEach(() => {
      createComponent({ sidebar: false });
    });

    it('renders one column at md and up', () => {
      expect(findWorkItemTwoColumnLoading().classes()).toContain('sidebar-hidden');
      expect(findWorkItemAttributesMdUpLoading().exists()).toBe(false);
    });

    it('keeps the attributes loading skeleton for stacked widths', () => {
      expect(findWorkItemAttributesXsSmLoading().exists()).toBe(true);
    });
  });
});
