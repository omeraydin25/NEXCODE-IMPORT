import { GlFormGroup, GlLink, GlModal, GlSprintf, GlTableLite } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import RoleSelector from '~/members/components/role_selector.vue';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import grantRepositoryRoleMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/grant_repository_role.mutation.graphql';
import getRepositoryRoleAssignmentsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql';
import EditAccessModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/edit_access_modal.vue';
import RoleAccessSummary from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/role_access_summary.vue';
import RolePermissionComparison from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/role_permission_comparison.vue';
import {
  REPOSITORY_ID,
  mockGrantRoleResponse,
  mockRoleAssignmentsLastPage,
} from '../../../mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const [{ assignee: member, grantedBy }] = mockRoleAssignmentsLastPage.nodes;

describe('ArtifactRegistryEditAccessModal', () => {
  let wrapper;
  let mockApollo;
  let grantHandler;
  let assignmentsHandler;
  let mockToast;

  const findModal = () => wrapper.findComponent(GlModal);
  const findTable = () => wrapper.findComponent(GlTableLite);
  const findSourceCell = () => wrapper.findByTestId('source-cell');
  const findSourceCells = () => wrapper.findAllByTestId('source-cell');
  const findInheritedRoleCell = () => wrapper.findAllByTestId('role-cell').at(1);
  const findOrganizationAccessLink = () =>
    wrapper.findComponentByTestId('edit-access-organization-access-link');
  const findGranter = () => wrapper.findByTestId('edit-access-granter');
  const findRoleSelect = () => wrapper.findComponent(RoleSelector);
  const findRoleFormGroup = () => wrapper.findComponent(GlFormGroup);
  const findSummaryCard = () => wrapper.findComponent(CrudComponent);
  const findSummary = () => wrapper.findComponent(RoleAccessSummary);
  const findComparison = () => wrapper.findComponent(RolePermissionComparison);
  const findWarning = () => wrapper.findComponentByTestId('own-role-warning');
  const findOrganizationRole = () => wrapper.findByTestId('edit-access-organization-role');
  const findErrors = () => wrapper.findComponentByTestId('edit-access-errors');
  const findErrorLines = () =>
    findErrors()
      .findAll('li')
      .wrappers.map((li) => li.text());

  const findCachedRoles = () =>
    mockApollo.defaultClient
      .readQuery({
        query: getRepositoryRoleAssignmentsQuery,
        variables: { resourceId: REPOSITORY_ID, first: 100 },
      })
      .artifactRegistryRoleAssignments.nodes.map((node) => node.role);

  const keepAssignmentsQueryWatched = () =>
    mockApollo.defaultClient
      .watchQuery({
        query: getRepositoryRoleAssignmentsQuery,
        variables: { resourceId: REPOSITORY_ID, first: 100 },
      })
      .subscribe(() => {});

  const createComponent = (props = {}, { provide = {} } = {}) => {
    mockApollo = createMockApollo([
      [grantRepositoryRoleMutation, grantHandler],
      [getRepositoryRoleAssignmentsQuery, assignmentsHandler],
    ]);

    keepAssignmentsQueryWatched();

    wrapper = shallowMountExtended(EditAccessModal, {
      apolloProvider: mockApollo,
      propsData: {
        visible: true,
        repositoryId: REPOSITORY_ID,
        repositoryName: 'payment-core',
        member,
        currentRole: 'ARTIFACT_MANAGER',
        ...props,
      },
      stubs: {
        GlModal: stubComponent(GlModal, { template: RENDER_ALL_SLOTS_TEMPLATE }),
        GlSprintf,
        GlTableLite: stubComponent(GlTableLite, {
          template: `<div>
            <div v-for="(item, index) in items" :key="index">
              <div data-testid="source-cell">
                <slot name="cell(source)" :item="item" :value="item.source"></slot>
              </div>
              <div data-testid="role-cell">
                <slot name="cell(role)" :item="item"></slot>
              </div>
            </div>
          </div>`,
        }),
        CrudComponent: stubComponent(CrudComponent, { template: '<div><slot></slot></div>' }),
      },
      provide,
      mocks: { $toast: mockToast },
    });
  };

  const selectRole = async (value) => {
    findRoleSelect().vm.$emit('input', { value });
    await nextTick();
  };

  const save = async () => {
    const event = { preventDefault: jest.fn() };
    findModal().vm.$emit('primary', event);
    await waitForPromises();

    return event;
  };

  beforeEach(() => {
    grantHandler = jest.fn().mockResolvedValue(mockGrantRoleResponse());
    assignmentsHandler = jest.fn().mockResolvedValue({
      data: { artifactRegistryRoleAssignments: mockRoleAssignmentsLastPage },
    });
    mockToast = { show: jest.fn() };
  });

  describe('the dialog', () => {
    beforeEach(async () => {
      createComponent({ returnFocus: '#member-actions-1-edit-901' });
      await waitForPromises();
    });

    it('is titled for the member, with Save and Cancel actions', () => {
      expect(findModal().props()).toMatchObject({
        visible: true,
        title: 'Edit access for Morgan Manager',
        size: 'md',
        actionCancel: { text: 'Cancel' },
      });
      expect(findModal().props('actionPrimary')).toMatchObject({
        text: 'Save',
        attributes: { variant: 'confirm', loading: false },
      });
    });

    it('stays open on an overlay click', () => {
      expect(findModal().attributes()).toHaveProperty('no-close-on-backdrop');
    });

    it('returns focus to the control it is given once it closes', () => {
      expect(findModal().vm.$attrs['return-focus']).toBe('#member-actions-1-edit-901');
    });

    it('has a Source and Role table with one Direct member row', () => {
      expect(
        findTable()
          .props('fields')
          .map(({ label }) => label),
      ).toEqual(['Source', 'Role']);
      expect(findTable().props('items')).toEqual([{ source: 'Direct member' }]);
    });

    it('offers the four roles, with the direct role selected', () => {
      expect(
        findRoleSelect()
          .props('roles')
          .formatted.map(({ text }) => text),
      ).toEqual(['Artifact Admin', 'Artifact Manager', 'Artifact Contributor', 'Artifact Viewer']);
      expect(findRoleSelect().props('value')).toMatchObject({ value: 'ARTIFACT_MANAGER' });
    });

    it('labels the role select', () => {
      expect(findRoleFormGroup().props()).toMatchObject({
        label: 'Role',
        labelFor: findRoleSelect().props('toggleId'),
        labelSrOnly: true,
      });
    });

    it('holds the permission summary in a card that starts collapsed', () => {
      expect(findSummaryCard().props()).toMatchObject({
        title: 'Permission summary',
        titleTag: 'h3',
        isCollapsible: true,
        collapsed: true,
      });
    });

    it('summarizes the selected role, under the title of the card', async () => {
      expect(findSummary().props()).toMatchObject({ role: 'ARTIFACT_MANAGER', hideTitle: true });

      await selectRole('ARTIFACT_VIEWER');

      expect(findSummary().props('role')).toBe('ARTIFACT_VIEWER');
    });

    it('shows no alert', () => {
      expect(findErrors().exists()).toBe(false);
      expect(findWarning().exists()).toBe(false);
    });

    it('relays that it has closed', () => {
      findModal().vm.$emit('hidden');

      expect(wrapper.emitted('hidden')).toHaveLength(1);
    });

    it('starts from the direct role again when it is reopened', async () => {
      await selectRole('ARTIFACT_VIEWER');
      await wrapper.setProps({ visible: false });
      await wrapper.setProps({ visible: true, currentRole: 'ARTIFACT_CONTRIBUTOR' });

      expect(findRoleSelect().props('value')).toMatchObject({ value: 'ARTIFACT_CONTRIBUTOR' });
    });
  });

  it('does not escape the member name, which renders as text', () => {
    createComponent({ member: { ...member, name: 'a&b' } });

    expect(findModal().props('title')).toBe('Edit access for a&b');
  });

  describe('the Direct member source', () => {
    it('names who granted the role, linked to their profile', () => {
      createComponent({ grantedBy });

      expect(findSourceCell().text().replace(/\s+/g, ' ')).toBe('Direct member by Avery Admin');
      expect(findGranter().text().replace(/\s+/g, ' ')).toBe('by Avery Admin');
      expect(findGranter().findComponent(GlLink).attributes('href')).toBe('/avery-admin');
      expect(findGranter().findComponent(GlLink).text()).toBe('Avery Admin');
    });

    it('names no one when who granted the role is unknown', () => {
      createComponent({ grantedBy: null });

      expect(findSourceCell().text()).toBe('Direct member');
      expect(findGranter().exists()).toBe(false);
    });
  });

  describe('the inherited row', () => {
    const organizationAccessPath = '/o/default/-/access/artifact-central';
    const ownRow = { isCurrentUser: true, inheritedRole: 'ARTIFACT_VIEWER' };

    it('is absent without an inherited role', () => {
      createComponent({ isCurrentUser: true });

      expect(findSourceCells()).toHaveLength(1);
    });

    it('names Organization access as the source and the inherited role as text', () => {
      createComponent(ownRow);

      expect(findSourceCells()).toHaveLength(2);
      expect(findSourceCells().at(1).text().replace(/\s+/g, ' ')).toBe(
        'Inherited from Organization access',
      );
      expect(findInheritedRoleCell().text()).toBe('Artifact Viewer');
    });

    it('keeps one role select, on the Direct member row', () => {
      createComponent(ownRow);

      expect(wrapper.findAllComponents(RoleSelector)).toHaveLength(1);
      expect(findInheritedRoleCell().findComponent(RoleSelector).exists()).toBe(false);
    });

    it('names who granted the direct role only on the Direct member row', () => {
      createComponent({ ...ownRow, grantedBy });

      expect(wrapper.findAllByTestId('edit-access-granter')).toHaveLength(1);
      expect(findSourceCells().at(0).text().replace(/\s+/g, ' ')).toBe(
        'Direct member by Avery Admin',
      );
    });

    it('renders no link when the viewer cannot open Organization access', () => {
      createComponent(ownRow);

      expect(findOrganizationAccessLink().exists()).toBe(false);
    });

    it('links to Organization access when the viewer can open it', () => {
      createComponent(ownRow, { provide: { organizationAccessPath } });

      expect(findOrganizationAccessLink().text()).toBe('Organization access');
      expect(findOrganizationAccessLink().attributes('href')).toBe(organizationAccessPath);
    });

    it('still renders no organization-level line', () => {
      createComponent(ownRow);

      expect(findOrganizationRole().exists()).toBe(false);
    });

    it('compares no permissions on the own row', () => {
      createComponent(ownRow);

      expect(findComparison().exists()).toBe(false);
      expect(findSummary().props('role')).toBe('ARTIFACT_MANAGER');
      expect(findSummaryCard().props('collapsed')).toBe(true);
    });
  });

  describe("another member's inherited role", () => {
    const otherRow = { inheritedRole: 'ARTIFACT_VIEWER', isInheritedRoleRead: true };

    beforeEach(() => {
      createComponent(otherRow);
    });

    it('shows the inherited row', () => {
      expect(findSourceCells()).toHaveLength(2);
      expect(findInheritedRoleCell().text()).toBe('Artifact Viewer');
    });

    it('compares the permissions of the selected role and the inherited role, in an open card', async () => {
      expect(findSummary().exists()).toBe(false);
      expect(findComparison().props()).toEqual({
        directRole: 'ARTIFACT_MANAGER',
        inheritedRole: 'ARTIFACT_VIEWER',
      });
      expect(findSummaryCard().props('collapsed')).toBe(false);

      await selectRole('ARTIFACT_ADMIN');

      expect(findComparison().props('directRole')).toBe('ARTIFACT_ADMIN');
    });

    it('renders no organization-level line', () => {
      expect(findOrganizationRole().exists()).toBe(false);
    });
  });

  describe('the organization-level line', () => {
    it("renders on another member's modal", () => {
      createComponent();

      expect(findOrganizationRole().text()).toBe(
        "This member may also have a role at the organization level. Changes made here won't affect that role.",
      );
    });

    it("never renders on the viewer's own row", () => {
      createComponent({ isCurrentUser: true });

      expect(findOrganizationRole().exists()).toBe(false);
    });

    it('hides for a member with no inherited role, once it was read', () => {
      createComponent({ isInheritedRoleRead: true });

      expect(findOrganizationRole().exists()).toBe(false);
      expect(findSourceCells()).toHaveLength(1);
      expect(findComparison().exists()).toBe(false);
    });
  });

  describe('the own-row warning', () => {
    it('warns when the direct role is Artifact Admin and the selected role is not', async () => {
      createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });

      expect(findWarning().exists()).toBe(false);

      await selectRole('ARTIFACT_MANAGER');

      expect(findWarning().props()).toMatchObject({ variant: 'warning', dismissible: false });
      expect(findWarning().text().replace(/\s+/g, ' ')).toBe(
        'Once saved, you will no longer be able to manage access for payment-core. Only another Artifact Admin can restore your access.',
      );
      expect(findWarning().find('strong').text()).toBe('payment-core');
    });

    it('clears once Artifact Admin is selected again', async () => {
      createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });

      await selectRole('ARTIFACT_MANAGER');
      await selectRole('ARTIFACT_ADMIN');

      expect(findWarning().exists()).toBe(false);
    });

    it('still warns when an inherited role keeps no Artifact Admin standing', async () => {
      createComponent({
        isCurrentUser: true,
        currentRole: 'ARTIFACT_ADMIN',
        inheritedRole: 'ARTIFACT_VIEWER',
      });

      await selectRole('ARTIFACT_MANAGER');

      expect(findWarning().exists()).toBe(true);
    });

    it.each`
      description                           | inheritedRole
      ${'an inherited Artifact Admin role'} | ${'ARTIFACT_ADMIN'}
      ${'organization ownership'}           | ${null}
    `(
      'shows no warning when $description keeps Artifact Admin standing',
      async ({ inheritedRole }) => {
        createComponent({
          isCurrentUser: true,
          currentRole: 'ARTIFACT_ADMIN',
          inheritedRole,
          remainsAdmin: true,
        });

        await selectRole('ARTIFACT_MANAGER');

        expect(findWarning().exists()).toBe(false);
      },
    );

    it('shows no warning when the direct role is another role', async () => {
      createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_MANAGER' });

      await selectRole('ARTIFACT_VIEWER');

      expect(findWarning().exists()).toBe(false);
    });

    it("shows no warning on another member's modal", async () => {
      createComponent({ currentRole: 'ARTIFACT_ADMIN' });

      await selectRole('ARTIFACT_VIEWER');

      expect(findWarning().exists()).toBe(false);
    });
  });

  describe('saving an unchanged role', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
      await save();
    });

    it('calls no grant and reads nothing from the network', () => {
      expect(grantHandler).not.toHaveBeenCalled();
      expect(assignmentsHandler).toHaveBeenCalledTimes(1);
    });

    it('reports no change and closes', () => {
      expect(mockToast.show).toHaveBeenCalledWith('No changes to access for Morgan Manager.');
      expect(wrapper.emitted('change')).toEqual([[false]]);
      expect(wrapper.emitted('own-role-changed')).toBeUndefined();
    });
  });

  it("calls no grant and keeps the side panel for an unchanged role on the viewer's own row", async () => {
    createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });
    await save();

    expect(grantHandler).not.toHaveBeenCalled();
    expect(mockToast.show).toHaveBeenCalledWith('No changes to access for Morgan Manager.');
    expect(wrapper.emitted('change')).toEqual([[false]]);
    expect(wrapper.emitted('own-role-changed')).toBeUndefined();
  });

  describe('saving a new role for another member', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
      await selectRole('ARTIFACT_VIEWER');
    });

    it('keeps the modal from closing itself on Save', async () => {
      const event = await save();

      expect(event.preventDefault).toHaveBeenCalled();
    });

    it('grants the new role to the member on the repository, once', async () => {
      await save();

      expect(grantHandler).toHaveBeenCalledTimes(1);
      expect(grantHandler).toHaveBeenCalledWith({
        input: {
          assigneeId: 'gid://gitlab/User/901',
          resourceId: '01937b2e-0000-7000-8000-000000000401',
          role: 'ARTIFACT_VIEWER',
        },
      });
    });

    it('shows Save as loading and stays open while the grant is in flight', async () => {
      grantHandler.mockReturnValue(new Promise(() => {}));

      await save();
      const hide = { preventDefault: jest.fn() };
      findModal().vm.$emit('hide', hide);

      expect(findModal().props('actionPrimary').attributes.loading).toBe(true);
      expect(hide.preventDefault).toHaveBeenCalled();
      expect(wrapper.emitted('change')).toBeUndefined();
    });

    it('locks the role select while the grant is in flight, and toasts the role it granted', async () => {
      let resolveGrant;
      grantHandler.mockReturnValue(
        new Promise((resolve) => {
          resolveGrant = resolve;
        }),
      );

      await save();

      expect(findRoleSelect().props('loading')).toBe(true);

      await selectRole('ARTIFACT_ADMIN');
      resolveGrant(mockGrantRoleResponse());
      await waitForPromises();

      expect(findRoleSelect().props('loading')).toBe(false);
      expect(mockToast.show).toHaveBeenCalledWith(
        'Morgan Manager is now Artifact Viewer for payment-core. Changes might not take effect right away.',
      );
    });

    it('toasts the new role, with the propagation notice, and closes', async () => {
      await save();

      expect(mockToast.show).toHaveBeenCalledWith(
        'Morgan Manager is now Artifact Viewer for payment-core. Changes might not take effect right away.',
      );
      expect(wrapper.emitted('change')).toEqual([[false]]);
      expect(wrapper.emitted('own-role-changed')).toBeUndefined();
    });

    it('sets the new role in the cached assignments, with no network read', async () => {
      await save();

      expect(findCachedRoles()).toEqual(['ARTIFACT_VIEWER']);
      expect(assignmentsHandler).toHaveBeenCalledTimes(1);
    });

    describe('when the grant returns payload errors', () => {
      beforeEach(async () => {
        grantHandler.mockResolvedValue(mockGrantRoleResponse(['Not allowed.']));
        await save();
      });

      it('shows the message in a modal alert', () => {
        expect(findErrors().props()).toMatchObject({ variant: 'danger', dismissible: false });
        expect(findErrors().text()).toBe('Not allowed.');
        expect(findErrorLines()).toEqual([]);
      });

      it('stays open, toasts nothing, and leaves the cached assignments alone', () => {
        expect(wrapper.emitted('change')).toBeUndefined();
        expect(mockToast.show).not.toHaveBeenCalled();
        expect(findCachedRoles()).toEqual(['ARTIFACT_MANAGER']);
        expect(assignmentsHandler).toHaveBeenCalledTimes(1);
        expect(findModal().props('actionPrimary').attributes.loading).toBe(false);
      });

      it('clears the alert on the next attempt', async () => {
        grantHandler.mockResolvedValue(mockGrantRoleResponse());

        await save();

        expect(findErrors().exists()).toBe(false);
      });

      it('clears the alert when it is reopened', async () => {
        await wrapper.setProps({ visible: false });
        await wrapper.setProps({ visible: true });

        expect(findErrors().exists()).toBe(false);
      });
    });

    it('lists several messages in the modal alert', async () => {
      grantHandler.mockResolvedValue(mockGrantRoleResponse(['Not allowed.', 'Try again later.']));

      await save();

      expect(findErrorLines()).toEqual(['Not allowed.', 'Try again later.']);
    });

    describe('when the grant fails', () => {
      beforeEach(async () => {
        grantHandler.mockRejectedValue(new Error('Network error'));
        await save();
      });

      it('shows a generic modal alert and stays open', () => {
        expect(findErrors().text()).toBe('Something went wrong. Please try again.');
        expect(wrapper.emitted('change')).toBeUndefined();
        expect(mockToast.show).not.toHaveBeenCalled();
      });

      it('reports the failure and reads nothing from the network', () => {
        expect(Sentry.captureException).toHaveBeenCalledWith(
          expect.objectContaining({ message: 'Network error' }),
        );
        expect(assignmentsHandler).toHaveBeenCalledTimes(1);
      });
    });
  });

  describe("saving a new role on the viewer's own row", () => {
    beforeEach(async () => {
      createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });
      await waitForPromises();
      await selectRole('ARTIFACT_MANAGER');
      await save();
    });

    it('grants the new role', () => {
      expect(grantHandler).toHaveBeenCalledWith({
        input: {
          assigneeId: 'gid://gitlab/User/901',
          resourceId: '01937b2e-0000-7000-8000-000000000401',
          role: 'ARTIFACT_MANAGER',
        },
      });
    });

    it('toasts the new role in the second person, with the propagation notice', () => {
      expect(mockToast.show).toHaveBeenCalledWith(
        'You are now Artifact Manager for payment-core. Changes might not take effect right away.',
      );
    });

    it('says the own role changed before it closes, and reads nothing from the network', () => {
      expect(wrapper.emitted('own-role-changed')).toHaveLength(1);
      expect(wrapper.emitted('change')).toEqual([[false]]);
      expect(assignmentsHandler).toHaveBeenCalledTimes(1);
    });
  });

  it("does not say the own role changed when the viewer's own grant returns payload errors", async () => {
    grantHandler.mockResolvedValue(mockGrantRoleResponse(['Not allowed.']));
    createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });
    await selectRole('ARTIFACT_MANAGER');
    await save();

    expect(wrapper.emitted('own-role-changed')).toBeUndefined();
    expect(wrapper.emitted('change')).toBeUndefined();
  });

  it("does not say the own role changed when the viewer's own grant fails", async () => {
    grantHandler.mockRejectedValue(new Error('Network error'));
    createComponent({ isCurrentUser: true, currentRole: 'ARTIFACT_ADMIN' });
    await selectRole('ARTIFACT_MANAGER');
    await save();

    expect(findErrors().text()).toBe('Something went wrong. Please try again.');
    expect(wrapper.emitted('own-role-changed')).toBeUndefined();
    expect(wrapper.emitted('change')).toBeUndefined();
  });
});
