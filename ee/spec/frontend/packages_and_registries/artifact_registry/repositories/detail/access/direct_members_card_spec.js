import {
  GlAlert,
  GlAvatarLabeled,
  GlBadge,
  GlButton,
  GlDisclosureDropdownItem,
  GlTableLite,
} from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import roleAssignmentsFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql.json';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import { typePolicies as artifactRegistryTypePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import getRepositoryRoleAssignmentsQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_repository_role_assignments.query.graphql';
import DirectMembersCard from 'ee/packages_and_registries/artifact_registry/repositories/detail/access/direct_members_card.vue';
import {
  REPOSITORY_ID,
  mockInheritedRoleErrorResponse,
  mockRepositoryPermissions,
  mockRoleAssignmentsErrorResponse,
  mockRoleAssignmentsLastPage,
} from '../../../mock_data';

Vue.use(VueApollo);

const firstPage = roleAssignmentsFixture.data.artifactRegistryRoleAssignments;
const [currentUserAssignment] = firstPage.nodes;

const pageResponse = (connection) => ({ data: { artifactRegistryRoleAssignments: connection } });

const withInheritedRoles = (inheritedRole, connection = firstPage) => ({
  ...connection,
  nodes: connection.nodes.map((node) => ({ ...node, inheritedRole })),
});

// What the server answers when the read that lists the rows fails.
const failedPageResponse = (code) => ({
  data: { artifactRegistryRoleAssignments: null },
  errors: [
    {
      message: 'The role assignment lookup could not be completed.',
      path: ['artifactRegistryRoleAssignments'],
      extensions: { code },
    },
  ],
});

