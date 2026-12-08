import { GlAlert, GlCard, GlFormGroup, GlIcon, GlModal, GlSprintf } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { stubComponent } from 'helpers/stub_component';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import InviteMembersModal from 'ee/organizations/access/components/invite_members_modal.vue';
import OrganizationUsersSelect from 'ee/organizations/access/components/organization_users_select.vue';
import { RESOURCES } from 'ee/organizations/access/constants';
import bulkGrantRoles from 'ee/organizations/access/graphql/mutations/bulk_grant_roles.mutation.graphql';
import RoleSelector from '~/members/components/role_selector.vue';

Vue.use(VueApollo);

const NAMESPACE_ID = '0b5b2a8e-6f0a-4c1e-9d2a-1f7d3c4b5a69';
const USER = { id: 'gid://gitlab/User/7', name: 'Casey Wu', username: 'cwu', avatarUrl: null };
const OTHER_USER = { id: 'gid://gitlab/User/8', name: 'Drew Park', username: 'dpark' };

const grantResponse = ({ grantedRoleCount = 1, errors = [] } = {}) => ({
  data: {
    artifactRegistryRoleBulkGrant: {
      __typename: 'ArtifactRegistryRoleBulkGrantPayload',
      grantedRoleCount,
      errors,
    },
  },
});

const createEvent = () => ({ preventDefault: jest.fn() });

