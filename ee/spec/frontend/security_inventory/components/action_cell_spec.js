import {
  GlDisclosureDropdown,
  GlDisclosureDropdownGroup,
  GlDisclosureDropdownItem,
} from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ActionCell from 'ee/security_inventory/components/action_cell.vue';
import { isSubGroup } from 'ee/security_inventory/utils';
import { mockProjects, mockSubgroups } from '../mock_data';

describe('ActionCell', () => {
  let wrapper;

  const mockProject = mockProjects[0];
  const mockGroup = mockSubgroups[0];

  const createComponent = (
    props = {},
    provide = {
      canManageAttributes: false,
      canApplyProfiles: false,
    },
  ) => {
    wrapper = shallowMountExtended(ActionCell, {
      propsData: {
        item: {},
        ...props,
      },
      provide,
    });
  };

  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findDropdownItems = () => wrapper.findAllComponents(GlDisclosureDropdownItem);
  const findDropdownGroup = () => wrapper.findComponent(GlDisclosureDropdownGroup);

  const vulnerabilityPath = (item) =>
    isSubGroup(item)
      ? `/groups/${item.fullPath}/-/security/vulnerabilities`
      : `/${item.fullPath}/-/security/vulnerability_report`;

  describe.each`
    type         | item           | viewText           | showToolCoverage
    ${'project'} | ${mockProject} | ${'View project'}  | ${true}
    ${'group'}   | ${mockGroup}   | ${'View subgroup'} | ${false}
  `('when rendering $type item', ({ item, viewText, showToolCoverage }) => {
    beforeEach(() => {
      createComponent({ item });
    });

    it('renders GlDisclosureDropdown', () => {
      expect(findDropdown().exists()).toBe(true);
    });

    it('renders dropdown items for each action', () => {
      const items = findDropdownItems().wrappers;
      const expectedLength = showToolCoverage ? 3 : 2;

      expect(items).toHaveLength(expectedLength);

      expect(items[0].props('item')).toMatchObject({
        text: viewText,
        href: item.webPath,
      });

      expect(items[1].props('item')).toMatchObject({
        text: 'View vulnerability report',
        href: vulnerabilityPath(item),
      });

      if (showToolCoverage) {
        expect(items[2].props('item')).toMatchObject({
          text: 'Manage security configuration',
          href: `/${item.fullPath}/-/security/configuration`,
        });
      }
    });
  });

  describe('for project items', () => {
    beforeEach(() => {
      createComponent({ item: mockProject });
    });

    it('renders a link to the security configuration page', () => {
      const items = findDropdownItems().wrappers;

      expect(items[2].props('item')).toMatchObject({
        text: 'Manage security configuration',
        href: `/${mockProject.fullPath}/-/security/configuration`,
      });
    });
  });

  describe('with canManageAttributes permission', () => {
    beforeEach(() => {
      createComponent(
        { item: mockProject },
        {
          canManageAttributes: true,
          canApplyProfiles: false,
        },
      );
    });

    it('renders "Edit security attributes" action', () => {
      const items = findDropdownItems().wrappers;

      expect(items[3].props('item')).toMatchObject({
        text: 'Edit security attributes',
      });
    });

    it('attributes action emits "open-attributes-drawer"', () => {
      const items = findDropdownItems().wrappers;
      items[3].props('item').action();

      expect(wrapper.emitted('open-attributes-drawer')).toEqual([[mockProject]]);
    });
  });

  describe('with canApplyProfiles permission', () => {
    beforeEach(() => {
      createComponent(
        { item: mockGroup },
        {
          canManageAttributes: true,
          canApplyProfiles: true,
        },
      );
    });

    it('renders "Manage security scanners for subgroup projects" action', () => {
      expect(findDropdownItems().at(0).props('item')).toMatchObject({
        text: 'Manage security scanners for subgroup projects',
      });
    });

    it('emits "open-scanners-drawer" event when scanners action is clicked', () => {
      findDropdownItems().at(0).props('item').action();

      expect(wrapper.emitted('open-scanners-drawer')[0][0]).toEqual(mockGroup.id);
    });
  });

  describe('second section border', () => {
    it.each`
      description                             | item           | canApplyProfiles | bordered
      ${'there are first section actions'}    | ${mockGroup}   | ${true}          | ${true}
      ${'there are no first section actions'} | ${mockGroup}   | ${false}         | ${false}
      ${'the item is a project'}              | ${mockProject} | ${true}          | ${false}
    `('has bordered=$bordered when $description', ({ item, canApplyProfiles, bordered }) => {
      createComponent({ item }, { canApplyProfiles, canManageAttributes: false });

      expect(findDropdownGroup().props('bordered')).toBe(bordered);
    });
  });

  describe('available actions', () => {
    describe.each`
      type         | item           | canApplyProfiles | canManageAttributes | expectedItems
      ${'project'} | ${mockProject} | ${true}          | ${true}             | ${['View project', 'View vulnerability report', 'Manage security configuration', 'Edit security attributes']}
      ${'project'} | ${mockProject} | ${true}          | ${false}            | ${['View project', 'View vulnerability report', 'Manage security configuration']}
      ${'group'}   | ${mockGroup}   | ${true}          | ${true}             | ${['Manage security scanners for subgroup projects', 'View subgroup', 'View vulnerability report']}
      ${'group'}   | ${mockGroup}   | ${false}         | ${true}             | ${['View subgroup', 'View vulnerability report']}
    `(
      'permissions: when canApplyProfiles is $canApplyProfiles and canManageAttributes is $canManageAttributes',
      ({ item, canApplyProfiles, canManageAttributes, expectedItems }) => {
        beforeEach(() => {
          createComponent(
            { item },
            {
              canApplyProfiles,
              canManageAttributes,
            },
          );
        });

        it('renders correct actions', () => {
          const items = findDropdownItems().wrappers.map((w) => w.props('item').text);

          expect(items).toStrictEqual(expectedItems);
        });
      },
    );
  });
});