describe('ArtifactRegistryDirectMembersCard', () => {
  let wrapper;
  let handler;

  const findCrud = () => wrapper.findComponent(CrudComponent);
  const findTable = () => wrapper.findComponent(GlTableLite);
  const findRows = () => findTable().findAll('tbody tr');
  const findMemberCell = (index) => findRows().at(index).findAll('td').at(0);
  const findRoleCell = (index) => findRows().at(index).findAll('td').at(1);
  const findRowActions = (index) =>
    findRows().at(index).findComponent('[data-testid="member-actions"]');
  const findRowActionsToggle = (index) => findRowActions(index).find('button');
  const findRowActionItems = (index) =>
    findRowActions(index)
      .findAllComponents(GlDisclosureDropdownItem)
      .wrappers.map((item) => item.text());
  const chooseRowAction = (index) =>
    findRowActions(index).findComponent(GlDisclosureDropdownItem).find('button').trigger('click');
  const findEditAccess = (index) =>
    findRows().at(index).findComponent('[data-testid="edit-access"]');
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findRetry = () => findAlert().findComponent(GlButton);
  const findLoadMore = () => wrapper.findComponentByTestId('load-more');
  const findCount = () => wrapper.findByTestId('crud-count');
  const findEmpty = () => wrapper.findByTestId('crud-empty');
  const findAddMembers = () => wrapper.findComponentByTestId('add-members');
  const findInheritedBadges = () => wrapper.findAllByTestId('inherited-badge');
  const findRoleCellText = (index) => {
    const cell = findRoleCell(index).element.cloneNode(true);
    cell.querySelectorAll('.gl-sr-only').forEach((node) => node.remove());

    return cell.textContent.replace(/\s+/g, ' ').trim();
  };
  const emittedInheritedRoleErrors = () => wrapper.emitted('inherited-role-error') ?? [];

  const createComponent = async ({
    wait = true,
    attachTo,
    permissions = mockRepositoryPermissions(),
    hasCurrentUserAccess = true,
  } = {}) => {
    wrapper = mountExtended(DirectMembersCard, {
      attachTo,
      propsData: { repositoryId: REPOSITORY_ID, permissions, hasCurrentUserAccess },
      apolloProvider: createMockApollo(
        [[getRepositoryRoleAssignmentsQuery, handler]],
        {},
        { typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies } },
      ),
    });

    if (wait) await waitForPromises();
  };

  const loadMore = async () => {
    findLoadMore().vm.$emit('click');
    await waitForPromises();
  };

  beforeEach(() => {
    window.gon = { current_user_id: Number(getIdFromGraphQLId(currentUserAssignment.assignee.id)) };
    handler = jest.fn().mockResolvedValue(pageResponse(firstPage));
  });

  it('is titled Direct members, one level below the panel heading', async () => {
    await createComponent();

    expect(findCrud().props()).toMatchObject({ title: 'Direct members', titleTag: 'h3' });
  });

  it('shows a skeleton while the first page loads', async () => {
    await createComponent({ wait: false });

    expect(findCrud().props('isLoading')).toBe(true);
    expect(findTable().exists()).toBe(false);
  });

  it('reads the first page of direct assignments on the repository', async () => {
    await createComponent();

    expect(handler).toHaveBeenCalledTimes(1);
    expect(handler).toHaveBeenCalledWith({ resourceId: REPOSITORY_ID, first: 100 });
  });

  describe('the Add members button', () => {
    it('sits in the card header, and shows while the first page loads', async () => {
      await createComponent({ wait: false });

      expect(wrapper.findByTestId('crud-actions').find('button').text()).toBe('Add members');
    });

    it('is disabled until the first page loads, so the modal knows who is already a member', async () => {
      await createComponent({ wait: false });

      expect(findAddMembers().props('disabled')).toBe(true);

      await waitForPromises();

      expect(findAddMembers().props('disabled')).toBe(false);
    });

    it('asks to add members, naming itself as the focus target', async () => {
      await createComponent();

      findAddMembers().vm.$emit('click');

      expect(wrapper.emitted('add-members')).toEqual([[{ trigger: findAddMembers().element }]]);
    });

    it('is disabled while the list is unavailable', async () => {
      handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('denied'));
      await createComponent();

      expect(findAddMembers().props('disabled')).toBe(true);
    });

    it('is absent when the create role assignment verdict denies', async () => {
      await createComponent({
        permissions: mockRepositoryPermissions({ createRoleAssignment: false }),
      });

      expect(findAddMembers().exists()).toBe(false);
      expect(findTable().exists()).toBe(true);
    });

    it('is absent before the verdicts have resolved', async () => {
      await createComponent({ permissions: null });

      expect(findAddMembers().exists()).toBe(false);
    });
  });

  describe('with assignments', () => {
    beforeEach(async () => {
      await createComponent();
    });

    it('has Member, Role, and Actions columns', () => {
      const headers = findTable().findAll('thead th');

      expect(headers.wrappers.map((th) => th.text())).toEqual(['Member', 'Role', 'Actions']);
    });

    it('lists each member with name, username, and role', () => {
      expect(findMemberCell(0).text()).toContain('Avery Admin');
      expect(findMemberCell(0).text()).toContain('@avery-admin');
      expect(findRoleCell(0).text()).toBe('Artifact Admin');
      expect(findMemberCell(1).text()).toContain('@vic-viewer');
      expect(findRoleCell(1).text()).toBe('Artifact Viewer');
    });

    it('links each member to their profile', () => {
      const avatar = findRows().at(1).findComponent(GlAvatarLabeled);

      expect(avatar.props()).toMatchObject({
        label: 'Vic Viewer',
        labelLink: '/vic-viewer',
        subLabel: '@vic-viewer',
      });
    });

    it("marks only the viewer's own row", () => {
      const badges = wrapper.findAllByTestId('current-user-badge');

      expect(badges).toHaveLength(1);
      expect(findRows().at(0).find('[data-testid="current-user-badge"]').text()).toBe("It's you");
    });

    it('hides an assignment whose assignee is unavailable', () => {
      expect(firstPage.nodes).toHaveLength(4);
      expect(findRows()).toHaveLength(3);
      expect(findTable().text()).not.toContain('Artifact Contributor');
    });

    it('renders a role the enum does not declare as a placeholder role', () => {
      expect(findMemberCell(2).text()).toContain('Oli Other');
      expect(findRoleCell(2).text()).toBe('Unavailable role');
    });

    it('counts the loaded rows, with a plus while more pages exist', () => {
      expect(findCount().text()).toBe('3+');
    });

    it('does not name who granted a role', () => {
      expect(firstPage.nodes[1].grantedBy.name).toBe('Avery Admin');
      expect(findRows().at(1).text()).not.toContain('Avery Admin');
    });

    it('renders no alert', () => {
      expect(findAlert().exists()).toBe(false);
    });
  });

  describe('the inherited roles', () => {
    const editAccessInheritedRole = (index) => {
      findEditAccess(index).vm.$emit('click');

      return wrapper.emitted('edit-access').at(-1)[0].inheritedRole;
    };

    it('reads from the own row and shows after the direct role, with an Inherited badge', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      expect(findRoleCellText(0)).toBe('Artifact Admin, Artifact Viewer Inherited');
      expect(findRoleCell(0).findComponent(GlBadge).props('variant')).toBe('neutral');
      expect(findRoleCell(0).findComponent(GlBadge).text()).toBe('Inherited');
    });

    it('keeps the Inherited badge on one line with the inherited role, not with the direct role', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      const inheritedRole = findRoleCell(0).find('[data-testid="inherited-role"]');

      expect(inheritedRole.classes()).toContain('sm:gl-whitespace-nowrap');
      expect(inheritedRole.findComponent(GlBadge).attributes('aria-hidden')).toBe('true');
      expect(inheritedRole.findComponent(GlBadge).exists()).toBe(true);
      expect(findRoleCell(0).find('[data-testid="direct-role"]').text()).toBe('Artifact Admin');
    });

    it('labels which role is direct and which is inherited for screen readers', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      expect(
        findRoleCell(0)
          .findAll('.gl-sr-only')
          .wrappers.map((node) => node.text()),
      ).toEqual(['Direct role:', 'Inherited role:']);
    });

    it('shows both roles when they are equal', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_ADMIN')));
      await createComponent();

      expect(findRoleCellText(0)).toBe('Artifact Admin, Artifact Admin Inherited');
    });

    it("shows other members' inherited roles after their direct roles, with an Inherited badge", async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_MANAGER')));
      await createComponent();

      expect(findInheritedBadges()).toHaveLength(3);
      expect(findRoleCellText(1)).toBe('Artifact Viewer, Artifact Manager Inherited');
      expect(findRoleCellText(2)).toBe('Unavailable role, Artifact Manager Inherited');
    });

    it('shows the direct role alone on another row whose inherited role is null', async () => {
      handler.mockResolvedValue(
        pageResponse({
          ...firstPage,
          nodes: firstPage.nodes.map((node, index) => ({
            ...node,
            inheritedRole: index === 1 ? 'ARTIFACT_MANAGER' : null,
          })),
        }),
      );
      await createComponent();

      expect(findInheritedBadges()).toHaveLength(1);
      expect(findRoleCell(0).text()).toBe('Artifact Admin');
      expect(findRoleCellText(1)).toBe('Artifact Viewer, Artifact Manager Inherited');
    });

    it('shows the direct role alone when the viewer has no inherited role', async () => {
      await createComponent();

      expect(findInheritedBadges()).toHaveLength(0);
      expect(findRoleCell(0).text()).toBe('Artifact Admin');
      expect(editAccessInheritedRole(0)).toBe(null);
      expect(emittedInheritedRoleErrors()).toEqual([]);
    });

    it('still hides the pencil on an own row with an unavailable role', async () => {
      window.gon = { current_user_id: Number(getIdFromGraphQLId(firstPage.nodes[3].assignee.id)) };
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      expect(findRoleCellText(2)).toBe('Unavailable role, Artifact Viewer Inherited');
      expect(findEditAccess(2).exists()).toBe(false);
    });

    it('names the inherited role of the row when asked to edit the own access', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      expect(editAccessInheritedRole(0)).toBe('ARTIFACT_VIEWER');
    });

    it("names the inherited role of the row when asked to edit another member's access", async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent();

      expect(editAccessInheritedRole(1)).toBe('ARTIFACT_VIEWER');
    });

    it('shows the direct role alone on the own row while the current user access is unknown', async () => {
      handler.mockResolvedValue(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));
      await createComponent({ hasCurrentUserAccess: false });

      expect(findRoleCell(0).text()).toBe('Artifact Admin');
      expect(findRoleCellText(1)).toBe('Artifact Viewer, Artifact Viewer Inherited');
    });

    describe('when only the inherited roles cannot be read', () => {
      beforeEach(async () => {
        handler.mockResolvedValueOnce(mockInheritedRoleErrorResponse(firstPage));
        await createComponent();
      });

      it('keeps the rows, with no alert', () => {
        expect(findRows()).toHaveLength(3);
        expect(findCount().text()).toBe('3+');
        expect(findAlert().exists()).toBe(false);
        expect(findAddMembers().props('disabled')).toBe(false);
      });

      it('shows the direct role alone on every row', () => {
        expect(findInheritedBadges()).toHaveLength(0);
        expect(findRoleCell(0).text()).toBe('Artifact Admin');
      });

      it('reports the code of the inherited roles error, once', () => {
        expect(emittedInheritedRoleErrors()).toEqual([['unavailable']]);
      });

      it('stays unknown when the cache redelivers the rows', async () => {
        wrapper.vm.$apollo.getClient().cache.modify({
          fields: {
            artifactRegistryRoleAssignments: (connection) => ({
              ...connection,
              nodes: connection.nodes.slice(0, 2),
            }),
          },
        });
        jest.runOnlyPendingTimers();
        await waitForPromises();

        expect(findRows()).toHaveLength(2);
        expect(findAlert().exists()).toBe(false);
        expect(emittedInheritedRoleErrors()).toEqual([['unavailable']]);
      });

      it('stays unknown after a Load more that reads them', async () => {
        handler.mockResolvedValueOnce(pageResponse(mockRoleAssignmentsLastPage));
        await loadMore();

        expect(findRows()).toHaveLength(4);
        expect(emittedInheritedRoleErrors()).toEqual([['unavailable']]);
      });

      it('knows the own access again once a refetch reads them', async () => {
        handler.mockResolvedValueOnce(pageResponse(withInheritedRoles('ARTIFACT_VIEWER')));

        await wrapper.vm.$apollo
          .getClient()
          .refetchQueries({ include: [getRepositoryRoleAssignmentsQuery] });
        await waitForPromises();

        expect(findInheritedBadges()).toHaveLength(3);
        expect(emittedInheritedRoleErrors()).toEqual([['unavailable'], [null]]);
      });
    });

    it('shows the card error when the rows fail along with the inherited roles', async () => {
      handler.mockResolvedValueOnce({
        data: { artifactRegistryRoleAssignments: null },
        errors: [
          ...mockInheritedRoleErrorResponse(firstPage).errors,
          ...failedPageResponse('denied').errors,
        ],
      });
      await createComponent();

      expect(findAlert().text()).toBe(
        "You don't have permission to view access for this repository.",
      );
      expect(findTable().exists()).toBe(false);
    });
  });

  describe('the row actions', () => {
    describe('when the viewer can remove members', () => {
      beforeEach(async () => {
        await createComponent({ attachTo: document.body });
      });

      it('renders a menu named for the member on every row, and none for an unavailable assignee', () => {
        expect(firstPage.nodes).toHaveLength(4);
        expect(wrapper.findAllByTestId('member-actions')).toHaveLength(3);
        expect(findRowActions(0).props('toggleText')).toBe('More actions for Avery Admin');
        expect(findRowActions(1).props()).toMatchObject({
          toggleText: 'More actions for Vic Viewer',
          textSrOnly: true,
        });
        expect(findRowActions(2).props('toggleText')).toBe('More actions for Oli Other');
      });

      it("holds Leave repository, and no Remove member, on the viewer's own row", () => {
        expect(findRowActionItems(0)).toEqual(['Leave repository']);
      });

      it("asks to leave, naming the viewer's row toggle as the focus target", async () => {
        await chooseRowAction(0);

        expect(wrapper.emitted('remove-member')).toBeUndefined();
        expect(wrapper.emitted('leave-repository')).toEqual([
          [
            {
              member: expect.objectContaining({ username: 'avery-admin' }),
              inheritedRole: null,
              trigger: `#${findRowActionsToggle(0).attributes('id')}`,
            },
          ],
        ]);
      });

      it("holds Remove member on another member's row", () => {
        expect(findRowActionItems(1)).toEqual(['Remove member']);
      });

      it('holds Remove member on a row with an unavailable role', () => {
        expect(findRowActionItems(2)).toEqual(['Remove member']);
      });

      it('asks to remove the member, naming the row and its toggle as the focus target', async () => {
        await chooseRowAction(1);

        expect(findRowActionsToggle(1).attributes('id')).toMatch(/^member-actions-\d+-\d+$/);

        expect(wrapper.emitted('leave-repository')).toBeUndefined();
        expect(wrapper.emitted('remove-member')).toEqual([
          [
            {
              member: expect.objectContaining({ username: 'vic-viewer' }),
              inheritedRole: null,
              index: 1,
              trigger: `#${findRowActionsToggle(1).attributes('id')}`,
            },
          ],
        ]);
      });

      describe('after a removal', () => {
        it('focuses the actions of the row now in the removed position', () => {
          expect(wrapper.vm.focusAfterRemoval(1)).toBe(true);
          expect(document.activeElement).toBe(findRowActionsToggle(1).element);
        });

        it('focuses the actions of the last row when the removed row was last', () => {
          expect(wrapper.vm.focusAfterRemoval(3)).toBe(true);
          expect(document.activeElement).toBe(findRowActionsToggle(2).element);
        });

        it("focuses the viewer's own actions when their row is now in the removed position", () => {
          expect(wrapper.vm.focusAfterRemoval(0)).toBe(true);
          expect(document.activeElement).toBe(findRowActionsToggle(0).element);
        });
      });
    });

    describe('when the list is empty after a removal', () => {
      const emptyPage = { ...firstPage, nodes: [] };

      it('focuses Add members', async () => {
        handler.mockResolvedValue(pageResponse(emptyPage));
        await createComponent({ attachTo: document.body });

        expect(wrapper.vm.focusAfterRemoval(0)).toBe(true);
        expect(document.activeElement).toBe(findAddMembers().element);
      });

      it('takes no focus when Add members is absent', async () => {
        handler.mockResolvedValue(pageResponse(emptyPage));
        await createComponent({
          attachTo: document.body,
          permissions: mockRepositoryPermissions({ createRoleAssignment: false }),
        });

        expect(wrapper.vm.focusAfterRemoval(0)).toBe(false);
        expect(document.activeElement).toBe(document.body);
      });

      it('takes no focus when Add members is disabled', async () => {
        handler.mockResolvedValue(mockRoleAssignmentsErrorResponse('unavailable'));
        await createComponent({ attachTo: document.body });

        expect(wrapper.vm.focusAfterRemoval(0)).toBe(false);
        expect(document.activeElement).toBe(document.body);
      });
    });

    describe('when the viewer can edit access', () => {
      beforeEach(async () => {
        await createComponent();
      });

      it("renders a pencil named for the member, on the viewer's own row too", () => {
        expect(findEditAccess(0).attributes('aria-label')).toBe('Edit access for Avery Admin');
        expect(findEditAccess(0).props()).toMatchObject({ icon: 'pencil', category: 'tertiary' });
        expect(findEditAccess(1).attributes('aria-label')).toBe('Edit access for Vic Viewer');
      });

      it('renders no pencil on a row with an unavailable role', () => {
        expect(findEditAccess(2).exists()).toBe(false);
      });

      it('renders a pencil only for an assignment with an assignee', () => {
        expect(wrapper.findAllByTestId('edit-access')).toHaveLength(2);
      });

      it('asks to edit the access of the member, naming the role and the pencil as the focus target', () => {
        findEditAccess(1).vm.$emit('click');

        expect(findEditAccess(1).attributes('id')).toMatch(/^member-actions-\d+-edit-\d+$/);
        expect(findEditAccess(1).attributes('id')).not.toBe(findEditAccess(0).attributes('id'));
        expect(wrapper.emitted('edit-access')).toEqual([
          [
            {
              member: expect.objectContaining({ username: 'vic-viewer' }),
              role: 'ARTIFACT_VIEWER',
              grantedBy: expect.objectContaining({ name: 'Avery Admin', webPath: '/avery-admin' }),
              isCurrentUser: false,
              inheritedRole: null,
              trigger: `#${findEditAccess(1).attributes('id')}`,
            },
          ],
        ]);
      });

      it("says so when the row is the viewer's own", () => {
        findEditAccess(0).vm.$emit('click');

        expect(wrapper.emitted('edit-access')[0][0]).toMatchObject({
          member: expect.objectContaining({ username: 'avery-admin' }),
          role: 'ARTIFACT_ADMIN',
          grantedBy: null,
          isCurrentUser: true,
        });
      });
    });

    describe('when the delete role assignment verdict denies', () => {
      beforeEach(async () => {
        await createComponent({
          permissions: mockRepositoryPermissions({ deleteRoleAssignment: false }),
        });
      });

      it('renders no menu on any row', () => {
        expect(wrapper.findByTestId('member-actions').exists()).toBe(false);
      });

      it('keeps the pencils and the Actions column', () => {
        const headers = findTable().findAll('thead th');

        expect(wrapper.findAllByTestId('edit-access')).toHaveLength(2);
        expect(headers.wrappers.map((th) => th.text())).toEqual(['Member', 'Role', 'Actions']);
      });
    });

    describe('when the update role assignment verdict denies', () => {
      beforeEach(async () => {
        await createComponent({
          permissions: mockRepositoryPermissions({ updateRoleAssignment: false }),
        });
      });

      it('renders no pencil on any row, and keeps the menus', () => {
        expect(wrapper.findByTestId('edit-access').exists()).toBe(false);
        expect(findRowActions(1).exists()).toBe(true);
      });
    });

    describe('when both verdicts deny', () => {
      beforeEach(async () => {
        await createComponent({
          permissions: mockRepositoryPermissions({
            updateRoleAssignment: false,
            deleteRoleAssignment: false,
          }),
        });
      });

      it('has no Actions column', () => {
        const headers = findTable().findAll('thead th');

        expect(headers.wrappers.map((th) => th.text())).toEqual(['Member', 'Role']);
      });
    });

    describe('when the only row is your own', () => {
      beforeEach(() => {
        handler.mockResolvedValue(pageResponse({ ...firstPage, nodes: [currentUserAssignment] }));
      });

      it('has the pencil and Leave repository in the Actions column', async () => {
        await createComponent();
        const headers = findTable().findAll('thead th');

        expect(headers.wrappers.map((th) => th.text())).toEqual(['Member', 'Role', 'Actions']);
        expect(findEditAccess(0).exists()).toBe(true);
        expect(findRowActionItems(0)).toEqual(['Leave repository']);
      });

      it('keeps the Actions column for Leave repository when the update role assignment verdict denies', async () => {
        await createComponent({
          permissions: mockRepositoryPermissions({ updateRoleAssignment: false }),
        });
        const headers = findTable().findAll('thead th');

        expect(headers.wrappers.map((th) => th.text())).toEqual(['Member', 'Role', 'Actions']);
        expect(findEditAccess(0).exists()).toBe(false);
        expect(findRowActionItems(0)).toEqual(['Leave repository']);
      });
    });
  });

  describe('Load more', () => {
    beforeEach(async () => {
      handler.mockResolvedValueOnce(pageResponse(firstPage));
      await createComponent();
    });

    it('requests the next page with the previous end cursor', async () => {
      handler.mockResolvedValueOnce(pageResponse(mockRoleAssignmentsLastPage));

      await loadMore();

      expect(handler).toHaveBeenLastCalledWith({
        resourceId: REPOSITORY_ID,
        first: 100,
        after: firstPage.pageInfo.endCursor,
      });
    });

    it('appends the next page and drops the plus on the last page', async () => {
      handler.mockResolvedValueOnce(pageResponse(mockRoleAssignmentsLastPage));

      await loadMore();

      expect(findRows()).toHaveLength(4);
      expect(findMemberCell(3).text()).toContain('Morgan Manager');
      expect(findRoleCell(3).text()).toBe('Artifact Manager');
      expect(findCount().text()).toBe('4');
      expect(findLoadMore().exists()).toBe(false);
    });

    describe('when it is denied', () => {
      beforeEach(async () => {
        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('denied'));
        await loadMore();
      });

      it('shows the denied alert with no retry', () => {
        expect(findAlert().text()).toBe(
          "You don't have permission to view access for this repository.",
        );
        expect(findRetry().exists()).toBe(false);
      });

      it('keeps the loaded rows and removes Load more', () => {
        expect(findRows()).toHaveLength(3);
        expect(findLoadMore().exists()).toBe(false);
      });
    });

    describe.each(['unavailable', 'unknown', undefined])('when it fails with code %s', (code) => {
      beforeEach(async () => {
        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse(code));
        await loadMore();
      });

      it('shows the failure alert with no retry, leaving Load more to try again', () => {
        expect(findAlert().text()).toBe('Direct members could not be loaded.');
        expect(findRetry().exists()).toBe(false);
        expect(findLoadMore().exists()).toBe(true);
      });

      it('keeps the loaded rows', () => {
        expect(findRows()).toHaveLength(3);
      });

      it('keeps Add members enabled for the loaded rows', () => {
        expect(findAddMembers().props('disabled')).toBe(false);
      });

      it('clears the alert once Load more succeeds', async () => {
        handler.mockResolvedValueOnce(pageResponse(mockRoleAssignmentsLastPage));

        await loadMore();

        expect(findAlert().exists()).toBe(false);
        expect(findRows()).toHaveLength(4);
      });
    });

    describe('when only the inherited roles of the next page cannot be read', () => {
      beforeEach(async () => {
        handler.mockResolvedValueOnce(mockInheritedRoleErrorResponse(mockRoleAssignmentsLastPage));
        await loadMore();
      });

      it('keeps the loaded rows and appends the new ones, with no alert', () => {
        expect(findRows()).toHaveLength(4);
        expect(findMemberCell(3).text()).toContain('Morgan Manager');
        expect(findRoleCell(3).text()).toBe('Artifact Manager');
        expect(findCount().text()).toBe('4');
        expect(findAlert().exists()).toBe(false);
      });

      it('reports the code of the inherited roles error', () => {
        expect(emittedInheritedRoleErrors()).toEqual([['unavailable']]);
      });

      it('clears the inherited roles error once the side panel reloads the rows', async () => {
        handler.mockResolvedValueOnce(pageResponse(firstPage));
        wrapper.vm.reloadFromFirstPage();
        await waitForPromises();

        expect(emittedInheritedRoleErrors()).toEqual([['unavailable'], [null]]);
      });
    });

    describe('when the server answers a failed page with null rows', () => {
      it('keeps the loaded rows and shows the alert by code', async () => {
        handler.mockResolvedValueOnce(failedPageResponse('denied'));
        await loadMore();

        expect(findAlert().text()).toBe(
          "You don't have permission to view access for this repository.",
        );
        expect(findRows()).toHaveLength(3);
      });

      it('reloads from the first page when the cursor no longer matches', async () => {
        handler.mockResolvedValueOnce(failedPageResponse('invalid_request'));
        handler.mockResolvedValueOnce(pageResponse(firstPage));
        await loadMore();

        expect(handler).toHaveBeenLastCalledWith({ resourceId: REPOSITORY_ID, first: 100 });
        expect(findRows()).toHaveLength(3);
        expect(findAlert().exists()).toBe(false);
      });
    });

    describe('when the cursor no longer matches', () => {
      const reloadedPage = { ...firstPage, nodes: firstPage.nodes.slice(0, 2) };

      beforeEach(() => {
        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('invalid_request'));
      });

      it('discards the loaded rows and reloads from the first page', async () => {
        handler.mockResolvedValueOnce(pageResponse(reloadedPage));

        await loadMore();

        expect(handler).toHaveBeenLastCalledWith({ resourceId: REPOSITORY_ID, first: 100 });
        expect(findRows()).toHaveLength(2);
        expect(findAlert().exists()).toBe(false);
      });

      it('shows the alert with retry when the reload fails', async () => {
        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('unavailable'));

        await loadMore();

        expect(findAlert().text()).toContain('Direct members could not be loaded.');
        expect(findRetry().text()).toBe('Retry');
        expect(findTable().exists()).toBe(false);
      });

      it('reloads only once, then shows the alert with retry', async () => {
        handler.mockResolvedValueOnce(pageResponse(firstPage));
        await loadMore();

        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('invalid_request'));
        await loadMore();

        expect(handler).toHaveBeenCalledTimes(4);
        expect(findAlert().text()).toContain('Direct members could not be loaded.');
        expect(findRetry().text()).toBe('Retry');
        expect(findRows()).toHaveLength(3);
      });

      it('reloads again for a later stale cursor once a Retry succeeds in between', async () => {
        handler.mockResolvedValueOnce(pageResponse(firstPage));
        await loadMore();

        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('invalid_request'));
        await loadMore();

        handler.mockResolvedValueOnce(pageResponse(firstPage));
        findRetry().vm.$emit('click');
        await waitForPromises();

        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('invalid_request'));
        handler.mockResolvedValueOnce(pageResponse(reloadedPage));
        await loadMore();

        expect(handler).toHaveBeenCalledTimes(7);
        expect(handler).toHaveBeenLastCalledWith({ resourceId: REPOSITORY_ID, first: 100 });
        expect(findRows()).toHaveLength(2);
        expect(findAlert().exists()).toBe(false);
      });

      it('reloads again for a later stale cursor once a Load more succeeds in between', async () => {
        const nextPage = {
          ...mockRoleAssignmentsLastPage,
          pageInfo: { ...firstPage.pageInfo, endCursor: 'page-3' },
        };

        handler.mockResolvedValueOnce(pageResponse(firstPage));
        await loadMore();

        handler.mockResolvedValueOnce(pageResponse(nextPage));
        await loadMore();

        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('invalid_request'));
        handler.mockResolvedValueOnce(pageResponse(reloadedPage));
        await loadMore();

        expect(handler).toHaveBeenCalledTimes(6);
        expect(handler).toHaveBeenLastCalledWith({ resourceId: REPOSITORY_ID, first: 100 });
        expect(findRows()).toHaveLength(2);
        expect(findAlert().exists()).toBe(false);
      });
    });
  });

  describe('with no assignments', () => {
    beforeEach(async () => {
      handler.mockResolvedValue(
        pageResponse({
          ...firstPage,
          nodes: [],
          pageInfo: { ...firstPage.pageInfo, hasNextPage: false, endCursor: null },
        }),
      );
      await createComponent();
    });

    it('says the repository has no direct members', () => {
      expect(findEmpty().text()).toBe('There are no direct members for this repository.');
      expect(findTable().exists()).toBe(false);
    });

    it('counts zero', () => {
      expect(findCount().text()).toBe('0');
    });

    it('offers no Load more', () => {
      expect(findLoadMore().exists()).toBe(false);
    });
  });

  describe('when the first page is denied', () => {
    beforeEach(async () => {
      handler.mockResolvedValue(mockRoleAssignmentsErrorResponse('denied'));
      await createComponent();
    });

    it('shows the denied alert with no retry', () => {
      expect(findAlert().text()).toBe(
        "You don't have permission to view access for this repository.",
      );
      expect(findRetry().exists()).toBe(false);
    });

    it('announces the alert', () => {
      expect(findAlert().attributes('role')).toBe('alert');
    });

    it('renders no rows, count, or empty state', () => {
      expect(findTable().exists()).toBe(false);
      expect(findCount().exists()).toBe(false);
      expect(findEmpty().exists()).toBe(false);
    });
  });

  describe.each(['unavailable', 'invalid_request', 'unknown', 'unrecognized', undefined])(
    'when the first page fails with code %s',
    (code) => {
      beforeEach(async () => {
        handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse(code));
        await createComponent();
      });

      it('shows the failure alert with retry', () => {
        expect(findAlert().text()).toContain('Direct members could not be loaded.');
        expect(findAlert().attributes('role')).toBe('alert');
        expect(findRetry().text()).toBe('Retry');
      });

      it('renders no rows, and disables Add members', () => {
        expect(findTable().exists()).toBe(false);
        expect(findAddMembers().props('disabled')).toBe(true);
      });

      it('reads the first page again on retry, and enables Add members', async () => {
        findRetry().vm.$emit('click');
        await waitForPromises();

        expect(handler).toHaveBeenCalledTimes(2);
        expect(findAlert().exists()).toBe(false);
        expect(findRows()).toHaveLength(3);
        expect(findAddMembers().props('disabled')).toBe(false);
      });
    },
  );

  it('shows the failure alert when a refetch after a write fails', async () => {
    await createComponent();
    handler.mockResolvedValueOnce(mockRoleAssignmentsErrorResponse('unavailable'));

    await wrapper.vm.$apollo
      .getClient()
      .refetchQueries({ include: [getRepositoryRoleAssignmentsQuery] })
      .catch(() => {});
    await waitForPromises();

    expect(findAlert().text()).toContain('Direct members could not be loaded.');
    expect(findRetry().text()).toBe('Retry');
  });

  it('chooses the alert by code, not by message', async () => {
    handler.mockResolvedValue({
      errors: [
        {
          message: "You don't have permission to view access for this repository.",
          extensions: { code: 'unavailable' },
        },
      ],
    });
    await createComponent();

    expect(findAlert().text()).toContain('Direct members could not be loaded.');
    expect(findRetry().exists()).toBe(true);
  });
});
