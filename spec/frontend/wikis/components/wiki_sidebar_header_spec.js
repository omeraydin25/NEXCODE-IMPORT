import { GlNavItem } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WikiSidebarHeader from '~/wikis/components/wiki_sidebar_header.vue';

describe('WikiSidebarHeader', () => {
  let wrapper;

  const findToggle = () => wrapper.findComponent(GlNavItem);

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(WikiSidebarHeader, { propsData: props });
  };

  it('displays the title', () => {
    createComponent();

    expect(wrapper.text()).toContain('Pages');
  });

  it('renders the toggle as a collapsed parent nav item', () => {
    createComponent();

    expect(findToggle().props()).toMatchObject({ isParent: true, expanded: false });
  });

  it('renders the toggle as an expanded parent nav item', () => {
    createComponent({ pagesListExpanded: true });

    expect(findToggle().props('expanded')).toBe(true);
  });

  it('emits the toggle event when the toggle is clicked', () => {
    createComponent();

    findToggle().vm.$emit('click');

    expect(wrapper.emitted('toggle-pages-list')).toHaveLength(1);
  });
});
