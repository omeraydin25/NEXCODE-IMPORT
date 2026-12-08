import { GlButton, GlEmptyState, GlFilteredSearch } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import InviteMembersModal from 'ee/organizations/access/components/invite_members_modal.vue';
import LeaveModal from 'ee/organizations/access/components/leave_modal.vue';
import OrganizationAccessResourceApp from 'ee/organizations/access/components/resource_access_app.vue';
import MemberStats from 'ee/organizations/access/components/member_stats.vue';
import MembersTable from 'ee/organizations/access/components/members_table.vue';
import RemoveMemberModal from 'ee/organizations/access/components/remove_member_modal.vue';
import RoleDetailsDrawer from 'ee/organizations/access/components/role_details_drawer.vue';
import { cacheConfig } from 'ee/organizations/access/graphql/cache_config';
import { createMockResolvers } from 'ee/organizations/access/graphql/mock_resolvers';
import getOrganizationArtifactRegistry from 'ee/organizations/access/graphql/queries/get_organization_artifact_registry.query.graphql';
import getResourceMembers from 'ee/organizations/access/graphql/queries/get_resource_members.query.graphql';
import { createAlert } from '~/alert';
import PageHeading from '~/vue_shared/components/page_heading.vue';
import showGlobalToast from '~/vue_shared/plugins/global_toast';

jest.mock('~/alert');
jest.mock('~/vue_shared/plugins/global_toast');

Vue.use(VueApollo);

const ORGANIZATION_GID = 'gid://gitlab/Organizations::Organization/1';
const NAMESPACE_ID = '0b5b2a8e-6f0a-4c1e-9d2a-1f7d3c4b5a69';

const assignment = ([id, name, username], role) => ({
  __typename: 'ArtifactRegistryRoleAssignment',
  resourceId: NAMESPACE_ID,
  role,
  createdAt: '2026-09-01T00:00:00Z',
  assignee: {
    __typename: 'UserCore',
    id: `gid://gitlab/User/${id}`,
    name,
    username,
    webPath: '#',
    avatarUrl: null,
  },
  userPermissions: {
    __typename: 'ArtifactRegistryRoleAssignmentPermissions',
    updateRole: true,
    removeMember: true,
    leave: false,
  },
});

const ASSIGNMENTS = [
  assignment([1, 'Alex Garcia', 'agarcia'], 'ARTIFACT_ADMIN'),
  assignment([2, 'Priya Shah', 'pshah'], 'ARTIFACT_MANAGER'),
  assignment([3, 'Morgan Lee', 'mlee'], 'ARTIFACT_ADMIN'),
  assignment([4, 'Sam Rivera', 'srivera'], 'ARTIFACT_CONTRIBUTOR'),
  assignment([5, 'Jordan Kim', 'jkim'], 'ARTIFACT_VIEWER'),
];
const ALL = ['agarcia', 'pshah', 'mlee', 'srivera', 'jkim'];

const registryResponse = (
  artifactRegistry = { __typename: 'ArtifactRegistry', id: NAMESPACE_ID },
) => ({
  data: {
    organization: {
      __typename: 'Organization',
      id: ORGANIZATION_GID,
      artifactRegistry,
    },
  },
});

const membersResponse = (nodes, { hasNextPage = false, endCursor = null } = {}) => ({
  data: {
    artifactRegistryRoleAssignments: {
      __typename: 'ArtifactRegistryRoleAssignmentConnection',
      nodes,
      pageInfo: { __typename: 'PageInfo', hasNextPage, endCursor },
    },
  },
});

// Filters by `roles` the way the API does.
const membersHandlerFor = (assignments) =>
  jest.fn(({ roles = [] }) =>
    Promise.resolve(
      membersResponse(assignments.filter(({ role }) => !roles.length || roles.includes(role))),
    ),
  );

const graphQLError = (code) => ({
  errors: [{ message: 'Lookup failed', extensions: { code } }],
});