describe('OrganizationAccessInviteMembersModal', () => {
  let wrapper;
  let grantHandler;
  let lastHideEvent;
  // Like BModal, hide() emits a cancelable hide event, so onHide runs on the success path.
  const hideModal = jest.fn(function hide() {
    lastHideEvent = createEvent();
    this.$emit('hide', lastHideEvent);
  });

  const createComponent = ({ grant = jest.fn().mockResolvedValue(grantResponse()) } = {}) => {
    grantHandler = grant;
    wrapper = shallowMountExtended(InviteMembersModal, {
      apolloProvider: createMockApollo([[bulkGrantRoles, grantHandler]]),
      propsData: { resource: RESOURCES['artifact-registry'], resourceId: NAMESPACE_ID },
      stubs: {
        GlCard,
        GlFormGroup,
        GlSprintf,
        GlModal: stubComponent(GlModal, { methods: { hide: hideModal } }),
      },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findUsersSelect = () => wrapper.findComponent(OrganizationUsersSelect);
  const findError = () => wrapper.findComponent(GlAlert);
  const findRoleSelector = () => wrapper.findComponent(RoleSelector);
  const findUsersFormGroup = () => wrapper.findAllComponents(GlFormGroup).at(0);
  const findAccessSummary = () =>
    wrapper
      .findByTestId('access-summary')
      .findAll('li')
      .wrappers.map((item) => [item.findComponent(GlIcon).props('name'), item.text()]);
  const isInviteDisabled = () => findModal().props('actionPrimary').attributes.disabled;

  const selectUsers = async (users) => {
    findUsersSelect().vm.$emit('input', users);
    await nextTick();
  };
  const submit = async () => {
    const event = createEvent();
    findModal().vm.$emit('primary', event);
    await waitForPromises();
    return event;
  };
  const selectRole = async (value) => {
    findRoleSelector().vm.$emit('input', { value });
    await nextTick();
  };

  beforeEach(() => {
    hideModal.mockClear();
    createComponent();
  });

  it('renders the modal with its title and actions', () => {
    expect(findModal().props()).toMatchObject({
      modalId: 'organization-access-invite-members-modal',
      title: 'Invite members',
      actionPrimary: { text: 'Invite', attributes: { variant: 'confirm', disabled: true } },
      actionCancel: { text: 'Cancel', attributes: { disabled: false } },
    });
  });

  it('names the resource in the intro', () => {
    expect(findModal().find('p').text()).toBe("You're inviting members to Artifact Central.");
    expect(findModal().find('p strong').text()).toBe('Artifact Central');
  });

  it('labels the organization member picker', () => {
    expect(findUsersFormGroup().props('label')).toBe('GitLab usernames');
    expect(findUsersFormGroup().props('labelFor')).toBe('organization-access-invite-members-input');
    expect(findUsersSelect().props('toggleId')).toBe('organization-access-invite-members-input');
  });

  it('labels the role selector', () => {
    expect(wrapper.findAllComponents(GlFormGroup).at(1).props('labelFor')).toBe(
      'organization-access-invite-members-role',
    );
    expect(findRoleSelector().props('toggleId')).toBe('organization-access-invite-members-role');
  });

  it('links to the roles help page and marks it as opening in a new tab', () => {
    const link = wrapper.findByTestId('what-are-roles-link');

    expect(link.text()).toContain('What are roles?');
    expect(link.find('.gl-sr-only').text()).toBe('(opens in a new tab)');
    expect(link.attributes()).toMatchObject({
      href: '/help/user/permissions',
      target: '_blank',
    });
  });

  it('lists the resource roles with their descriptions', () => {
    const items = [
      {
        value: 'ARTIFACT_ADMIN',
        text: 'Artifact Admin',
        description: 'Manage repository configuration and access.',
      },
      {
        value: 'ARTIFACT_MANAGER',
        text: 'Artifact Manager',
        description: 'Manage artifacts and repository configuration.',
      },
      {
        value: 'ARTIFACT_CONTRIBUTOR',
        text: 'Artifact Contributor',
        description: 'Publish artifacts (for example, CI jobs).',
      },
      {
        value: 'ARTIFACT_VIEWER',
        text: 'Artifact Viewer',
        description: 'Pull and browse artifacts.',
      },
    ];

    expect(findRoleSelector().props('roles')).toEqual({ formatted: items, flatten: items });
    expect(findRoleSelector().props('headerText')).toBe('Select a role');
  });

  it('selects Artifact Viewer and shows its access summary by default', () => {
    expect(findRoleSelector().props('value').value).toBe('ARTIFACT_VIEWER');
    expect(wrapper.findByTestId('access-summary').find('h3').text()).toBe('Permission summary');
    expect(findAccessSummary()).toEqual([
      ['check', 'View the list of artifacts and repositories in Artifact Central'],
      ['check', 'View artifact metadata (tags, versions, size, upload date)'],
      ['check', 'Download or pull artifacts (for example, Docker pulls or package installs)'],
      ['close', 'Push, upload, or delete artifacts'],
      ['close', 'Manage roles and settings'],
    ]);
  });

  it('labels the access summary icons for screen readers', async () => {
    await selectRole('ARTIFACT_MANAGER');
    const icons = wrapper.findByTestId('access-summary').findAllComponents(GlIcon);

    expect(icons.wrappers.map((icon) => icon.props('ariaLabel'))).toEqual([
      'Allowed',
      'Allowed',
      'Allowed',
      'Not allowed',
    ]);
  });

  it('says Artifact Manager configures repositories but cannot manage roles', async () => {
    await selectRole('ARTIFACT_MANAGER');

    expect(findAccessSummary()).toEqual([
      ['check', 'Everything an Artifact Contributor can do'],
      ['check', 'Delete artifacts'],
      ['check', 'Configure repositories'],
      ['close', 'Manage roles'],
    ]);
  });

  describe('when a different role is selected', () => {
    beforeEach(async () => {
      await selectRole('ARTIFACT_ADMIN');
    });

    it('updates the role and access summary', () => {
      expect(findRoleSelector().props('value').value).toBe('ARTIFACT_ADMIN');
      expect(findAccessSummary()).toEqual([
        ['check', 'Create and configure repositories'],
        ['check', 'Invite members and change their roles'],
        ['check', 'Remove members from Artifact Central'],
      ]);
    });
  });

  describe('when a user is picked', () => {
    beforeEach(async () => {
      await selectUsers([USER]);
    });

    it('enables Invite', () => {
      expect(isInviteDisabled()).toBe(false);
    });

    it('disables Invite again when the picker is emptied', async () => {
      await selectUsers([]);

      expect(isInviteDisabled()).toBe(true);
    });

    describe('when Invite is clicked', () => {
      let event;

      beforeEach(async () => {
        await selectUsers([USER, OTHER_USER]);
        await selectRole('ARTIFACT_CONTRIBUTOR');
        event = await submit();
      });

      it('keeps the modal open while the grant runs', () => {
        expect(event.preventDefault).toHaveBeenCalled();
      });

      it('grants the role to each user on the resource', () => {
        expect(grantHandler).toHaveBeenCalledWith({
          assignments: [
            { assigneeId: USER.id, resourceId: NAMESPACE_ID, role: 'ARTIFACT_CONTRIBUTOR' },
            { assigneeId: OTHER_USER.id, resourceId: NAMESPACE_ID, role: 'ARTIFACT_CONTRIBUTOR' },
          ],
        });
      });

      it('emits invite with the users and role, then closes', () => {
        expect(wrapper.emitted('invite')).toEqual([
          [{ users: [USER, OTHER_USER], role: 'ARTIFACT_CONTRIBUTOR' }],
        ]);
        expect(hideModal).toHaveBeenCalled();
        expect(lastHideEvent.preventDefault).not.toHaveBeenCalled();
      });
    });

    it('shows a loading Invite button while the grant runs', async () => {
      createComponent({ grant: jest.fn(() => new Promise(() => {})) });
      await selectUsers([USER]);
      findModal().vm.$emit('primary', createEvent());
      await nextTick();

      expect(findModal().props('actionPrimary').attributes.loading).toBe(true);
    });

    describe('while the grant runs', () => {
      let resolveGrant;

      beforeEach(async () => {
        createComponent({
          grant: jest.fn(
            () =>
              new Promise((resolve) => {
                resolveGrant = resolve;
              }),
          ),
        });
        await selectUsers([USER]);
        findModal().vm.$emit('primary', createEvent());
        await nextTick();
      });

      it('disables Cancel', () => {
        expect(findModal().props('actionCancel').attributes.disabled).toBe(true);
      });

      it('blocks closing the modal', () => {
        const event = createEvent();
        findModal().vm.$emit('hide', event);

        expect(event.preventDefault).toHaveBeenCalled();
      });

      it('ignores a second Invite click', async () => {
        findModal().vm.$emit('primary', createEvent());
        await nextTick();

        expect(grantHandler).toHaveBeenCalledTimes(1);
      });

      it('allows closing again once the grant fails', async () => {
        resolveGrant(grantResponse({ errors: ['Last Artifact Admin'] }));
        await waitForPromises();
        const event = createEvent();
        findModal().vm.$emit('hide', event);

        expect(event.preventDefault).not.toHaveBeenCalled();
        expect(findModal().props('actionCancel').attributes.disabled).toBe(false);
      });
    });

    it('allows closing the modal when no grant is running', () => {
      const event = createEvent();
      findModal().vm.$emit('hide', event);

      expect(event.preventDefault).not.toHaveBeenCalled();
    });

    describe('when the service returns several errors', () => {
      beforeEach(async () => {
        createComponent({
          grant: jest
            .fn()
            .mockResolvedValue(
              grantResponse({ errors: ['User not found', 'Last Artifact Admin'] }),
            ),
        });
        await selectUsers([USER, OTHER_USER]);
        await submit();
      });

      it('shows every error', () => {
        expect(findError().text()).toContain('User not found');
        expect(findError().text()).toContain('Last Artifact Admin');
      });
    });

    describe('when the service returns newline-joined errors', () => {
      const errors = 'A user can hold only one role per resource.\nUser 1 on Project A';

      beforeEach(async () => {
        createComponent({
          grant: jest.fn().mockResolvedValue(grantResponse({ errors: [errors] })),
        });
        await selectUsers([USER, OTHER_USER]);
        await submit();
      });

      it('keeps each line on its own line', () => {
        expect(findError().text()).toBe(errors);
        expect(findError().findAll('li')).toHaveLength(0);
      });
    });

    describe.each`
      case                              | grant                                                                                    | message
      ${'the service returns an error'} | ${() => jest.fn().mockResolvedValue(grantResponse({ errors: ['Last Artifact Admin'] }))} | ${'Last Artifact Admin'}
      ${'the request fails'}            | ${() => jest.fn().mockRejectedValue(new Error('Network error'))}                         | ${'Members could not be invited. Try again.'}
    `('when $case', ({ grant, message }) => {
      beforeEach(async () => {
        createComponent({ grant: grant() });
        await selectUsers([USER]);
        await submit();
      });

      it('shows the error in the modal and stays open', () => {
        expect(findError().text()).toBe(message);
        expect(wrapper.emitted('invite')).toBeUndefined();
        expect(hideModal).not.toHaveBeenCalled();
      });

      it('clears the error when the modal is hidden', async () => {
        findModal().vm.$emit('hidden');
        await nextTick();

        expect(findError().exists()).toBe(false);
      });

      it('clears the error when Invite is clicked again', async () => {
        grantHandler.mockReturnValue(new Promise(() => {}));
        findModal().vm.$emit('primary', createEvent());
        await nextTick();

        expect(findError().exists()).toBe(false);
      });
    });

    describe('when the modal is hidden', () => {
      beforeEach(async () => {
        await selectRole('ARTIFACT_ADMIN');
        findModal().vm.$emit('hidden');
        await nextTick();
      });

      it('resets the users and role', () => {
        expect(isInviteDisabled()).toBe(true);
        expect(findRoleSelector().props('value').value).toBe('ARTIFACT_VIEWER');
      });
    });
  });
});
