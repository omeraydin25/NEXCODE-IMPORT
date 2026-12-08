import { visitUrlWithAlerts } from '@gitlab/frontend-utils';
import { GlDisclosureDropdown, GlDisclosureDropdownItem, GlDrawer, GlModal } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { RENDER_ALL_SLOTS_TEMPLATE, stubComponent } from 'helpers/stub_component';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import RoleSelector from '~/members/components/role_selector.vue';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import AccessSidePanel from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/access_side_panel.vue';
import AddMembersModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/add_members_modal.vue';
import DirectMembersCard from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/direct_members_card.vue';
import EditAccessModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/edit_access_modal.vue';
import RevokeAccessModal from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/revoke_access_modal.vue';
import { typePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import grantRepositoryRoleMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/grant_repository_role.mutation.graphql';
import revokeRepositoryRoleMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/revoke_repository_role.mutation.graphql';
import getRepositoryCurrentUserAccessQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_current_user_access.query.graphql';
import getRepositoryRoleAssignmentsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql';
import {
  ORGANIZATION_GID,
  REPOSITORY_ID,
  mockCurrentUserAccessResponse,
  mockGrantRoleResponse,
  mockInheritedRoleErrorResponse,
  mockRepositoryPermissions,
  mockRevokeRoleResponse,
  mockRoleAssignmentsErrorResponse,
  mockRoleAssignmentsLastPage,
  mockRoleAssignmentsTwoMembers,
} from '../../../mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');
jest.mock('@gitlab/frontend-utils', () => ({
  ...jest.requireActual('@gitlab/frontend-utils'),
  visitUrlWithAlerts: jest.fn(),
}));

Vue.use(VueApollo);

