import { GlFormRadio, GlFormRadioGroup, GlModal, GlSprintf } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import RemoveMemberModal from 'ee/organizations/access/components/remove_member_modal.vue';
import bulkRevokeRoles from 'ee/organizations/access/graphql/mutations/bulk_revoke_roles.mutation.graphql';
import getMemberRepositoryGrants from 'ee/organizations/access/graphql/queries/get_member_repository_grants.query.graphql';

Vue.use(VueApollo);

const NAMESPACE_ID = '0b5b2a8e-6f0a-4c1e-9d2a-1f7d3c4b5a69';
const ASSIGNEE_ID = 'gid://gitlab/User/5';

const resource = { key: 'artifact-registry', label: 'Artifact Registry' };

const member = {
  assignee: { id: ASSIGNEE_ID, name: 'Jordan Kim', username: 'jkim' },
  role: 'ARTIFACT_VIEWER',
};

const repositoryIds = (count) => Array.from({ length: count }, (_, i) => `repository-${i + 1}`);

const grantsResponse = (ids, { hasNextPage = false, endCursor = null } = {}) => ({
  data: {
    artifactRegistryRoleAssignments: {
      __typename: 'ArtifactRegistryRoleAssignmentConnection',
      nodes: ids.map((resourceId) => ({
        __typename: 'ArtifactRegistryRoleAssignment',
        resourceId,
      })),
      pageInfo: { __typename: 'PageInfo', hasNextPage, endCursor },
    },
  },
});

const revokeResponse = (errors = []) => ({
  data: {
    artifactRegistryRoleBulkRevoke: {
      __typename: 'ArtifactRegistryRoleBulkRevokePayload',
      revokedRoleCount: errors.length ? null : 1,
      errors,
    },
  },
});

