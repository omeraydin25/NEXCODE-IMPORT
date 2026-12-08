import { GlButton, GlCollapse, GlNavItem } from '@gitlab/ui';
import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SettingsSideNav from '~/super_sidebar/components/settings_side_nav.vue';
import { HIDDEN_NAV_ITEM_CLASS } from '~/super_sidebar/constants';

describe('SettingsSideNav', () => {
  let wrapper;

  const item = {
    id: 'settings_menu',
    title: 'Settings',
    disclosure_title: 'Project settings',
    items: [
      { id: 'general', title: 'General', link: '/settings/general', is_active: true },
      { id: 'repository', title: 'Repository', link: '/settings/repository', is_active: false },
      {
        id: 'hidden',
        title: 'Hidden',
        link: '/settings/hidden',
        is_active: false,
        link_classes: HIDDEN_NAV_ITEM_CLASS,
      },
    ],
  };

  const findNav = () => wrapper.findByTestId('settings-side-nav');
  const findNavItems = () => wrapper.findAllComponentsByTestId('settings-side-nav-item');
  const findCollapseItems = () =>
    wrapper.findAllComponentsByTestId('settings-side-nav-collapse-item');
  const findToggle = () => wrapper.findComponent(GlButton);
  const findCollapse = () => wrapper.findComponent(GlCollapse);
  const findChevron = () => wrapper.findComponentByTestId('settings-side-nav-toggle-chevron');

  const createComponent = ({ provide = { panelType: 'project' }, propsData = { item } } = {}) => {
    wrapper = shallowMountExtended(SettingsSideNav, {
      propsData,
      provide,
      stubs: { GlNavItem, GlButton },
    });
  };

  beforeEach(() => {
    createComponent();
  });

  it('labels the navigation with the section title', () => {
    expect(findNav().attributes('aria-label')).toBe('Settings');
  });

  it('renders a nav item for each visible settings page', () => {
    expect(findNavItems().wrappers.map((navItem) => navItem.text())).toEqual([
      'General',
      'Repository',
    ]);
  });

  it('links each nav item to its page and marks the active one', () => {
    expect(findNavItems().at(0).props()).toMatchObject({
      href: '/settings/general',
      selected: true,
    });
    expect(findNavItems().at(1).props()).toMatchObject({
      href: '/settings/repository',
      selected: false,
    });
  });

  it('hides the selected indicator on every nav item', () => {
    findNavItems().wrappers.forEach((navItem) => {
      expect(navItem.props('showIndicator')).toBe(false);
    });
  });

  it('tracks clicks on the nav items with the panel type', () => {
    expect(findNavItems().at(1).attributes()).toMatchObject({
      'data-track-action': 'click_menu_item',
      'data-track-label': 'repository',
      'data-track-property': 'nav_panel_project',
    });
  });

  it('tracks clicks with an unknown panel when no panel type is provided', () => {
    createComponent({ provide: {} });

    expect(findNavItems().at(0).attributes('data-track-property')).toBe('nav_panel_unknown');
  });

  describe('on small screens', () => {
    it('renders a collapsed toggle labelled with the qualified section title', () => {
      expect(findToggle().props()).toMatchObject({
        category: 'tertiary',
        icon: 'settings',
        block: true,
      });
      expect(findToggle().text()).toBe('Project settings');
      expect(findToggle().attributes('aria-expanded')).toBe('false');
      expect(findToggle().attributes('aria-controls')).toBe(findCollapse().attributes('id'));
      expect(findChevron().props('name')).toBe('chevron-right');
      expect(findCollapse().props('visible')).toBe(false);
    });

    it('expands the collapse when the toggle is clicked', async () => {
      findToggle().vm.$emit('click');
      await nextTick();

      expect(findToggle().attributes('aria-expanded')).toBe('true');
      expect(findChevron().props('name')).toBe('chevron-down');
      expect(findCollapse().props('visible')).toBe(true);
    });

    it('renders the visible settings pages in the collapse', () => {
      expect(findCollapseItems().wrappers.map((navItem) => navItem.text())).toEqual([
        'General',
        'Repository',
      ]);
    });

    describe('when the item has no disclosure title', () => {
      beforeEach(() => {
        createComponent({ propsData: { item: { ...item, disclosure_title: undefined } } });
      });

      it('labels the toggle with the section title', () => {
        expect(findToggle().text()).toBe('Settings');
      });
    });
  });

  describe('with nested sections', () => {
    const nestedItem = {
      id: 'settings_menu',
      title: 'Settings',
      items: [
        { id: 'profile_menu', title: 'Profile', link: '/profile', is_active: false, items: [] },
        {
          id: 'access_menu',
          title: 'Access',
          link: '/password',
          is_active: true,
          items: [
            { id: 'password', title: 'Password', link: '/password', is_active: false },
            { id: 'ssh_keys', title: 'SSH keys', link: '/ssh_keys', is_active: true },
            {
              id: 'hidden',
              title: 'Hidden',
              link: '/hidden',
              is_active: false,
              link_classes: HIDDEN_NAV_ITEM_CLASS,
            },
          ],
        },
      ],
    };
    const findGroups = () => wrapper.findAllByTestId('settings-side-nav-group');

    beforeEach(() => {
      wrapper = shallowMountExtended(SettingsSideNav, {
        propsData: { item: nestedItem },
        provide: { panelType: 'profile' },
        stubs: { GlNavItem, GlButton },
      });
    });

    it('renders the top-level links, then the visible pages of each section under its heading', () => {
      expect(findNavItems().wrappers.map((navItem) => navItem.text())).toEqual([
        'Profile',
        'Password',
        'SSH keys',
      ]);
      expect(findGroups()).toHaveLength(1);
      expect(findGroups().at(0).text()).toContain('Access');
    });

    it('labels the group list with its heading', () => {
      const list = findGroups().at(0).find('ul');

      expect(
        findGroups()
          .at(0)
          .find(`#${list.attributes('aria-labelledby')}`)
          .text(),
      ).toBe('Access');
    });

    it('marks only the active page of the section as selected', () => {
      expect(findNavItems().wrappers.map((navItem) => navItem.props('selected'))).toEqual([
        false,
        false,
        true,
      ]);
    });

    it('renders the nested sections in the collapse', () => {
      expect(findCollapseItems().wrappers.map((navItem) => navItem.text())).toEqual([
        'Profile',
        'Password',
        'SSH keys',
      ]);
    });
  });
});
