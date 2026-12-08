import { GlButton, GlTab, GlTableLite } from '@gitlab/ui';
import { shallowMountExtended, mountExtended } from 'helpers/vue_test_utils_helper';
import PermissionsTable from 'ee/pages/projects/shared/permissions/secrets_manager/components/secrets_manager_permissions_table.vue';
import {
  PERMISSION_CATEGORY_ROLE,
  PERMISSION_CATEGORY_USER,
} from 'ee/pages/projects/shared/permissions/secrets_manager/constants';
import { OWNER_PERMISSION_NODE, ROLE_PERMISSION_NODE, USER_PERMISSION_NODE } from '../mock_data';

describe('PermissionsTable', () => {
  let wrapper;

  // Only declare the prop we assert on. Leaving title undeclared keeps it in
  // $attrs, which is what the neighbouring attributes('title') test reads.
  const GlTabStub = {
    name: 'GlTab',
    props: { titleLinkAttributes: { type: Object, default: () => ({}) } },
    template: '<div><slot /></div>',
  };

  const createComponent = ({ props, mountFn = shallowMountExtended } = {}) => {
    wrapper = mountFn(PermissionsTable, {
      propsData: {
        canDelete: true,
        items: [],
        permissionCategory: PERMISSION_CATEGORY_USER,
        ...props,
      },
      stubs: { GlTab: GlTabStub },
    });
  };

  const findTab = () => wrapper.findComponent(GlTab);
  const findTable = () => wrapper.findComponent(GlTableLite);
  const findRowCell = (rowIndex = 0) =>
    findTable().findAll('tbody > tr').at(rowIndex).findAll('td');
  const findDeleteButton = (row) =>
    findTable().findAll('tbody > tr').at(row).findComponent(GlButton);

  const userFields = [
    { key: 'user', label: 'User' },
    { key: 'role', label: 'Role' },
    { key: 'scope', label: 'Scope' },
    { key: 'expiration', label: 'Expiration' },
    { key: 'access-granted', label: 'Access granted' },
    { key: 'actions', label: 'Actions' },
  ];
  const roleFields = [
    { key: 'role', label: 'Role' },
    { key: 'scope', label: 'Scope' },
    { key: 'expiration', label: 'Expiration' },
    { key: 'access-granted', label: 'Access granted' },
    { key: 'actions', label: 'Actions' },
  ];

  // The E2E page object looks these up by name, so a rename here must fail a spec.
  const userTestids = {
    tab: 'secrets-manager-users-tab',
    table: 'secrets-manager-users-content',
  };
  const roleTestids = {
    tab: 'secrets-manager-roles-tab',
    table: 'secrets-manager-roles-content',
  };

  describe("when user can't delete", () => {
    beforeEach(() => {
      createComponent({ props: { canDelete: false } });
    });

    it('does not render the actions column', () => {
      expect(findTable().props('fields')).not.toMatchObject({ key: 'actions', label: 'Actions' });
    });
  });

  describe.each`
    permissionCategory | tableFields   | title      | testids
    ${'USER'}          | ${userFields} | ${'Users'} | ${userTestids}
    ${'ROLE'}          | ${roleFields} | ${'Roles'} | ${roleTestids}
  `('$permissionCategory table', ({ permissionCategory, tableFields, title, testids }) => {
    beforeEach(() => {
      createComponent({ props: { permissionCategory } });
    });

    it('renders the correct title', () => {
      expect(findTab().attributes('title')).toBe(title);
    });

    it('renders the correct table fields', () => {
      expect(findTable().props('fields')).toMatchObject(tableFields);
    });

    it('renders the tab and table testids', () => {
      expect(findTab().props('titleLinkAttributes')).toEqual({ 'data-testid': testids.tab });
      expect(findTable().attributes('data-testid')).toBe(testids.table);
    });
  });

  describe('User table', () => {
    beforeEach(() => {
      createComponent({
        mountFn: mountExtended,
        props: {
          items: [USER_PERMISSION_NODE],
          permissionCategory: PERMISSION_CATEGORY_USER,
        },
      });
    });

    it('renders user info', () => {
      expect(findRowCell().at(0).text()).toContain('kristina.moen');
      expect(findRowCell().at(1).text()).toContain('Maintainer');
      expect(findRowCell().at(2).text()).toBe('Read metadata, Read value, Create, Update, Delete');
      expect(findRowCell().at(3).text()).toContain('Never');
      expect(findRowCell().at(4).text()).toContain('root');
    });

    it('links the user and the granting user to their profile paths', () => {
      expect(findRowCell().at(0).find('a').attributes('href')).toBe('/kristina.moen');
      expect(findRowCell().at(4).find('a').attributes('href')).toBe('/root');
    });

    it('emits delete-permission event when clicking on delete button', () => {
      expect(wrapper.emitted('delete-permission')).toBeUndefined();

      findDeleteButton(0).trigger('click');

      expect(wrapper.emitted('delete-permission')).toHaveLength(1);
      expect(wrapper.emitted('delete-permission')[0][0]).toMatchObject({
        id: 49,
        type: 'USER',
        user: {
          name: 'Ginny McGlynn',
        },
      });
    });
  });

  describe('Role table', () => {
    const findOwner = () => findRowCell();
    const findReporter = () => findRowCell(1);

    beforeEach(() => {
      createComponent({
        mountFn: mountExtended,
        props: {
          items: [OWNER_PERMISSION_NODE, ROLE_PERMISSION_NODE],
          permissionCategory: PERMISSION_CATEGORY_ROLE,
        },
      });
    });

    it('renders role info', () => {
      expect(findOwner().at(0).text()).toBe('Owner');
      expect(findOwner().at(1).text()).toBe('Read metadata, Create, Update, Delete');
      expect(findOwner().at(2).text()).toBe('Never');
      expect(findOwner().at(3).text()).toBe('N/A');

      expect(findReporter(1).at(0).text()).toBe('Reporter');
      expect(findReporter(1).at(1).text()).toBe('Read metadata, Create, Update');
      expect(findReporter(1).at(2).text()).toBe('Jan 1, 2035');
      expect(findReporter(1).at(3).text()).toContain('root');
    });

    it('links the granting user to their profile path', () => {
      expect(findReporter(1).at(3).find('a').attributes('href')).toBe('/root');
    });

    it('emits delete-permission event when clicking on delete button', () => {
      expect(wrapper.emitted('delete-permission')).toBeUndefined();

      findDeleteButton(1).trigger('click');

      expect(wrapper.emitted('delete-permission')).toHaveLength(1);
      expect(wrapper.emitted('delete-permission')[0][0]).toMatchObject({
        id: 20,
        type: 'ROLE',
        user: null,
      });
    });
  });
});