describe('OrganizationAccessResourceApp', () => {
  let wrapper;

  let registryHandler;
  let membersHandler;

  const createComponent = ({
    registry = jest.fn().mockResolvedValue(registryResponse()),
    members = membersHandlerFor(ASSIGNMENTS),
    resolvers = createMockResolvers(ASSIGNMENTS),
    canInviteMembers = true,
    attachTo,
  } = {}) => {
    registryHandler = registry;
    membersHandler = members;
    wrapper = shallowMountExtended(OrganizationAccessResourceApp, {
      attachTo,
      apolloProvider: createMockApollo(
        [
          [getOrganizationArtifactRegistry, registryHandler],
          [getResourceMembers, membersHandler],
        ],
        resolvers,
        { typePolicies: cacheConfig.typePolicies },
      ),
      provide: { organizationGid: ORGANIZATION_GID, canInviteMembers },
      propsData: { resourceKey: 'artifact-registry' },
      directives: { GlModal: createMockDirective('gl-modal') },
      stubs: { PageHeading },
    });
  };

  const findMemberStats = () => wrapper.findComponent(MemberStats);
  const findFilteredSearch = () => wrapper.findComponent(GlFilteredSearch);
  const findMembersTable = () => wrapper.findComponent(MembersTable);
  const findInviteButton = () => wrapper.findComponent(GlButton);
  const findLoadMore = () => wrapper.findComponentByTestId('load-more-members');
  const findNoRegistry = () => wrapper.findComponent(GlEmptyState);
  const findInviteModal = () => wrapper.findComponent(InviteMembersModal);
  const findDrawer = () => wrapper.findComponent(RoleDetailsDrawer);
  const findRemoveModal = () => wrapper.findComponent(RemoveMemberModal);
  const findLeaveModal = () => wrapper.findComponent(LeaveModal);
  const findRow = (username) =>
    findMembersTable()
      .props('members')
      .find(({ assignee }) => assignee.username === username);
  const findMembers = () =>
    findMembersTable()
      .props('members')
      .map(({ assignee, role, createdAt }) => [assignee.username, role, createdAt]);
  const findUsernames = () =>
    findMembersTable()
      .props('members')
      .map(({ assignee }) => assignee.username);
  const findToken = (type) =>
    findFilteredSearch()
      .props('availableTokens')
      .find((token) => token.type === type);

  const submit = async (terms) => {
    findFilteredSearch().vm.$emit('submit', terms);
    await nextTick();
  };
  const roleToken = (data) => ({ type: 'role', value: { data, operator: '=' } });

  it('passes the loading state to the table while members load', () => {
    createComponent();

    expect(findMembersTable().props('loading')).toBe(true);
    expect(findMemberStats().props('loading')).toBe(true);
  });

  it('keeps the stats loading when members load before the counts', async () => {
    const resolvers = createMockResolvers(ASSIGNMENTS);
    resolvers.Query.artifactRegistryRoleAssignmentCounts = () => new Promise(() => {});
    createComponent({ resolvers });
    await waitForPromises();

    expect(findMembersTable().props('loading')).toBe(false);
    expect(findMembersTable().props('members')).toHaveLength(ASSIGNMENTS.length);
    expect(findMemberStats().props('loading')).toBe(true);
  });

  it('does not render the invite button while the registry loads', () => {
    createComponent();

    expect(findInviteButton().exists()).toBe(false);
  });

  it('reads the registry of the organization', async () => {
    createComponent();
    await waitForPromises();

    expect(registryHandler).toHaveBeenCalledWith({ organizationId: ORGANIZATION_GID });
  });

  it('reads the first page of members on the registry namespace', async () => {
    createComponent();
    await waitForPromises();

    expect(membersHandler).toHaveBeenCalledTimes(1);
    expect(membersHandler).toHaveBeenCalledWith({
      resourceId: NAMESPACE_ID,
      roles: [],
      first: 100,
    });
  });

  it('passes no members to the table when the assignments connection is null', async () => {
    createComponent({
      members: jest.fn().mockResolvedValue({ data: { artifactRegistryRoleAssignments: null } }),
    });
    await waitForPromises();

    expect(findMembersTable().props('members')).toEqual([]);
    expect(findMemberStats().props('stats')[2].value).toBe(5);
  });

  describe('when the organization has no registry', () => {
    beforeEach(async () => {
      createComponent({ registry: jest.fn().mockResolvedValue(registryResponse(null)) });
      await waitForPromises();
    });

    it('shows an empty state', () => {
      expect(findNoRegistry().props('title')).toBe(
        "Artifact Central isn't available for this organization.",
      );
    });

    it('does not read members', () => {
      expect(membersHandler).not.toHaveBeenCalled();
    });

    it('does not render the invite button, stats, search, or table', () => {
      expect(findInviteButton().exists()).toBe(false);
      expect(findMemberStats().exists()).toBe(false);
      expect(findFilteredSearch().exists()).toBe(false);
      expect(findMembersTable().exists()).toBe(false);
    });
  });

  describe('when an assignment has a null role', () => {
    beforeEach(async () => {
      createComponent({
        members: membersHandlerFor([
          { ...assignment([6, 'Owner User', 'owner'], null) },
          ...ASSIGNMENTS,
        ]),
      });
      await waitForPromises();
    });

    it('passes the row to the table', () => {
      expect(findRow('owner').role).toBeNull();
    });
  });

  describe('when an assignment has a null assignee', () => {
    beforeEach(async () => {
      createComponent({
        members: membersHandlerFor([
          ...ASSIGNMENTS,
          { ...assignment([6, 'Gone User', 'gone'], 'ARTIFACT_VIEWER'), assignee: null },
        ]),
      });
      await waitForPromises();
    });

    it('leaves the assignment out of the table', () => {
      expect(findUsernames()).toEqual(ALL);
    });

    it('still filters by name or username', async () => {
      await submit(['alex']);

      expect(findUsernames()).toEqual(['agarcia']);
    });
  });

  describe('when members have loaded', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the resource label as the heading without a description', () => {
      expect(wrapper.findByTestId('page-heading').text()).toBe('Artifact Central');
      expect(wrapper.findByTestId('page-heading-description').exists()).toBe(false);
    });

    it('passes the admin, owner, and total counts to the stats', () => {
      expect(findMemberStats().props('stats')).toEqual([
        {
          title: 'Artifact Admins',
          value: 2,
          filter: roleToken('ARTIFACT_ADMIN'),
          filterLabel: 'Filter list for Artifact Admins',
        },
        {
          title: 'Artifact Managers',
          value: 1,
          filter: roleToken('ARTIFACT_MANAGER'),
          filterLabel: 'Filter list for Artifact Managers',
        },
        { title: 'Total members', value: 5 },
      ]);
    });

    it('renders the search with a placeholder', () => {
      expect(findFilteredSearch().props()).toMatchObject({
        placeholder: 'Search by name or username',
        termsAsTokens: true,
      });
    });

    it('offers only a unique Role token with the resource roles', () => {
      expect(findFilteredSearch().props('availableTokens')).toHaveLength(1);
      expect(findToken('role')).toMatchObject({
        title: 'Role',
        unique: true,
        operators: [{ value: '=', description: 'is' }],
        options: [
          { value: 'ARTIFACT_ADMIN', title: 'Artifact Admin' },
          { value: 'ARTIFACT_MANAGER', title: 'Artifact Manager' },
          { value: 'ARTIFACT_CONTRIBUTOR', title: 'Artifact Contributor' },
          { value: 'ARTIFACT_VIEWER', title: 'Artifact Viewer' },
        ],
      });
    });

    it('passes all members, the resource, and no loading state to the table', () => {
      expect(findMembersTable().props('resource').label).toBe('Artifact Central');
      expect(findMembersTable().props('loading')).toBe(false);
      expect(findMemberStats().props('loading')).toBe(false);
      expect(findUsernames()).toEqual(ALL);
    });

    describe('hasActiveFilters', () => {
      it('is false with no filters', () => {
        expect(findMembersTable().props('hasActiveFilters')).toBe(false);
      });

      it.each`
        description       | terms
        ${'search text'}  | ${['nobody']}
        ${'a role token'} | ${[roleToken('ARTIFACT_VIEWER')]}
      `('is true with $description', async ({ terms }) => {
        await submit(terms);

        expect(findMembersTable().props('hasActiveFilters')).toBe(true);
      });

      it('is false after the search is cleared', async () => {
        await submit(['nobody']);
        findFilteredSearch().vm.$emit('clear');
        await nextTick();

        expect(findMembersTable().props('hasActiveFilters')).toBe(false);
      });
    });

    describe('search', () => {
      it.each`
        term          | expected
        ${'priya'}    | ${['pshah']}
        ${'SRIVERA'}  | ${['srivera']}
        ${'  lee '}   | ${['mlee']}
        ${'@agarcia'} | ${['agarcia']}
        ${'nobody'}   | ${[]}
      `('filters by name or username for "$term"', async ({ term, expected }) => {
        await submit([term]);

        expect(findUsernames()).toEqual(expected);
      });

      it('filters by role through the API', async () => {
        await submit([roleToken('ARTIFACT_ADMIN')]);
        await waitForPromises();

        expect(membersHandler).toHaveBeenLastCalledWith({
          resourceId: NAMESPACE_ID,
          roles: ['ARTIFACT_ADMIN'],
          first: 100,
        });
        expect(findUsernames()).toEqual(['agarcia', 'mlee']);
      });

      it('combines text and role filters', async () => {
        await submit(['alex', roleToken('ARTIFACT_ADMIN')]);
        await waitForPromises();

        expect(findUsernames()).toEqual(['agarcia']);
      });

      it('resets the list when cleared', async () => {
        findMemberStats().vm.$emit('filter', roleToken('ARTIFACT_ADMIN'));
        await waitForPromises();
        findFilteredSearch().vm.$emit('clear');
        await waitForPromises();

        expect(findUsernames()).toEqual(ALL);
        expect(findFilteredSearch().props('value')).toEqual([]);
      });
    });

    describe('when the role token is removed', () => {
      it('clears the role filter', async () => {
        findMemberStats().vm.$emit('filter', roleToken('ARTIFACT_ADMIN'));
        await waitForPromises();
        findFilteredSearch().vm.$emit('token-destroy', roleToken('ARTIFACT_ADMIN'));
        await waitForPromises();

        expect(findUsernames()).toEqual(ALL);
        expect(findMembersTable().props('hasActiveFilters')).toBe(false);
      });
    });

    describe('when a stat card filters the list', () => {
      it.each`
        title                  | token                            | expected
        ${'Artifact Admins'}   | ${roleToken('ARTIFACT_ADMIN')}   | ${['agarcia', 'mlee']}
        ${'Artifact Managers'} | ${roleToken('ARTIFACT_MANAGER')} | ${['pshah']}
      `('sets the token and filters for $title', async ({ token, expected }) => {
        findMemberStats().vm.$emit('filter', token);
        await waitForPromises();

        expect(findFilteredSearch().props('value')).toEqual([token]);
        expect(findUsernames()).toEqual(expected);
      });
    });
  });

  describe('inviting members', () => {
    const CASEY = assignment([7, 'Casey Wu', 'cwu'], 'ARTIFACT_ADMIN');
    const invite = async (users) => {
      findInviteModal().vm.$emit('invite', { users, role: 'ARTIFACT_ADMIN' });
      await waitForPromises();
    };

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('opens the invite modal from the Invite members button', () => {
      expect(findInviteButton().text()).toBe('Invite members');
      expect(findInviteButton().props('variant')).toBe('confirm');
      expect(getBinding(findInviteButton().element, 'gl-modal').value).toBe(
        'organization-access-invite-members-modal',
      );
      expect(findInviteModal().props()).toMatchObject({
        resourceId: NAMESPACE_ID,
      });
      expect(findInviteModal().props('resource').label).toBe('Artifact Central');
    });

    it('hides the Invite members button when the user cannot invite members', async () => {
      createComponent({ canInviteMembers: false });
      await waitForPromises();

      expect(findInviteButton().exists()).toBe(false);
    });

    describe('when users are invited', () => {
      beforeEach(async () => {
        membersHandler.mockResolvedValue(membersResponse([CASEY, ...ASSIGNMENTS]));
        await invite([CASEY.assignee, { id: 'gid://gitlab/User/8', name: 'Drew Park' }]);
      });

      it('reloads the members from the API', () => {
        expect(membersHandler).toHaveBeenCalledTimes(2);
        expect(findUsernames()).toEqual(['cwu', ...ALL]);
      });

      it('shows a toast', () => {
        expect(showGlobalToast).toHaveBeenCalledWith('Members were successfully added.');
      });
    });

    it('shows a singular toast for one user', async () => {
      await invite([CASEY.assignee]);

      expect(showGlobalToast).toHaveBeenCalledWith('Member was successfully added.');
    });

    it('drops the cached members of other filters', async () => {
      await submit([roleToken('ARTIFACT_VIEWER')]);
      await waitForPromises();
      await submit([]);
      await waitForPromises();
      await invite([CASEY.assignee]);
      membersHandler.mockClear();
      await submit([roleToken('ARTIFACT_VIEWER')]);
      await waitForPromises();

      expect(membersHandler).toHaveBeenCalledWith(
        expect.objectContaining({ roles: ['ARTIFACT_VIEWER'] }),
      );
    });

    it('shows an alert when the members cannot be reloaded', async () => {
      membersHandler.mockRejectedValue(new Error('Network error'));
      await invite([CASEY.assignee]);

      expect(createAlert).toHaveBeenCalledWith(expect.objectContaining({ captureError: true }));
    });
  });

  describe('selecting a role after an invite', () => {
    const CASEY = assignment([7, 'Casey Wu', 'cwu'], 'ARTIFACT_VIEWER');
    let rowKeyMembersHandler;

    beforeEach(async () => {
      rowKeyMembersHandler = membersHandlerFor(ASSIGNMENTS);
      wrapper = mountExtended(OrganizationAccessResourceApp, {
        apolloProvider: createMockApollo(
          [
            [getOrganizationArtifactRegistry, jest.fn().mockResolvedValue(registryResponse())],
            [getResourceMembers, rowKeyMembersHandler],
          ],
          createMockResolvers(ASSIGNMENTS),
          { typePolicies: cacheConfig.typePolicies },
        ),
        provide: {
          organizationGid: ORGANIZATION_GID,
          canInviteMembers: true,
          searchUrl: '/users.json',
        },
        propsData: { resourceKey: 'artifact-registry' },
        directives: { GlModal: createMockDirective('gl-modal'), GlTooltip: true },
        stubs: {
          InviteMembersModal: true,
          RoleDetailsDrawer: true,
          RemoveMemberModal: true,
          LeaveModal: true,
        },
      });
      await waitForPromises();
      // The invite refetches the members, so the new row arrives from the API at the top.
      rowKeyMembersHandler.mockResolvedValue(membersResponse([CASEY, ...ASSIGNMENTS]));
      findInviteModal().vm.$emit('invite', { users: [CASEY.assignee], role: 'ARTIFACT_VIEWER' });
      await waitForPromises();
    });

    it.each`
      index | username
      ${0}  | ${'cwu'}
      ${1}  | ${'agarcia'}
      ${2}  | ${'pshah'}
    `('opens the drawer for the clicked row ($username)', async ({ index, username }) => {
      await wrapper.findAllByTestId('member-role-button').at(index).trigger('click');

      expect(findDrawer().props('member').assignee.username).toBe(username);
    });
  });

  describe('editing a role', () => {
    const selectMember = async (username, restoreFocus) => {
      const row = findMembersTable()
        .props('members')
        .find(({ assignee }) => assignee.username === username);
      findMembersTable().vm.$emit('select-member', row, restoreFocus);
      await nextTick();
    };
    // Mirrors the drawer, which emits close after a successful update.
    const updateRole = async (role) => {
      findDrawer().vm.$emit('update-role', { member: findDrawer().props('member'), role });
      findDrawer().vm.$emit('close');
      await nextTick();
    };

    beforeEach(async () => {
      createComponent({ attachTo: document.body });
      await waitForPromises();
    });

    it('renders the drawer closed, with the resource', () => {
      expect(findDrawer().props()).toMatchObject({ member: null });
      expect(findDrawer().props('resource').label).toBe('Artifact Central');
    });

    describe('when the drawer closes', () => {
      let trigger;

      beforeEach(async () => {
        trigger = document.createElement('button');
        document.body.appendChild(trigger);
        findMembersTable().vm.$emit('select-member', findRow('jkim'), () => trigger.focus());
        await nextTick();

        findDrawer().vm.$emit('close');
        await nextTick();
      });

      afterEach(() => {
        trigger.remove();
      });

      it('returns focus to the element that opened it', () => {
        expect(document.activeElement).toBe(trigger);
      });
    });

    describe('when the element that opened it is gone', () => {
      beforeEach(async () => {
        const trigger = document.createElement('button');
        document.body.appendChild(trigger);
        findMembersTable().vm.$emit('select-member', findRow('jkim'), () => trigger.focus());
        await nextTick();
        trigger.remove();

        findDrawer().vm.$emit('close');
        await nextTick();
      });

      it('moves focus to the members region', () => {
        expect(document.activeElement).toBe(wrapper.findByTestId('members-region').element);
      });
    });

    describe('when no focus callback is passed', () => {
      beforeEach(async () => {
        findMembersTable().vm.$emit('select-member', findRow('jkim'));
        await nextTick();

        findDrawer().vm.$emit('close');
        await nextTick();
      });

      it('moves focus to the members region', () => {
        expect(document.activeElement).toBe(wrapper.findByTestId('members-region').element);
      });
    });

    describe('when a role is clicked', () => {
      beforeEach(async () => {
        await selectMember('jkim');
      });

      it('opens the drawer for that member', () => {
        expect(findDrawer().props('member').assignee.username).toBe('jkim');
      });

      it('clears the selection when the drawer closes', async () => {
        findDrawer().vm.$emit('close');
        await nextTick();

        expect(findDrawer().props('member')).toBeNull();
      });

      it('restores focus to the originating control when the drawer closes', async () => {
        const restoreFocus = jest.fn();

        await selectMember('jkim', restoreFocus);

        expect(restoreFocus).not.toHaveBeenCalled();

        findDrawer().vm.$emit('close');
        await nextTick();

        expect(restoreFocus).toHaveBeenCalledTimes(1);
      });

      describe('when the role is updated', () => {
        const EDITED = [
          ...ASSIGNMENTS.slice(0, 4),
          assignment([5, 'Jordan Kim', 'jkim'], 'ARTIFACT_ADMIN'),
        ];

        beforeEach(async () => {
          membersHandler.mockImplementation(({ roles = [] }) =>
            Promise.resolve(
              membersResponse(EDITED.filter(({ role }) => !roles.length || roles.includes(role))),
            ),
          );
          await updateRole('ARTIFACT_ADMIN');
          await waitForPromises();
        });

        it('reloads the members from the API', () => {
          expect(membersHandler).toHaveBeenCalledTimes(2);
          expect(findMembers()).toContainEqual(['jkim', 'ARTIFACT_ADMIN', '2026-09-01T00:00:00Z']);
        });

        it('closes the drawer', () => {
          expect(findDrawer().props('member')).toBeNull();
        });

        it('passes the registry namespace to the drawer', () => {
          expect(findDrawer().props('resourceId')).toBe(NAMESPACE_ID);
        });

        it('shows a toast', () => {
          expect(showGlobalToast).toHaveBeenCalledWith('Role updated successfully.');
        });

        it('filters by the new role from the API', async () => {
          await submit([roleToken('ARTIFACT_VIEWER')]);
          await waitForPromises();

          expect(findUsernames()).toEqual([]);
        });
      });
    });
  });

  describe('when a member is chosen to remove', () => {
    const KEPT = ASSIGNMENTS.filter(({ assignee }) => assignee.username !== 'jkim');

    const choose = async (username) => {
      findMembersTable().vm.$emit('remove-member', findRow(username));
      await nextTick();
    };
    const confirm = async () => {
      membersHandler.mockImplementation(() =>
        Promise.resolve(
          membersResponse(
            ASSIGNMENTS.filter(
              ({ assignee }) => assignee.id !== findRemoveModal().props('member').assignee.id,
            ),
          ),
        ),
      );
      findRemoveModal().vm.$emit('remove', { member: findRemoveModal().props('member') });
      await waitForPromises();
    };
    const findMembersRegion = () => wrapper.findByTestId('members-region').element;

    beforeEach(async () => {
      createComponent({ attachTo: document.body });
      await waitForPromises();
    });

    it('renders the modal closed, with the resource and the registry namespace', () => {
      expect(findRemoveModal().props()).toMatchObject({ member: null, resourceId: NAMESPACE_ID });
      expect(findRemoveModal().props('resource').label).toBe('Artifact Central');
    });

    describe('when chosen', () => {
      beforeEach(async () => {
        await choose('jkim');
      });

      it('opens the modal for that member', () => {
        expect(findRemoveModal().props('member').assignee.username).toBe('jkim');
      });

      it('clears the member when the modal closes', async () => {
        findRemoveModal().vm.$emit('close');
        await nextTick();

        expect(findRemoveModal().props('member')).toBeNull();
      });

      describe('when removed', () => {
        beforeEach(async () => {
          await confirm();
        });

        it('closes the modal', () => {
          expect(findRemoveModal().props('member')).toBeNull();
        });

        it('reloads the members from the API', () => {
          expect(membersHandler).toHaveBeenCalledTimes(2);
          expect(findUsernames()).toEqual(KEPT.map(({ assignee }) => assignee.username));
        });

        it('shows a toast that says when the change applies', () => {
          expect(showGlobalToast).toHaveBeenCalledWith(
            'Member was removed. It can take up to 60 seconds for Artifact Central to apply the change.',
          );
        });
      });
    });

    describe('when the drawer is open for the member', () => {
      beforeEach(async () => {
        findMembersTable().vm.$emit('select-member', findRow('jkim'));
        await choose('jkim');
        await confirm();
      });

      it('closes the drawer', () => {
        expect(findDrawer().props('member')).toBeNull();
      });

      it('moves focus to the members region', async () => {
        await nextTick();

        expect(document.activeElement).toBe(findMembersRegion());
      });
    });

    describe('when the drawer is open for the member with a focus callback', () => {
      const restoreFocus = jest.fn();

      beforeEach(async () => {
        findMembersTable().vm.$emit('select-member', findRow('agarcia'), restoreFocus);
        await choose('agarcia');
        await confirm();
        await nextTick();
      });

      it("does not call the removed row's focus callback", () => {
        expect(restoreFocus).not.toHaveBeenCalled();
      });

      it('moves focus to the members region', () => {
        expect(document.activeElement).toBe(findMembersRegion());
      });
    });

    describe('when the modal closes and focus was lost', () => {
      beforeEach(async () => {
        await choose('jkim');
        await confirm();
        document.activeElement.blur();

        findRemoveModal().vm.$emit('close');
        await nextTick();
        await nextTick();
      });

      it('moves focus to the members region', () => {
        expect(document.activeElement).toBe(findMembersRegion());
      });
    });

    describe('when the modal closes and focus is elsewhere', () => {
      let other;

      beforeEach(async () => {
        other = document.createElement('button');
        document.body.appendChild(other);
        await choose('jkim');
        other.focus();

        findRemoveModal().vm.$emit('close');
        await nextTick();
        await nextTick();
      });

      afterEach(() => {
        other.remove();
      });

      it('leaves focus where it is', () => {
        expect(document.activeElement).toBe(other);
      });
    });

    describe('when the drawer is open for another member', () => {
      beforeEach(async () => {
        findMembersTable().vm.$emit('select-member', findRow('pshah'));
        await choose('jkim');
        await confirm();
      });

      it('keeps the drawer open', () => {
        expect(findDrawer().props('member').assignee.username).toBe('pshah');
      });
    });
  });

  describe('when the current user chooses to leave', () => {
    const choose = async (username) => {
      findMembersTable().vm.$emit('leave', findRow(username));
      await nextTick();
    };
    const confirm = async () => {
      const leavingId = findLeaveModal().props('member').assignee.id;

      membersHandler.mockImplementation(() =>
        Promise.resolve(
          membersResponse(ASSIGNMENTS.filter(({ assignee }) => assignee.id !== leavingId)),
        ),
      );
      findLeaveModal().vm.$emit('leave', { member: findLeaveModal().props('member') });
      await waitForPromises();
    };

    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the modal closed, with the resource and the registry namespace', () => {
      expect(findLeaveModal().props()).toMatchObject({ member: null, resourceId: NAMESPACE_ID });
      expect(findLeaveModal().props('resource').label).toBe('Artifact Central');
    });

    describe('when chosen', () => {
      beforeEach(async () => {
        await choose('jkim');
      });

      it('opens the modal for that member', () => {
        expect(findLeaveModal().props('member').assignee.username).toBe('jkim');
      });

      it('clears the member when the modal closes', async () => {
        findLeaveModal().vm.$emit('close');
        await nextTick();

        expect(findLeaveModal().props('member')).toBeNull();
      });

      describe('when left', () => {
        beforeEach(async () => {
          await confirm();
        });

        it('closes the modal', () => {
          expect(findLeaveModal().props('member')).toBeNull();
        });

        it('reloads the members from the API', () => {
          expect(membersHandler).toHaveBeenCalledTimes(2);
          expect(findUsernames()).toEqual(['agarcia', 'pshah', 'mlee', 'srivera']);
        });

        it('shows a toast that says when the change applies', () => {
          expect(showGlobalToast).toHaveBeenCalledWith(
            'You left Artifact Central. It can take up to 60 seconds for Artifact Central to apply the change.',
          );
        });
      });
    });

    describe('when the drawer is open for the member', () => {
      beforeEach(async () => {
        findMembersTable().vm.$emit('select-member', findRow('jkim'));
        await choose('jkim');
        await confirm();
      });

      it('closes the drawer', () => {
        expect(findDrawer().props('member')).toBeNull();
      });
    });
  });

  describe('pagination', () => {
    // An admin, so a stale append would survive the admin role filter.
    const SECOND_PAGE = [assignment([6, 'Casey Wu', 'cwu'], 'ARTIFACT_ADMIN')];

    const pagedHandler = (secondPage = Promise.resolve(membersResponse(SECOND_PAGE))) =>
      jest.fn(({ after, roles = [] }) =>
        after
          ? secondPage
          : Promise.resolve(
              membersResponse(
                ASSIGNMENTS.filter(({ role }) => !roles.length || roles.includes(role)),
                { hasNextPage: true, endCursor: 'cursor-1' },
              ),
            ),
      );

    it('does not render Load more when there is no next page', async () => {
      createComponent();
      await waitForPromises();

      expect(findLoadMore().exists()).toBe(false);
    });

    describe('when there is a next page', () => {
      beforeEach(async () => {
        createComponent({ members: pagedHandler() });
        await waitForPromises();
      });

      it('renders Load more', () => {
        expect(findLoadMore().text()).toBe('Load more');
      });

      describe('when Load more is clicked', () => {
        beforeEach(async () => {
          findLoadMore().vm.$emit('click');
          await waitForPromises();
        });

        it('reads the next page from the end cursor', () => {
          expect(membersHandler).toHaveBeenLastCalledWith({
            resourceId: NAMESPACE_ID,
            roles: [],
            first: 100,
            after: 'cursor-1',
          });
        });

        it('appends the next page to the table', () => {
          expect(findUsernames()).toEqual([...ALL, 'cwu']);
        });

        it('hides Load more on the last page', () => {
          expect(findLoadMore().exists()).toBe(false);
        });

        it('resets the list instead of appending when the role filter changes', async () => {
          await submit([roleToken('ARTIFACT_ADMIN')]);
          await waitForPromises();

          expect(membersHandler).toHaveBeenLastCalledWith({
            resourceId: NAMESPACE_ID,
            roles: ['ARTIFACT_ADMIN'],
            first: 100,
          });
          expect(findUsernames()).toEqual(['agarcia', 'mlee']);
        });

        it('searches across all loaded pages', async () => {
          await submit(['casey']);

          expect(findUsernames()).toEqual(['cwu']);
        });
      });
    });

    describe('when the next page fails to load', () => {
      beforeEach(async () => {
        createComponent({ members: pagedHandler(Promise.resolve(graphQLError('unavailable'))) });
        await waitForPromises();
        findLoadMore().vm.$emit('click');
        await waitForPromises();
      });

      it('shows an alert and keeps the loaded rows', () => {
        expect(createAlert).toHaveBeenCalledWith({
          message:
            'Members could not be loaded because the access service is unavailable. Try again later.',
          error: expect.any(Error),
          captureError: true,
        });
        expect(findUsernames()).toEqual(ALL);
      });
    });
  });

  describe.each`
    description                     | code             | message
    ${'the service is unavailable'} | ${'unavailable'} | ${'Members could not be loaded because the access service is unavailable. Try again later.'}
    ${'access is denied'}           | ${'denied'}      | ${"You don't have permission to view these members."}
    ${'the error is unknown'}       | ${'unknown'}     | ${'An error occurred loading members. Please refresh the page to try again.'}
  `('when members fail to load because $description', ({ code, message }) => {
    beforeEach(async () => {
      createComponent({ members: jest.fn().mockResolvedValue(graphQLError(code)) });
      await waitForPromises();
    });

    it('shows an alert and captures the error', () => {
      expect(createAlert).toHaveBeenCalledWith({
        message,
        error: expect.any(Error),
        captureError: true,
      });
    });

    it('does not render the invite button, stats, search, table, modals, or drawer', () => {
      expect(findInviteButton().exists()).toBe(false);
      expect(findInviteModal().exists()).toBe(false);
      expect(findRemoveModal().exists()).toBe(false);
      expect(findLeaveModal().exists()).toBe(false);
      expect(findDrawer().exists()).toBe(false);
      expect(findMemberStats().exists()).toBe(false);
      expect(findFilteredSearch().exists()).toBe(false);
      expect(findMembersTable().exists()).toBe(false);
    });
  });
});