describe('ArtifactRegistryAccessSidePanel', () => {
  let wrapper;
  let mockApollo;
  let revokeHandler;
  let assignmentsHandler;
  let currentUserAccessHandler;
  let mockToast;
  const focusAfterRemoval = jest.fn();
  const reloadFromFirstPage = jest.fn();

  const findPanel = () => wrapper.findByTestId('access-side-panel');
  const findHeading = () => wrapper.findByTestId('access-heading');
  const findCloseButton = () => wrapper.findByTestId('panel-close-button');
  const findDirectCard = () => wrapper.findComponent(DirectMembersCard);
  const findOrganizationAccessNote = () => wrapper.findByTestId('organization-access-note');
  const findOrganizationAccessLink = () => wrapper.findByTestId('organization-access-link');
  const findAddMembersModal = () => wrapper.findComponent(AddMembersModal);
  const findEditAccessModal = () => wrapper.findComponent(EditAccessModal);
  const findRevokeAccessModal = () => wrapper.findAllComponents(RevokeAccessModal).at(0);
  const findLeaveModal = () => wrapper.findAllComponents(RevokeAccessModal).at(1);
  const findLeaveQuestion = () => wrapper.findByTestId('leave-repository-question');
  const findLeaveConsequence = () => wrapper.findByTestId('leave-repository-consequence');
  const findRemoveQuestion = () => wrapper.findByTestId('remove-member-question');
  const findRemoveOrganizationRole = () => wrapper.findByTestId('remove-member-organization-role');
  const findInheritedRolesAlert = () => wrapper.findComponentByTestId('inherited-roles-error');
  const findRemoveErrors = () => wrapper.findComponentByTestId('remove-member-errors');
  const findRemoveErrorLines = () =>
    findRemoveErrors()
      .findAll('li')
      .wrappers.map((li) => li.text());

  const permissions = mockRepositoryPermissions();
  const keepsAccess = { retainsAccess: true };
  const ownRow = (inheritedRole = null) => ({ inheritedRole });
  const unknownOwnRow = { inheritedRole: 'ARTIFACT_ADMIN', inheritedRoleError: 'unavailable' };
  const reportInheritedRoleError = (code) =>
    code && findDirectCard().vm.$emit('inherited-role-error', code);
  const listPath = '/o/default/-/artifact_central/repositories/';
  const resolveRoute = jest.fn().mockReturnValue({ href: listPath });

  const createComponent = ({ open = true, repositoryName = 'payment-core', provide = {} } = {}) => {
    mockApollo = createMockApollo([
      [revokeRepositoryRoleMutation, revokeHandler],
      [getRepositoryRoleAssignmentsQuery, assignmentsHandler],
      [getRepositoryCurrentUserAccessQuery, currentUserAccessHandler],
    ]);

    // Stands in for the stubbed Direct card's read, so a refetch has an active query to reach.
    mockApollo.defaultClient
      .watchQuery({
        query: getRepositoryRoleAssignmentsQuery,
        variables: { resourceId: REPOSITORY_ID, first: 100 },
      })
      .subscribe({ error: () => {} });

    wrapper = mountExtended(AccessSidePanel, {
      apolloProvider: mockApollo,
      propsData: { open, repositoryId: REPOSITORY_ID, repositoryName, permissions },
      provide: { organizationGid: ORGANIZATION_GID, ...provide },
      stubs: {
        AddMembersModal: true,
        EditAccessModal: true,
        RevokeAccessModal: stubComponent(RevokeAccessModal, {
          template: '<div><slot></slot></div>',
        }),
        DirectMembersCard: stubComponent(DirectMembersCard, {
          methods: { focusAfterRemoval, reloadFromFirstPage },
        }),
        MountingPortal: stubComponent(MountingPortal, { name: 'MountingPortal' }),
      },
      mocks: { $toast: mockToast, $router: { resolve: resolveRoute } },
      attachTo: document.body,
    });
  };

  beforeEach(() => {
    revokeHandler = jest.fn().mockResolvedValue(mockRevokeRoleResponse());
    assignmentsHandler = jest.fn().mockResolvedValue({
      data: { artifactRegistryRoleAssignments: mockRoleAssignmentsLastPage },
    });
    currentUserAccessHandler = jest.fn().mockResolvedValue(mockCurrentUserAccessResponse());
    mockToast = { show: jest.fn() };
    focusAfterRemoval.mockReturnValue(true);
  });

  const pressEscape = () =>
    document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true }));

  describe('when closed', () => {
    beforeEach(() => {
      createComponent({ open: false });
    });

    it('renders no panel', () => {
      expect(wrapper.findComponent(DynamicPanel).exists()).toBe(false);
    });

    it('ignores Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });
  });

  describe('when open', () => {
    beforeEach(() => {
      createComponent();
    });

    it('names the repository in its heading', () => {
      expect(findHeading().text()).toBe('Access for payment-core');
    });

    it('renders the heading at the level the panel reserves for its title', () => {
      expect(findHeading().element.tagName).toBe('H2');
    });

    it('is a region named by its heading', () => {
      expect(findPanel().attributes('role')).toBe('region');
      expect(findHeading().attributes('id')).toEqual(expect.any(String));
      expect(findPanel().attributes('aria-labelledby')).toBe(findHeading().attributes('id'));
    });

    it('does not escape the repository name, which renders as text', () => {
      createComponent({ repositoryName: 'a&b' });

      expect(findHeading().text()).toBe('Access for a&b');
    });

    it('emits close when its Close button is pressed', async () => {
      await findCloseButton().trigger('click');

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('emits close on Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('leaves other keys alone', () => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it('leaves Escape to an open modal', () => {
      document.body.classList.add('modal-open');

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      document.body.classList.remove('modal-open');
    });

    it.each(['input', 'textarea'])('leaves Escape to a focused %s', (tag) => {
      const field = document.createElement(tag);
      document.body.appendChild(field);
      field.focus();

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      field.remove();
    });

    it('leaves Escape to a focused rich text editor', () => {
      const editor = document.createElement('div');
      editor.setAttribute('contenteditable', 'true');
      document.body.appendChild(editor);
      editor.focus();

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      editor.remove();
    });

    it('leaves Escape to an open drawer', async () => {
      mountExtended(GlDrawer, { propsData: { open: true }, attachTo: document.body });
      await nextTick();

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it('closes on Escape while a closed dropdown toggle has focus', () => {
      const dropdown = mountExtended(GlDisclosureDropdown, {
        propsData: { toggleText: 'More actions', items: [{ text: 'Copy', action: jest.fn() }] },
        attachTo: document.body,
      });
      dropdown.find('button').element.focus();

      pressEscape();

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('still closes from its Close button while a drawer is open', async () => {
      mountExtended(GlDrawer, { propsData: { open: true }, attachTo: document.body });
      await nextTick();

      await findCloseButton().trigger('click');

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('hands the Direct card the repository and its verdicts', () => {
      expect(findDirectCard().props('repositoryId')).toBe(REPOSITORY_ID);
      expect(findDirectCard().props('permissions')).toBe(permissions);
    });

    describe('the Organization access note', () => {
      const organizationAccessPath = '/o/default/-/access/artifact-central';

      it('tells every viewer that Organization access roles also apply', () => {
        expect(findOrganizationAccessNote().text()).toBe(
          'Members with a role in Organization access also have access to this repository.',
        );
      });

      it('renders no link when the viewer cannot open Organization access', () => {
        expect(findOrganizationAccessLink().exists()).toBe(false);
      });

      it('links to Organization access when the viewer can open it', () => {
        createComponent({ provide: { organizationAccessPath } });

        expect(findOrganizationAccessLink().text()).toBe('Manage Organization access');
        expect(findOrganizationAccessLink().attributes('href')).toBe(organizationAccessPath);
      });
    });

    describe('the Add members modal', () => {
      const trigger = document.createElement('button');

      it('stays closed until the Direct card asks for it', () => {
        expect(findAddMembersModal().props()).toMatchObject({
          visible: false,
          repositoryId: REPOSITORY_ID,
          repositoryName: 'payment-core',
          returnFocus: null,
        });
      });

      describe('when the Direct card asks to add members', () => {
        beforeEach(async () => {
          findDirectCard().vm.$emit('add-members', { trigger });
          await nextTick();
        });

        it('opens', () => {
          expect(findAddMembersModal().props('visible')).toBe(true);
        });

        it('closes when the modal reports it was closed', async () => {
          findAddMembersModal().vm.$emit('change', false);
          await nextTick();

          expect(findAddMembersModal().props('visible')).toBe(false);
        });

        it('returns focus to the Add members button once the modal closes', () => {
          expect(findAddMembersModal().props('returnFocus')).toBe(trigger);
        });
      });
    });
  });

  describe('the current user access', () => {
    it('is not read while the panel is closed', async () => {
      createComponent({ open: false });
      await waitForPromises();

      expect(currentUserAccessHandler).not.toHaveBeenCalled();
    });

    it('is read for the repository once the panel opens', async () => {
      createComponent({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(currentUserAccessHandler).toHaveBeenCalledTimes(1);
      expect(currentUserAccessHandler).toHaveBeenCalledWith({
        organizationId: ORGANIZATION_GID,
        name: 'payment-core',
      });
    });

    it('is read again each time the panel opens', async () => {
      createComponent();
      await waitForPromises();
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(currentUserAccessHandler).toHaveBeenCalledTimes(2);
    });

    it('tells the Direct card the read is unknown while it is in flight', async () => {
      currentUserAccessHandler.mockReturnValue(new Promise(() => {}));
      createComponent();
      await nextTick();

      expect(findDirectCard().props('hasCurrentUserAccess')).toBe(false);
    });

    it('tells the Direct card once the read answers', async () => {
      createComponent();
      await waitForPromises();

      expect(findDirectCard().props('hasCurrentUserAccess')).toBe(true);
    });

    it('shows no inherited roles alert once the read answers', async () => {
      createComponent();
      await waitForPromises();

      expect(findInheritedRolesAlert().exists()).toBe(false);
    });

    describe('when the read fails', () => {
      beforeEach(async () => {
        currentUserAccessHandler.mockResolvedValue(mockRoleAssignmentsErrorResponse('unavailable'));
        createComponent();
        await waitForPromises();
      });

      it('tells the Direct card the read is unknown', () => {
        expect(findDirectCard().props('hasCurrentUserAccess')).toBe(false);
      });

      it('shows the inherited roles alert with a retry, and reports nothing', () => {
        expect(findInheritedRolesAlert().text()).toContain('Inherited roles could not be loaded.');
        expect(findInheritedRolesAlert().props('primaryButtonText')).toBe('Retry');
        expect(Sentry.captureException).not.toHaveBeenCalled();
      });

      it('shows the alert with no retry for a denied read', async () => {
        currentUserAccessHandler.mockResolvedValue(mockRoleAssignmentsErrorResponse('denied'));
        createComponent();
        await waitForPromises();

        expect(findInheritedRolesAlert().props('primaryButtonText')).toBe('');
      });

      it('reads the current user access again and reloads the rows on retry', async () => {
        currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(keepsAccess));
        findInheritedRolesAlert().vm.$emit('primary-action');
        await waitForPromises();

        expect(currentUserAccessHandler).toHaveBeenCalledTimes(2);
        expect(reloadFromFirstPage).toHaveBeenCalledTimes(1);
        expect(findInheritedRolesAlert().exists()).toBe(false);
        expect(findDirectCard().props('hasCurrentUserAccess')).toBe(true);
      });
    });

    it('tells the Direct card the read is unknown when the panel reopens while it is in flight', async () => {
      currentUserAccessHandler
        .mockResolvedValueOnce(mockCurrentUserAccessResponse(keepsAccess))
        .mockReturnValueOnce(new Promise(() => {}));
      createComponent();
      await waitForPromises();
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(findDirectCard().props('hasCurrentUserAccess')).toBe(false);
    });

    it('drops the answer of an earlier open when the read then fails', async () => {
      currentUserAccessHandler
        .mockResolvedValueOnce(mockCurrentUserAccessResponse(keepsAccess))
        .mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('unavailable'));
      createComponent();
      await waitForPromises();
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(findDirectCard().props('hasCurrentUserAccess')).toBe(false);
    });
  });

  describe('editing access', () => {
    const [{ assignee: member, role, grantedBy }] = mockRoleAssignmentsLastPage.nodes;
    const trigger = '#member-actions-1-edit-901';

    const askToEdit = async (isCurrentUser = false, rowAccess = ownRow()) => {
      const { inheritedRoleError, ...row } = rowAccess;
      reportInheritedRoleError(inheritedRoleError);
      findDirectCard().vm.$emit('edit-access', {
        member,
        role,
        grantedBy,
        isCurrentUser,
        ...row,
        trigger,
      });
      await nextTick();
    };

    const closeModal = async () => {
      findEditAccessModal().vm.$emit('change', false);
      findEditAccessModal().vm.$emit('hidden');
      await nextTick();
      await nextTick();
    };

    beforeEach(() => {
      createComponent();
    });

    it('keeps the modal closed until the Direct card asks for it', () => {
      expect(findEditAccessModal().props()).toMatchObject({
        visible: false,
        repositoryId: '01937b2e-0000-7000-8000-000000000401',
        repositoryName: 'payment-core',
        member: null,
        currentRole: null,
        grantedBy: null,
        returnFocus: null,
      });
    });

    it("opens the modal for the member, the direct role, and its granter, returning focus to the row's pencil", async () => {
      await askToEdit();

      expect(findEditAccessModal().props()).toMatchObject({
        visible: true,
        member: expect.objectContaining({ name: 'Morgan Manager' }),
        currentRole: 'ARTIFACT_MANAGER',
        grantedBy: expect.objectContaining({ name: 'Avery Admin' }),
        isCurrentUser: false,
        returnFocus: trigger,
      });
    });

    it("tells the modal when the row is the viewer's own", async () => {
      await askToEdit(true);

      expect(findEditAccessModal().props('isCurrentUser')).toBe(true);
    });

    describe('when the viewer keeps Artifact Admin standing', () => {
      beforeEach(async () => {
        currentUserAccessHandler.mockResolvedValue(
          mockCurrentUserAccessResponse({ retainsAccess: true, remainsAdmin: true }),
        );
        createComponent();
        await waitForPromises();
      });

      it("hands the viewer's own modal the inherited role of the own row and the Admin standing", async () => {
        await askToEdit(true, ownRow('ARTIFACT_ADMIN'));

        expect(findEditAccessModal().props()).toMatchObject({
          inheritedRole: 'ARTIFACT_ADMIN',
          remainsAdmin: true,
        });
      });

      it("hands the viewer's own modal no Admin standing while the own access is unknown", async () => {
        await askToEdit(true, unknownOwnRow);

        expect(findEditAccessModal().props()).toMatchObject({
          inheritedRole: null,
          remainsAdmin: false,
        });
      });
    });

    describe("for another member's row", () => {
      it.each`
        description                                       | canReadInheritedRoles | inheritedRole        | error            | shownRole            | read
        ${'a null inherited role the viewer can read'}    | ${true}               | ${null}              | ${null}          | ${null}              | ${true}
        ${'a null inherited role the viewer cannot read'} | ${false}              | ${null}              | ${null}          | ${null}              | ${false}
        ${'a non-null inherited role'}                    | ${false}              | ${'ARTIFACT_VIEWER'} | ${null}          | ${'ARTIFACT_VIEWER'} | ${true}
        ${'an inherited roles error'}                     | ${true}               | ${'ARTIFACT_VIEWER'} | ${'unavailable'} | ${null}              | ${false}
      `(
        'hands the modal the inherited role and whether it was read for $description',
        async ({ canReadInheritedRoles, inheritedRole, error, shownRole, read }) => {
          currentUserAccessHandler.mockResolvedValue(
            mockCurrentUserAccessResponse({ canReadInheritedRoles }),
          );
          createComponent();
          await waitForPromises();
          await askToEdit(false, { inheritedRole, inheritedRoleError: error });

          expect(findEditAccessModal().props()).toMatchObject({
            inheritedRole: shownRole,
            isInheritedRoleRead: read,
          });
        },
      );

      it('treats a null inherited role as unknown when the current user access fails', async () => {
        currentUserAccessHandler.mockResolvedValue(mockRoleAssignmentsErrorResponse('unavailable'));
        createComponent();
        await waitForPromises();
        await askToEdit(false, { inheritedRole: null });

        expect(findEditAccessModal().props('isInheritedRoleRead')).toBe(false);
      });
    });

    it('stays open once the modal closes', async () => {
      await askToEdit();
      await closeModal();

      expect(findEditAccessModal().props('visible')).toBe(false);
      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it("stays open when the viewer's own modal closes with no role change", async () => {
      await askToEdit(true);
      await closeModal();

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it("reports no own role change when another member's role changed", async () => {
      await askToEdit();
      await closeModal();

      expect(wrapper.emitted('own-role-changed')).toBeUndefined();
      expect(wrapper.emitted('close')).toBeUndefined();
    });

    describe('when the own role changed', () => {
      beforeEach(async () => {
        await askToEdit(true);
        findEditAccessModal().vm.$emit('own-role-changed');
      });

      it('closes on the tick after the modal has closed, so the kebab toggle takes focus last', async () => {
        findEditAccessModal().vm.$emit('change', false);

        expect(wrapper.emitted('close')).toBeUndefined();

        findEditAccessModal().vm.$emit('hidden');

        expect(wrapper.emitted('close')).toBeUndefined();

        await nextTick();

        expect(wrapper.emitted('close')).toHaveLength(1);
      });

      it('reports the own role change as it closes, so the page can re-read its permissions', async () => {
        await closeModal();

        expect(wrapper.emitted('own-role-changed')).toEqual([[]]);
        expect(wrapper.emitted('close')).toEqual([[]]);
      });

      it('stays open when a later modal closes', async () => {
        await closeModal();
        await askToEdit();
        await closeModal();

        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });
  });

  const createComponentWithDirectCard = async () => {
    mockApollo = createMockApollo(
      [
        [grantRepositoryRoleMutation, jest.fn().mockResolvedValue(mockGrantRoleResponse())],
        [getRepositoryRoleAssignmentsQuery, assignmentsHandler],
        [getRepositoryCurrentUserAccessQuery, currentUserAccessHandler],
      ],
      {},
      { typePolicies },
    );

    wrapper = mountExtended(AccessSidePanel, {
      apolloProvider: mockApollo,
      propsData: {
        open: true,
        repositoryId: REPOSITORY_ID,
        repositoryName: 'payment-core',
        permissions,
      },
      provide: { organizationGid: ORGANIZATION_GID },
      stubs: {
        AddMembersModal: true,
        MountingPortal: stubComponent(MountingPortal, { name: 'MountingPortal' }),
        GlModal: stubComponent(GlModal, { template: RENDER_ALL_SLOTS_TEMPLATE }),
      },
      mocks: { $toast: mockToast },
    });
    await waitForPromises();
  };

  describe('reopening Edit access after a save', () => {
    const findEditButton = () => wrapper.findByTestId('edit-access');
    const findRoleSelector = () => findEditAccessModal().findComponent(RoleSelector);

    const openEditAccess = async () => {
      findEditButton().trigger('click');
      await nextTick();
    };

    beforeEach(async () => {
      await createComponentWithDirectCard();

      await openEditAccess();
      findRoleSelector().vm.$emit('input', { value: 'ARTIFACT_VIEWER' });
      await nextTick();
      findEditAccessModal()
        .findComponent(GlModal)
        .vm.$emit('primary', { preventDefault: jest.fn() });
      await waitForPromises();
    });

    it('opens on the saved role rather than the one the member had before', async () => {
      await openEditAccess();

      expect(findEditAccessModal().props()).toMatchObject({
        visible: true,
        currentRole: 'ARTIFACT_VIEWER',
      });
      expect(findRoleSelector().props('value')).toMatchObject({ value: 'ARTIFACT_VIEWER' });
    });
  });

  describe("the viewer's own row", () => {
    const [ownAssignment] = mockRoleAssignmentsLastPage.nodes;
    const organizationOwner = { retainsAccess: true, remainsAdmin: true };

    const ownPage = (inheritedRole) => ({
      ...mockRoleAssignmentsLastPage,
      nodes: [{ ...ownAssignment, role: 'ARTIFACT_ADMIN', inheritedRole }],
    });

    const askToLeave = async () => {
      wrapper.findComponent(GlDisclosureDropdownItem).find('button').trigger('click');
      await nextTick();
    };

    const askToEdit = async () => {
      wrapper.findByTestId('edit-access').trigger('click');
      await nextTick();
    };

    beforeEach(() => {
      window.gon = { current_user_id: Number(getIdFromGraphQLId(ownAssignment.assignee.id)) };
    });

    describe('with an inherited role', () => {
      beforeEach(async () => {
        assignmentsHandler.mockResolvedValue({
          data: { artifactRegistryRoleAssignments: ownPage('ARTIFACT_VIEWER') },
        });
        currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(keepsAccess));
        await createComponentWithDirectCard();
      });

      it('names the inherited role of the row in the Leave modal', async () => {
        await askToLeave();

        expect(findLeaveConsequence().text()).toBe(
          "You'll still have access with your inherited Artifact Viewer role.",
        );
      });

      it('hands the inherited role of the row to the own Edit access modal', async () => {
        await askToEdit();

        expect(findEditAccessModal().props()).toMatchObject({
          isCurrentUser: true,
          inheritedRole: 'ARTIFACT_VIEWER',
          remainsAdmin: false,
        });
      });
    });

    describe('as an organization owner with no inherited role', () => {
      beforeEach(() => {
        currentUserAccessHandler.mockResolvedValue(
          mockCurrentUserAccessResponse(organizationOwner),
        );
      });

      it('says the viewer keeps access as an organization owner', async () => {
        assignmentsHandler.mockResolvedValue({
          data: { artifactRegistryRoleAssignments: ownPage(null) },
        });
        await createComponentWithDirectCard();
        await askToLeave();

        expect(findLeaveConsequence().text()).toBe(
          "You'll still have access as an organization owner.",
        );
      });

      describe('when the inherited roles cannot be read', () => {
        beforeEach(async () => {
          assignmentsHandler.mockResolvedValue(mockInheritedRoleErrorResponse(ownPage(null)));
          await createComponentWithDirectCard();
        });

        it('says access is lost', async () => {
          await askToLeave();

          expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");
        });

        it('hands the own Edit access modal no Admin standing', async () => {
          await askToEdit();

          expect(findEditAccessModal().props()).toMatchObject({
            inheritedRole: null,
            remainsAdmin: false,
          });
        });
      });
    });

    it('says access is lost while the current user access is unknown', async () => {
      assignmentsHandler.mockResolvedValue({
        data: { artifactRegistryRoleAssignments: ownPage('ARTIFACT_VIEWER') },
      });
      currentUserAccessHandler.mockResolvedValue(mockRoleAssignmentsErrorResponse('unavailable'));
      await createComponentWithDirectCard();
      await askToLeave();

      expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");
    });
  });

  describe('removing a member', () => {
    const [{ assignee: member }, { assignee: otherMember }] = mockRoleAssignmentsTwoMembers.nodes;
    const trigger = '#member-actions-1-901';

    const findCachedMemberIds = () =>
      mockApollo.defaultClient
        .readQuery({
          query: getRepositoryRoleAssignmentsQuery,
          variables: { resourceId: REPOSITORY_ID, first: 100 },
        })
        .artifactRegistryRoleAssignments.nodes.map(({ assignee }) => assignee.id);

    const confirm = async () => {
      findRevokeAccessModal().vm.$emit('confirm');
      await waitForPromises();
    };

    beforeEach(async () => {
      assignmentsHandler.mockResolvedValue({
        data: { artifactRegistryRoleAssignments: mockRoleAssignmentsTwoMembers },
      });
      createComponent();
      await waitForPromises();
    });

    it('keeps the modal closed until the Direct card asks for it', () => {
      expect(findRevokeAccessModal().props()).toMatchObject({
        visible: false,
        title: 'Remove member',
        actionText: 'Remove member',
        loading: false,
        returnFocus: null,
      });
    });

    describe('when the Direct card asks to remove a member', () => {
      beforeEach(async () => {
        findDirectCard().vm.$emit('remove-member', { member, index: 1, trigger });
        await nextTick();
      });

      it("opens the modal for the member, returning focus to the row's menu toggle", () => {
        expect(findRevokeAccessModal().props('visible')).toBe(true);
        expect(findRevokeAccessModal().props('returnFocus')).toBe(trigger);
      });

      it('asks to confirm, naming the member and the repository in bold', () => {
        expect(findRemoveQuestion().text()).toBe(
          'Are you sure you want to remove Morgan Manager from payment-core?',
        );
        expect(
          findRemoveQuestion()
            .findAll('strong')
            .wrappers.map((strong) => strong.text()),
        ).toEqual(['Morgan Manager', 'payment-core']);
      });

      it('says a role at the organization level is not affected', () => {
        expect(findRemoveOrganizationRole().text()).toBe(
          "This member may also have a role at the organization level. Removing them here won't affect that role.",
        );
      });

      it.each`
        description                                    | canReadInheritedRoles | inheritedRole        | error            | shown
        ${'a null inherited role the viewer can read'} | ${true}               | ${null}              | ${null}          | ${false}
        ${'a non-null inherited role'}                 | ${false}              | ${'ARTIFACT_VIEWER'} | ${null}          | ${false}
        ${'an inherited roles error'}                  | ${true}               | ${'ARTIFACT_VIEWER'} | ${'unavailable'} | ${true}
      `(
        'shows the organization-level line: $shown, for $description',
        async ({ canReadInheritedRoles, inheritedRole, error, shown }) => {
          currentUserAccessHandler.mockResolvedValue(
            mockCurrentUserAccessResponse({ canReadInheritedRoles }),
          );
          createComponent();
          await waitForPromises();
          reportInheritedRoleError(error);
          findDirectCard().vm.$emit('remove-member', { member, inheritedRole, index: 1, trigger });
          await nextTick();

          expect(findRemoveOrganizationRole().exists()).toBe(shown);
        },
      );

      it('does not revoke before the modal confirms', () => {
        expect(revokeHandler).not.toHaveBeenCalled();
      });

      it('leaves the list and focus alone when the modal is cancelled', async () => {
        findRevokeAccessModal().vm.$emit('change', false);
        findRevokeAccessModal().vm.$emit('hidden');
        await nextTick();

        expect(findRevokeAccessModal().props('visible')).toBe(false);
        expect(revokeHandler).not.toHaveBeenCalled();
        expect(focusAfterRemoval).not.toHaveBeenCalled();
      });

      it('shows the modal as loading while the revoke is in flight', async () => {
        revokeHandler.mockReturnValue(new Promise(() => {}));

        findRevokeAccessModal().vm.$emit('confirm');
        await nextTick();

        expect(findRevokeAccessModal().props()).toMatchObject({ visible: true, loading: true });
      });

      describe('when the modal confirms', () => {
        beforeEach(async () => {
          await confirm();
        });

        it('revokes the role of the member on the repository', () => {
          expect(revokeHandler).toHaveBeenCalledTimes(1);
          expect(revokeHandler).toHaveBeenCalledWith({
            input: {
              assigneeId: 'gid://gitlab/User/901',
              resourceId: '01937b2e-0000-7000-8000-000000000401',
            },
          });
        });

        it('toasts the removal, with the propagation notice', () => {
          expect(mockToast.show).toHaveBeenCalledWith(
            'Morgan Manager was removed from payment-core. Changes might not take effect right away.',
          );
        });

        it('refetches the assignments, closes the modal, and shows no alert', () => {
          expect(assignmentsHandler).toHaveBeenCalledTimes(2);
          expect(findRevokeAccessModal().props()).toMatchObject({ visible: false, loading: false });
          expect(findRemoveErrors().exists()).toBe(false);
        });

        it('falls back to the panel when the Direct card can take no focus', async () => {
          focusAfterRemoval.mockReturnValue(false);

          findRevokeAccessModal().vm.$emit('hidden');
          await nextTick();
          await nextTick();

          expect(document.activeElement).toBe(findPanel().element);
        });

        it('moves focus to the row in the removed position on the tick after the modal has closed', async () => {
          expect(focusAfterRemoval).not.toHaveBeenCalled();

          findRevokeAccessModal().vm.$emit('hidden');

          expect(focusAfterRemoval).not.toHaveBeenCalled();

          await nextTick();
          await nextTick();

          expect(focusAfterRemoval).toHaveBeenCalledTimes(1);
          expect(focusAfterRemoval).toHaveBeenCalledWith(1);
          expect(document.activeElement).not.toBe(findPanel().element);
        });

        it('leaves focus alone when the next modal is cancelled', async () => {
          findRevokeAccessModal().vm.$emit('hidden');
          await nextTick();
          await nextTick();

          findDirectCard().vm.$emit('remove-member', { member: otherMember, index: 0, trigger });
          await nextTick();
          findRevokeAccessModal().vm.$emit('change', false);
          findRevokeAccessModal().vm.$emit('hidden');
          await nextTick();
          await nextTick();

          expect(focusAfterRemoval).toHaveBeenCalledTimes(1);
        });
      });

      it('moves focus to the first position when the first row was removed', async () => {
        findDirectCard().vm.$emit('remove-member', { member, index: 0, trigger });
        await confirm();

        findRevokeAccessModal().vm.$emit('hidden');
        await nextTick();

        expect(focusAfterRemoval).toHaveBeenCalledTimes(1);
        expect(focusAfterRemoval).toHaveBeenCalledWith(0);
      });

      describe('while the refetch after the revoke is in flight', () => {
        beforeEach(async () => {
          assignmentsHandler.mockReturnValue(new Promise(() => {}));
          await confirm();
        });

        it('has already closed the modal and toasted', () => {
          expect(assignmentsHandler).toHaveBeenCalledTimes(2);
          expect(findRevokeAccessModal().props()).toMatchObject({ visible: false, loading: false });
          expect(mockToast.show).toHaveBeenCalledTimes(1);
        });

        it('has already dropped only the member from the cached assignments', () => {
          expect(findCachedMemberIds()).toEqual(['gid://gitlab/User/902']);
        });
      });

      describe('when the revoke returns payload errors', () => {
        beforeEach(async () => {
          revokeHandler.mockResolvedValue(mockRevokeRoleResponse(['Assignee not found.']));
          await confirm();
        });

        it('shows the message as plain text in a side panel alert that announces itself', () => {
          expect(findRemoveErrors().props('variant')).toBe('danger');
          expect(findRemoveErrors().attributes('role')).toBe('alert');
          expect(findRemoveErrors().text()).toBe('Assignee not found.');
          expect(findRemoveErrorLines()).toEqual([]);
        });

        it('keeps the member in the cached assignments', () => {
          expect(findCachedMemberIds()).toEqual(['gid://gitlab/User/901', 'gid://gitlab/User/902']);
        });

        it('refetches the assignments, closes the modal, and shows no toast', () => {
          expect(assignmentsHandler).toHaveBeenCalledTimes(2);
          expect(findRevokeAccessModal().props('visible')).toBe(false);
          expect(mockToast.show).not.toHaveBeenCalled();
        });

        it("leaves focus to return to the row's menu toggle", async () => {
          findRevokeAccessModal().vm.$emit('hidden');
          await nextTick();

          expect(focusAfterRemoval).not.toHaveBeenCalled();
        });

        it('clears the alert when it is dismissed', async () => {
          findRemoveErrors().vm.$emit('dismiss');
          await nextTick();

          expect(findRemoveErrors().exists()).toBe(false);
        });

        it('clears the alert when the panel is opened again', async () => {
          await wrapper.setProps({ open: false });
          await wrapper.setProps({ open: true });

          expect(findRemoveErrors().exists()).toBe(false);
        });

        it('clears the alert on the next attempt', async () => {
          revokeHandler.mockResolvedValue(mockRevokeRoleResponse());

          await confirm();

          expect(findRemoveErrors().exists()).toBe(false);
        });
      });

      it('lists several messages in the side panel alert', async () => {
        revokeHandler.mockResolvedValue(
          mockRevokeRoleResponse(['Assignee not found.', 'Try again later.']),
        );
        await confirm();

        expect(findRemoveErrorLines()).toEqual(['Assignee not found.', 'Try again later.']);
      });

      describe('when the revoke fails', () => {
        const error = new Error('Network error');

        beforeEach(async () => {
          revokeHandler.mockRejectedValue(error);
          await confirm();
        });

        it('shows a generic side panel alert, closes the modal, and shows no toast', () => {
          expect(findRemoveErrors().text()).toBe('Something went wrong. Please try again.');
          expect(findRevokeAccessModal().props('visible')).toBe(false);
          expect(mockToast.show).not.toHaveBeenCalled();
        });

        it('reports the failure', () => {
          expect(Sentry.captureException).toHaveBeenCalledWith(
            expect.objectContaining({ message: 'Network error' }),
          );
        });

        it('still refetches the assignments', () => {
          expect(assignmentsHandler).toHaveBeenCalledTimes(2);
        });
      });

      it('still reports the removal when the refetch after it fails', async () => {
        assignmentsHandler.mockResolvedValue(mockRoleAssignmentsErrorResponse('unavailable'));

        await confirm();

        expect(mockToast.show).toHaveBeenCalledTimes(1);
        expect(findRemoveErrors().exists()).toBe(false);
        expect(findRevokeAccessModal().props('visible')).toBe(false);
      });
    });
  });

  describe('leaving the repository', () => {
    const [{ assignee: viewer }] = mockRoleAssignmentsTwoMembers.nodes;
    const trigger = '#member-actions-1-901';

    const confirm = async () => {
      findLeaveModal().vm.$emit('confirm');
      await waitForPromises();
    };

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('keeps the modal closed until the Direct card asks for it', () => {
      expect(findLeaveModal().props()).toMatchObject({
        visible: false,
        title: 'Leave repository',
        actionText: 'Leave',
        loading: false,
        returnFocus: null,
        errors: [],
      });
    });

    describe('when the Direct card asks to leave', () => {
      beforeEach(async () => {
        findDirectCard().vm.$emit('leave-repository', { member: viewer, trigger });
        await nextTick();
      });

      it("opens only the leave modal, returning focus to the row's menu toggle", () => {
        expect(findLeaveModal().props()).toMatchObject({ visible: true, returnFocus: trigger });
        expect(findRevokeAccessModal().props('visible')).toBe(false);
      });

      it('asks to confirm, naming the repository in bold', () => {
        expect(findLeaveQuestion().text()).toBe('Are you sure you want to leave payment-core?');
        expect(findLeaveQuestion().find('strong').text()).toBe('payment-core');
      });

      it('says access is lost', () => {
        expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");
      });

      it('does not revoke before the modal confirms', () => {
        expect(revokeHandler).not.toHaveBeenCalled();
      });

      it('neither revokes nor leaves the page when the modal is cancelled', async () => {
        findLeaveModal().vm.$emit('change', false);
        await nextTick();

        expect(findLeaveModal().props('visible')).toBe(false);
        expect(revokeHandler).not.toHaveBeenCalled();
        expect(visitUrlWithAlerts).not.toHaveBeenCalled();
      });

      describe('when the modal confirms', () => {
        beforeEach(async () => {
          await confirm();
        });

        it("revokes the viewer's own role on the repository", () => {
          expect(revokeHandler).toHaveBeenCalledTimes(1);
          expect(revokeHandler).toHaveBeenCalledWith({
            input: { assigneeId: viewer.id, resourceId: REPOSITORY_ID },
          });
        });

        it('goes to the repositories list with an info alert', () => {
          expect(resolveRoute).toHaveBeenCalledWith({ name: 'repositories_list' });
          expect(visitUrlWithAlerts).toHaveBeenCalledTimes(1);
          expect(visitUrlWithAlerts).toHaveBeenCalledWith(listPath, [
            {
              id: 'artifact-registry-left-repository',
              message:
                'You left the "payment-core" repository. Changes might not take effect right away.',
              variant: 'info',
            },
          ]);
        });

        it('keeps the modal open and loading while the page is replaced, with no toast', () => {
          expect(findLeaveModal().props()).toMatchObject({
            visible: true,
            loading: true,
            errors: [],
          });
          expect(mockToast.show).not.toHaveBeenCalled();
        });
      });

      describe('when the revoke returns payload errors', () => {
        beforeEach(async () => {
          revokeHandler.mockResolvedValue(mockRevokeRoleResponse(['Assignee not found.']));
          await confirm();
        });

        it('keeps the modal open with the errors inside it, and stays on the page', () => {
          expect(findLeaveModal().props()).toMatchObject({
            visible: true,
            loading: false,
            errors: ['Assignee not found.'],
          });
          expect(visitUrlWithAlerts).not.toHaveBeenCalled();
        });

        it('shows no side panel alert', () => {
          expect(findRemoveErrors().exists()).toBe(false);
        });

        it('refetches the assignments', () => {
          expect(assignmentsHandler).toHaveBeenCalledTimes(2);
        });

        it('clears the errors on the next attempt', async () => {
          revokeHandler.mockReturnValue(new Promise(() => {}));

          findLeaveModal().vm.$emit('confirm');
          await nextTick();

          expect(findLeaveModal().props()).toMatchObject({ loading: true, errors: [] });
        });

        it('clears the errors when the modal is opened again', async () => {
          findLeaveModal().vm.$emit('change', false);
          findDirectCard().vm.$emit('leave-repository', { member: viewer, trigger });
          await nextTick();

          expect(findLeaveModal().props()).toMatchObject({ visible: true, errors: [] });
        });
      });

      describe('when the revoke fails', () => {
        beforeEach(async () => {
          revokeHandler.mockRejectedValue(new Error('Network error'));
          await confirm();
        });

        it('keeps the modal open with a generic error, and stays on the page', () => {
          expect(findLeaveModal().props()).toMatchObject({
            visible: true,
            loading: false,
            errors: ['Something went wrong. Please try again.'],
          });
          expect(visitUrlWithAlerts).not.toHaveBeenCalled();
        });

        it('reports the failure', () => {
          expect(Sentry.captureException).toHaveBeenCalledWith(
            expect.objectContaining({ message: 'Network error' }),
          );
        });
      });
    });

    describe('with the current user access read', () => {
      const organizationOwner = { retainsAccess: true, remainsAdmin: true };

      const askToLeave = async (ownAccess = ownRow()) => {
        const { inheritedRoleError, ...row } = ownAccess;
        createComponent();
        await waitForPromises();
        reportInheritedRoleError(inheritedRoleError);
        findDirectCard().vm.$emit('leave-repository', { member: viewer, trigger, ...row });
        await nextTick();
      };

      it.each`
        description                              | access               | inheritedRole        | line
        ${'an inherited role keeps access'}      | ${keepsAccess}       | ${'ARTIFACT_VIEWER'} | ${"You'll still have access with your inherited Artifact Viewer role."}
        ${'organization ownership keeps access'} | ${organizationOwner} | ${null}              | ${"You'll still have access as an organization owner."}
      `('says so when $description', async ({ access, inheritedRole, line }) => {
        currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(access));
        await askToLeave(ownRow(inheritedRole));

        expect(findLeaveConsequence().text()).toBe(line);
      });

      it('says access is lost when the viewer keeps none', async () => {
        await askToLeave();

        expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");
      });

      it('updates its line once the current user access answers', async () => {
        let answer;
        currentUserAccessHandler.mockReturnValue(
          new Promise((resolve) => {
            answer = resolve;
          }),
        );
        createComponent();
        await nextTick();
        findDirectCard().vm.$emit('leave-repository', {
          member: viewer,
          trigger,
          inheritedRole: 'ARTIFACT_VIEWER',
        });
        await nextTick();

        expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");

        answer(mockCurrentUserAccessResponse(keepsAccess));
        await waitForPromises();

        expect(findLeaveConsequence().text()).toBe(
          "You'll still have access with your inherited Artifact Viewer role.",
        );
      });

      describe('when the own access is unknown to the Direct card', () => {
        beforeEach(async () => {
          currentUserAccessHandler.mockResolvedValue(
            mockCurrentUserAccessResponse(organizationOwner),
          );
          await askToLeave(unknownOwnRow);
        });

        it('says access is lost', () => {
          expect(findLeaveConsequence().text()).toBe("You'll lose access to this repository.");
        });

        it('goes to the repositories list once the modal confirms', async () => {
          await confirm();

          expect(visitUrlWithAlerts).toHaveBeenCalledTimes(1);
          expect(mockToast.show).not.toHaveBeenCalled();
        });
      });

      describe.each`
        description                 | access               | inheritedRole
        ${'an inherited role'}      | ${keepsAccess}       | ${'ARTIFACT_VIEWER'}
        ${'organization ownership'} | ${organizationOwner} | ${null}
      `('when the modal confirms and $description keeps access', ({ access, inheritedRole }) => {
        beforeEach(async () => {
          currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(access));
          await askToLeave(ownRow(inheritedRole));
          await confirm();
        });

        it('stays on the page, toasts, and closes the modal', () => {
          expect(visitUrlWithAlerts).not.toHaveBeenCalled();
          expect(mockToast.show).toHaveBeenCalledTimes(1);
          expect(mockToast.show).toHaveBeenCalledWith(
            'You left the "payment-core" repository. Changes might not take effect right away.',
          );
          expect(findLeaveModal().props()).toMatchObject({ visible: false, loading: false });
        });

        it('closes on the tick after the modal has closed, so the kebab toggle takes focus last', async () => {
          expect(wrapper.emitted('close')).toBeUndefined();

          findLeaveModal().vm.$emit('hidden');

          expect(wrapper.emitted('close')).toBeUndefined();

          await nextTick();

          expect(wrapper.emitted('close')).toEqual([[]]);
        });

        it('reports the own role change as it closes, so the page can re-read its permissions', async () => {
          findLeaveModal().vm.$emit('hidden');
          await nextTick();

          expect(wrapper.emitted('own-role-changed')).toEqual([[]]);
        });
      });

      it('stays open when the modal is cancelled', async () => {
        currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(keepsAccess));
        await askToLeave(ownRow('ARTIFACT_VIEWER'));

        findLeaveModal().vm.$emit('change', false);
        findLeaveModal().vm.$emit('hidden');
        await nextTick();
        await nextTick();

        expect(revokeHandler).not.toHaveBeenCalled();
        expect(wrapper.emitted('own-role-changed')).toBeUndefined();
        expect(wrapper.emitted('close')).toBeUndefined();
      });

      it('keeps the modal open with the errors when the revoke returns payload errors', async () => {
        currentUserAccessHandler.mockResolvedValue(mockCurrentUserAccessResponse(keepsAccess));
        revokeHandler.mockResolvedValue(mockRevokeRoleResponse(['Assignee not found.']));
        await askToLeave(ownRow('ARTIFACT_VIEWER'));
        await confirm();

        expect(findLeaveModal().props()).toMatchObject({
          visible: true,
          loading: false,
          errors: ['Assignee not found.'],
        });
        expect(mockToast.show).not.toHaveBeenCalled();
      });
    });
  });

  describe('the inherited roles alert', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('shows once the Direct card reports an inherited roles error, with a retry', async () => {
      reportInheritedRoleError('unavailable');
      await nextTick();

      expect(findInheritedRolesAlert().text()).toContain('Inherited roles could not be loaded.');
      expect(findInheritedRolesAlert().props()).toMatchObject({
        variant: 'danger',
        dismissible: false,
        primaryButtonText: 'Retry',
      });
    });

    it('offers no retry for a denied code', async () => {
      reportInheritedRoleError('denied');
      await nextTick();

      expect(findInheritedRolesAlert().props('primaryButtonText')).toBe('');
    });

    it('reloads the rows from the first page and reads the current user access again on retry', async () => {
      reportInheritedRoleError('unavailable');
      await nextTick();
      findInheritedRolesAlert().vm.$emit('primary-action');
      await waitForPromises();

      expect(reloadFromFirstPage).toHaveBeenCalledTimes(1);
      expect(currentUserAccessHandler).toHaveBeenCalledTimes(2);
    });

    it('hides once the Direct card reads the inherited roles again', async () => {
      reportInheritedRoleError('unavailable');
      await nextTick();
      findDirectCard().vm.$emit('inherited-role-error', null);
      await nextTick();

      expect(findInheritedRolesAlert().exists()).toBe(false);
    });

    it('clears when the panel reopens', async () => {
      reportInheritedRoleError('unavailable');
      await wrapper.setProps({ open: false });
      await wrapper.setProps({ open: true });
      await waitForPromises();

      expect(findInheritedRolesAlert().exists()).toBe(false);
    });
  });

  describe('when it opens', () => {
    beforeEach(async () => {
      createComponent({ open: false });

      await wrapper.setProps({ open: true });
      await nextTick();
    });

    it('moves focus to the panel', () => {
      expect(document.activeElement).toBe(findPanel().element);
    });
  });
});