describe('OrganizationAccessRemoveMemberModal', () => {
  let wrapper;
  let grantsHandler;
  let revokeHandler;

  const createComponent = ({
    props = {},
    grants = jest.fn().mockResolvedValue(grantsResponse([])),
    revoke = jest.fn().mockResolvedValue(revokeResponse()),
  } = {}) => {
    grantsHandler = grants;
    revokeHandler = revoke;
    wrapper = shallowMountExtended(RemoveMemberModal, {
      apolloProvider: createMockApollo([
        [getMemberRepositoryGrants, grantsHandler],
        [bulkRevokeRoles, revokeHandler],
      ]),
      propsData: { resource, resourceId: NAMESPACE_ID, member, ...props },
      stubs: { GlFormRadio, GlSprintf },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findRadioGroup = () => wrapper.findComponent(GlFormRadioGroup);
  const findRadios = () => wrapper.findAllComponents(GlFormRadio);
  const findRemoveError = () => wrapper.findByTestId('remove-error');
  const findGrantsError = () => wrapper.findByTestId('grants-error');
  const findManyGrantsAlert = () => wrapper.findByTestId('too-many-grants');
  const findGrantsLoading = () => wrapper.findByTestId('grants-loading');
  const primaryAttributes = () => findModal().props('actionPrimary').attributes;
  const submit = async () => {
    const event = { preventDefault: jest.fn() };

    findModal().vm.$emit('primary', event);
    await waitForPromises();

    return event;
  };

  describe('when there is no member', () => {
    beforeEach(() => {
      createComponent({ props: { member: null } });
    });

    it('hides the modal', () => {
      expect(findModal().props('visible')).toBe(false);
    });

    it('does not look up repository grants', () => {
      expect(grantsHandler).not.toHaveBeenCalled();
    });
  });

  describe('while the repository grants load', () => {
    beforeEach(() => {
      createComponent({ grants: jest.fn().mockReturnValue(new Promise(() => {})) });
    });

    it('disables Remove member', () => {
      expect(primaryAttributes().disabled).toBe(true);
    });

    it('shows a loading icon', () => {
      expect(findGrantsLoading().exists()).toBe(true);
    });
  });

  describe('when the member has no direct repository access', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('looks up the member repository grants', () => {
      expect(grantsHandler).toHaveBeenCalledWith({
        assigneeId: ASSIGNEE_ID,
        first: 100,
        after: null,
      });
    });

    it('shows the modal with the title and actions', () => {
      expect(findModal().props()).toMatchObject({
        visible: true,
        title: 'Remove member',
        actionPrimary: { text: 'Remove member', attributes: { variant: 'danger' } },
        actionCancel: { text: 'Cancel' },
      });
    });

    it('shows only the confirm text', () => {
      expect(findModal().text()).toBe(
        'Are you sure you want to remove Jordan Kim from Artifact Registry?',
      );
      expect(findRadioGroup().exists()).toBe(false);
    });

    it('enables Remove member', () => {
      expect(primaryAttributes().disabled).toBe(false);
    });

    it('hides the loading icon', () => {
      expect(findGrantsLoading().exists()).toBe(false);
    });

    it('emits close when hidden', () => {
      findModal().vm.$emit('hidden');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    describe('when Remove member is clicked', () => {
      let event;

      beforeEach(async () => {
        event = await submit();
      });

      it('keeps the modal open until the revoke finishes', () => {
        expect(event.preventDefault).toHaveBeenCalled();
      });

      it('revokes the inherited role', () => {
        expect(revokeHandler).toHaveBeenCalledWith({
          revocations: [{ assigneeId: ASSIGNEE_ID, resourceId: NAMESPACE_ID }],
        });
      });

      it('lets the modal close after the revoke succeeds', () => {
        const hideEvent = { preventDefault: jest.fn() };

        findModal().vm.$emit('hide', hideEvent);

        expect(hideEvent.preventDefault).not.toHaveBeenCalled();
      });

      it('emits remove with the member and no scope', () => {
        expect(wrapper.emitted('remove')).toEqual([[{ member, removalScope: null }]]);
      });
    });
  });

  describe.each`
    count | countText           | helpText
    ${1}  | ${'1 repository'}   | ${'User keeps direct access to 1 repository'}
    ${6}  | ${'6 repositories'} | ${'User keeps direct access to 6 repositories'}
  `(
    'when the member has direct access to $count repositories',
    ({ count, countText, helpText }) => {
      beforeEach(async () => {
        createComponent({
          grants: jest.fn().mockResolvedValue(grantsResponse(repositoryIds(count))),
        });
        await waitForPromises();
      });

      it('shows the pluralized count', () => {
        const message = wrapper.findByTestId('direct-access-message');

        expect(message.text()).toBe(`This user has direct access to ${countText}.`);
        expect(message.find('strong').text()).toBe(countText);
      });

      it('labels the removal scope choice', () => {
        expect(findRadioGroup().attributes('aria-label')).toBe('Choose which access to remove');
      });

      it('offers both removal scopes with help text', () => {
        expect(findRadios().wrappers.map((radio) => radio.props('value'))).toEqual([
          'direct_and_inherited',
          'inherited_only',
        ]);
        expect(findRadios().at(0).text()).toContain('Remove direct and inherited access');
        expect(findRadios().at(0).text()).toContain(
          'User access is removed everywhere in Artifact Registry',
        );
        expect(findRadios().at(1).text()).toContain('Remove only inherited access');
        expect(findRadios().at(1).text()).toContain(helpText);
      });

      it('disables Remove member until a scope is picked', async () => {
        expect(primaryAttributes().disabled).toBe(true);

        findRadioGroup().vm.$emit('input', 'inherited_only');
        await nextTick();

        expect(primaryAttributes().disabled).toBe(false);
      });
    },
  );

  describe.each`
    scope                     | expectedResourceIds
    ${'direct_and_inherited'} | ${[NAMESPACE_ID, 'repository-1', 'repository-2']}
    ${'inherited_only'}       | ${[NAMESPACE_ID]}
  `('when removing with the $scope scope', ({ scope, expectedResourceIds }) => {
    beforeEach(async () => {
      createComponent({ grants: jest.fn().mockResolvedValue(grantsResponse(repositoryIds(2))) });
      await waitForPromises();
      findRadioGroup().vm.$emit('input', scope);
      await nextTick();
      await submit();
    });

    it('revokes the matching roles in one request', () => {
      expect(revokeHandler).toHaveBeenCalledWith({
        revocations: expectedResourceIds.map((resourceId) => ({
          assigneeId: ASSIGNEE_ID,
          resourceId,
        })),
      });
    });

    it('emits remove with the picked scope', () => {
      expect(wrapper.emitted('remove')).toEqual([[{ member, removalScope: scope }]]);
    });
  });

  describe('when the member has more grants than one page', () => {
    beforeEach(async () => {
      const grants = jest
        .fn()
        .mockResolvedValueOnce(
          grantsResponse(['repository-1'], { hasNextPage: true, endCursor: 'next' }),
        )
        .mockResolvedValueOnce(grantsResponse(['repository-2']));

      createComponent({ grants });
      await waitForPromises();
    });

    it('reads every page', () => {
      expect(grantsHandler).toHaveBeenCalledTimes(2);
      expect(grantsHandler).toHaveBeenLastCalledWith({
        assigneeId: ASSIGNEE_ID,
        first: 100,
        after: 'next',
      });
      expect(wrapper.findByTestId('direct-access-message').text()).toContain('2 repositories');
    });
  });

  describe('when the repository grants cannot be read', () => {
    beforeEach(async () => {
      createComponent({ grants: jest.fn().mockRejectedValue(new Error('Lookup failed')) });
      await waitForPromises();
    });

    it('says only the inherited access will be removed', () => {
      expect(findGrantsError().text()).toBe(
        "This user's direct repository access could not be checked. Only their inherited access will be removed.",
      );
    });

    it('still lets the inherited role be removed', async () => {
      expect(primaryAttributes().disabled).toBe(false);

      await submit();

      expect(revokeHandler).toHaveBeenCalledWith({
        revocations: [{ assigneeId: ASSIGNEE_ID, resourceId: NAMESPACE_ID }],
      });
    });
  });

  describe('when a later page of grants cannot be read', () => {
    beforeEach(async () => {
      const grants = jest
        .fn()
        .mockResolvedValueOnce(
          grantsResponse(['repository-1'], { hasNextPage: true, endCursor: 'next' }),
        )
        .mockRejectedValueOnce(new Error('Lookup failed'));

      createComponent({ grants });
      await waitForPromises();
    });

    it('drops the partial list and removes only the inherited role', async () => {
      expect(findGrantsError().exists()).toBe(true);
      expect(findRadioGroup().exists()).toBe(false);

      await submit();

      expect(revokeHandler).toHaveBeenCalledWith({
        revocations: [{ assigneeId: ASSIGNEE_ID, resourceId: NAMESPACE_ID }],
      });
    });
  });

  describe('when the member has too many grants to revoke in one request', () => {
    beforeEach(async () => {
      createComponent({ grants: jest.fn().mockResolvedValue(grantsResponse(repositoryIds(1000))) });
      await waitForPromises();
    });

    it('says only the inherited access will be removed', () => {
      expect(findManyGrantsAlert().text()).toBe(
        'This user has direct access to too many repositories to remove at once. Only their inherited access will be removed.',
      );
      expect(findRadioGroup().exists()).toBe(false);
    });

    it('revokes only the inherited role', async () => {
      await submit();

      expect(revokeHandler).toHaveBeenCalledWith({
        revocations: [{ assigneeId: ASSIGNEE_ID, resourceId: NAMESPACE_ID }],
      });
    });
  });

  describe('when the member has as many grants as one request allows', () => {
    beforeEach(async () => {
      createComponent({ grants: jest.fn().mockResolvedValue(grantsResponse(repositoryIds(999))) });
      await waitForPromises();
      findRadioGroup().vm.$emit('input', 'direct_and_inherited');
      await nextTick();
      await submit();
    });

    it('revokes the inherited role and every repository grant', () => {
      expect(findManyGrantsAlert().exists()).toBe(false);
      expect(revokeHandler.mock.calls[0][0].revocations).toHaveLength(1000);
    });
  });

  describe('when the member changes while a lookup runs', () => {
    const OTHER_ASSIGNEE_ID = 'gid://gitlab/User/6';
    let resolveFirstLookup;

    beforeEach(async () => {
      const grants = jest.fn(({ assigneeId }) =>
        assigneeId === ASSIGNEE_ID
          ? new Promise((resolve) => {
              resolveFirstLookup = resolve;
            })
          : Promise.resolve(grantsResponse([])),
      );

      createComponent({ grants });
      await nextTick();
      await wrapper.setProps({
        member: { ...member, assignee: { ...member.assignee, id: OTHER_ASSIGNEE_ID } },
      });
      await waitForPromises();

      resolveFirstLookup(grantsResponse(repositoryIds(2)));
      await waitForPromises();
    });

    it('ignores the first member grants', () => {
      expect(wrapper.findByTestId('direct-access-message').exists()).toBe(false);
      expect(primaryAttributes().disabled).toBe(false);
    });
  });

  describe('when the member changes between pages of a lookup', () => {
    let resolveFirstPage;
    let grants;

    beforeEach(async () => {
      grants = jest.fn(({ assigneeId }) =>
        assigneeId === ASSIGNEE_ID
          ? new Promise((resolve) => {
              resolveFirstPage = resolve;
            })
          : Promise.resolve(grantsResponse([])),
      );

      createComponent({ grants });
      await nextTick();
      await wrapper.setProps({
        member: { ...member, assignee: { ...member.assignee, id: 'gid://gitlab/User/6' } },
      });
      await waitForPromises();

      resolveFirstPage(grantsResponse(['repository-1'], { hasNextPage: true, endCursor: 'next' }));
      await waitForPromises();
    });

    it('stops reading the first member grants', () => {
      expect(
        grants.mock.calls.filter(([{ assigneeId }]) => assigneeId === ASSIGNEE_ID),
      ).toHaveLength(1);
    });
  });

  describe('while the revoke runs', () => {
    beforeEach(async () => {
      createComponent({ revoke: jest.fn().mockReturnValue(new Promise(() => {})) });
      await waitForPromises();
      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();
    });

    it('shows Remove member as loading', () => {
      expect(primaryAttributes().loading).toBe(true);
    });

    it('disables Cancel', () => {
      expect(findModal().props('actionCancel').attributes.disabled).toBe(true);
    });

    it('keeps the modal open when dismissed', () => {
      const event = { preventDefault: jest.fn() };

      findModal().vm.$emit('hide', event);

      expect(event.preventDefault).toHaveBeenCalled();
    });

    it('ignores a second click on Remove member', async () => {
      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();

      expect(revokeHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe.each`
    description                      | revoke                                                                                             | message
    ${'the revoke returns an error'} | ${() => jest.fn().mockResolvedValue(revokeResponse(['At least one Artifact Admin is required.']))} | ${'At least one Artifact Admin is required.'}
    ${'the request fails'}           | ${() => jest.fn().mockRejectedValue(new Error('Network error'))}                                   | ${'The member could not be removed. Try again.'}
  `('when $description', ({ revoke, message }) => {
    beforeEach(async () => {
      createComponent({ revoke: revoke() });
      await waitForPromises();
      await submit();
    });

    it('shows the error in the modal', () => {
      expect(findRemoveError().text()).toBe(message);
    });

    it('does not emit remove', () => {
      expect(wrapper.emitted('remove')).toBeUndefined();
    });

    it('stops loading', () => {
      expect(primaryAttributes().loading).toBe(false);
    });
  });

  describe('when the modal reopens for another member', () => {
    beforeEach(async () => {
      createComponent({ grants: jest.fn().mockResolvedValue(grantsResponse(repositoryIds(6))) });
      await waitForPromises();
      findRadioGroup().vm.$emit('input', 'inherited_only');
      await nextTick();
      await wrapper.setProps({ member: null });
      await wrapper.setProps({
        member: { ...member, assignee: { ...member.assignee, id: 'gid://gitlab/User/6' } },
      });
      await waitForPromises();
    });

    it('resets the picked scope', () => {
      expect(findRadioGroup().props('checked')).toBeNull();
      expect(primaryAttributes().disabled).toBe(true);
    });

    it('looks up the new member repository grants', () => {
      expect(grantsHandler).toHaveBeenLastCalledWith({
        assigneeId: 'gid://gitlab/User/6',
        first: 100,
        after: null,
      });
    });
  });
});