describe('OrganizationAccessResourceApp when the counts fail to load', () => {
  let wrapper;

  beforeEach(async () => {
    wrapper = shallowMountExtended(OrganizationAccessResourceApp, {
      apolloProvider: createMockApollo(
        [
          [getOrganizationArtifactRegistry, jest.fn().mockResolvedValue(registryResponse())],
          [getResourceMembers, membersHandlerFor(ASSIGNMENTS)],
        ],
        {
          Query: {
            artifactRegistryRoleAssignmentCounts: () => {
              throw new Error('Counts failed');
            },
          },
        },
        { typePolicies: cacheConfig.typePolicies },
      ),
      provide: { organizationGid: ORGANIZATION_GID, canInviteMembers: true },
      propsData: { resourceKey: 'artifact-registry' },
      directives: { GlModal: createMockDirective('gl-modal') },
      stubs: { PageHeading },
    });
    await waitForPromises();
  });

  it('shows the generic alert', () => {
    expect(createAlert).toHaveBeenCalledWith({
      message: 'An error occurred loading members. Please refresh the page to try again.',
      error: expect.any(Error),
      captureError: true,
    });
  });

  it('hides the stats but keeps the members table', () => {
    expect(wrapper.findComponent(MemberStats).exists()).toBe(false);
    expect(wrapper.findComponent(MembersTable).props('members')).toHaveLength(ASSIGNMENTS.length);
  });
});

describe('OrganizationAccessResourceApp when the registry fails to load', () => {
  it('shows the generic alert, not the no-registry empty state', async () => {
    const wrapper = shallowMountExtended(OrganizationAccessResourceApp, {
      apolloProvider: createMockApollo([
        [getOrganizationArtifactRegistry, jest.fn().mockRejectedValue(new Error('Network error'))],
      ]),
      provide: { organizationGid: ORGANIZATION_GID, canInviteMembers: true },
      propsData: { resourceKey: 'artifact-registry' },
      directives: { GlModal: createMockDirective('gl-modal') },
      stubs: { PageHeading },
    });
    await waitForPromises();

    expect(createAlert).toHaveBeenCalledWith({
      message: 'An error occurred loading members. Please refresh the page to try again.',
      error: expect.any(Error),
      captureError: true,
    });
    expect(wrapper.findComponent(GlEmptyState).exists()).toBe(false);
  });
});
