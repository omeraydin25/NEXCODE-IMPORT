import { GlAlert, GlAvatarLabeled, GlAvatarLink, GlDrawer, GlIcon } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import RoleDetailsDrawer from 'ee/organizations/access/components/role_details_drawer.vue';
import grantRole from 'ee/organizations/access/graphql/mutations/grant_role.mutation.graphql';
import RoleSelector from '~/members/components/role_selector.vue';

Vue.use(VueApollo);

const NAMESPACE_ID = '0b5b2a8e-6f0a-4c1e-9d2a-1f7d3c4b5a69';

const grantResponse = (errors = []) => ({
  data: {
    artifactRegistryRoleGrant: { __typename: 'ArtifactRegistryRoleGrantPayload', errors },
  },
});

const resource = {
  key: 'artifact-registry',
  label: 'Artifact Registry',
  roles: [
    {
      value: 'ARTIFACT_ADMIN',
      text: 'Artifact Admin',
      description: 'Manage repository configuration and access.',
      detailedDescription: 'View, create, and delete repositories.',
      accessSummary: [{ text: 'Create and configure repositories', allowed: true }],
    },
    {
      value: 'ARTIFACT_VIEWER',
      text: 'Artifact Viewer',
      description: 'Pull and browse artifacts.',
      detailedDescription: 'Browse repositories and pull artifacts. Cannot publish or delete.',
      accessSummary: [
        { text: 'Download or pull artifacts', allowed: true },
        { text: 'Push, upload, or delete artifacts', allowed: false },
      ],
    },
  ],
};

const member = {
  assignee: {
    id: 'gid://gitlab/User/5',
    name: 'Jordan Kim',
    username: 'jkim',
    avatarUrl: '/avatar.png',
    webPath: '/jkim',
  },
  role: 'ARTIFACT_VIEWER',
  createdAt: '2026-09-01T00:00:00Z',
};

describe('OrganizationAccessRoleDetailsDrawer', () => {
  let wrapper;
  let grantHandler;

  const createComponent = ({
    props = {},
    grant = jest.fn().mockResolvedValue(grantResponse()),
  } = {}) => {
    grantHandler = grant;
    wrapper = mountExtended(RoleDetailsDrawer, {
      apolloProvider: createMockApollo([[grantRole, grantHandler]]),
      propsData: { resource, member, resourceId: NAMESPACE_ID, ...props },
    });
  };

  const findDrawer = () => wrapper.findComponent(GlDrawer);
  const findRoleSelector = () => wrapper.findComponent(RoleSelector);
  const findUpdateButton = () => wrapper.findComponentByTestId('update-role-button');
  const findCancelButton = () => wrapper.findComponentByTestId('cancel-button');
  const findDescription = () => wrapper.findByTestId('drawer-role-description');
  const findSummaryItems = () => wrapper.findByTestId('drawer-permission-summary').findAll('li');
  const summaryItems = () =>
    findSummaryItems().wrappers.map((item) => {
      const icon = item.findComponent(GlIcon);
      return [icon.props('name'), icon.attributes('aria-label'), item.text()];
    });
  const findError = () => wrapper.findComponent(GlAlert);

  const selectRole = async (value) => {
    findRoleSelector().vm.$emit(
      'input',
      resource.roles.find((role) => role.value === value),
    );
    await nextTick();
  };

  describe('when there is no member', () => {
    beforeEach(() => {
      createComponent({ props: { member: null } });
    });

    it('does not render the drawer', () => {
      expect(findDrawer().exists()).toBe(false);
    });
  });

  describe('when a member is selected after mount', () => {
    beforeEach(async () => {
      wrapper = mountExtended(RoleDetailsDrawer, {
        propsData: { resource, member: null, resourceId: NAMESPACE_ID },
        attachTo: document.body,
      });
      await wrapper.setProps({ member });
      await nextTick();
    });

    it('moves focus to the title', () => {
      expect(document.activeElement).toBe(wrapper.find('h2').element);
    });

    it('does not move focus when another member is selected while open', async () => {
      const other = document.createElement('button');
      document.body.appendChild(other);
      other.focus();

      await wrapper.setProps({ member: { ...member, assignee: { ...member.assignee, id: 99 } } });
      await nextTick();

      expect(document.activeElement).toBe(other);
      other.remove();
    });
  });

  describe('when the member role is not in the resource roles', () => {
    beforeEach(() => {
      createComponent({ props: { member: { ...member, role: 'UNKNOWN_ROLE' } } });
    });

    it('does not render the description or permission summary', () => {
      expect(findDescription().exists()).toBe(false);
      expect(wrapper.findByTestId('drawer-permission-summary').exists()).toBe(false);
      expect(wrapper.text()).not.toContain('Permission summary');
      expect(wrapper.findByTestId('view-permissions-button').exists()).toBe(false);
    });
  });

  describe('when a member is set', () => {
    beforeEach(() => {
      createComponent();
    });

    it('opens the drawer with the title', () => {
      expect(findDrawer().props('open')).toBe(true);
      expect(findDrawer().text()).toContain('Role details');
    });

    it('names the drawer by its title', () => {
      const title = wrapper.find('h2');

      expect(findDrawer().attributes('aria-labelledby')).toBe(title.attributes('id'));
    });

    it('renders the account avatar, name, and username linked to the user', () => {
      expect(wrapper.findComponent(GlAvatarLink).attributes('href')).toBe('/jkim');
      expect(wrapper.findComponent(GlAvatarLabeled).props()).toMatchObject({
        size: 48,
        src: '/avatar.png',
        label: 'Jordan Kim',
        subLabel: '@jkim',
      });
    });

    it('renders the role selector with the resource roles and the member role', () => {
      const items = [
        {
          value: 'ARTIFACT_ADMIN',
          text: 'Artifact Admin',
          description: 'Manage repository configuration and access.',
        },
        {
          value: 'ARTIFACT_VIEWER',
          text: 'Artifact Viewer',
          description: 'Pull and browse artifacts.',
        },
      ];

      expect(findRoleSelector().props('roles')).toEqual({ formatted: items, flatten: items });
      expect(findRoleSelector().props('value').value).toBe('ARTIFACT_VIEWER');
    });

    it('labels the role selector with the Role heading', () => {
      const toggleId = 'organization-access-role-details-role-toggle';

      expect(findRoleSelector().props('toggleId')).toBe(toggleId);
      expect(wrapper.find(`label[for="${toggleId}"]`).text()).toBe('Role');
    });

    it('renders the detailed role description', () => {
      expect(findDescription().text()).toBe(
        'Browse repositories and pull artifacts. Cannot publish or delete.',
      );
    });

    it('renders the permission summary with allowed and not allowed icons', () => {
      expect(wrapper.text()).toContain('Permission summary');
      expect(summaryItems()).toEqual([
        ['check', 'Allowed', 'Download or pull artifacts'],
        ['close', 'Not allowed', 'Push, upload, or delete artifacts'],
      ]);
    });

    it('renders the View permissions link', () => {
      const button = wrapper.findByTestId('view-permissions-button');

      expect(button.text()).toContain('View permissions');
      expect(button.find('.gl-sr-only').text()).toBe('(opens in a new tab)');
      expect(button.attributes()).toMatchObject({
        href: '/help/user/permissions',
        target: '_blank',
      });
    });

    it('disables Update role until a different role is selected', () => {
      expect(findUpdateButton().props('disabled')).toBe(true);
      expect(findCancelButton().text()).toBe('Cancel');
    });

    it('emits close on Cancel', async () => {
      await findCancelButton().trigger('click');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    it('emits close when the drawer closes', () => {
      findDrawer().vm.$emit('close');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });
  });

  describe('when a different role is selected', () => {
    beforeEach(async () => {
      createComponent();
      await selectRole('ARTIFACT_ADMIN');
    });

    it('shows the selected role description and permission summary', () => {
      expect(findDescription().text()).toBe('View, create, and delete repositories.');
      expect(summaryItems()).toEqual([['check', 'Allowed', 'Create and configure repositories']]);
    });

    it('enables Update role', () => {
      expect(findUpdateButton().text()).toBe('Update role');
      expect(findUpdateButton().props('disabled')).toBe(false);
    });

    describe('when Update role is clicked', () => {
      beforeEach(async () => {
        await findUpdateButton().trigger('click');
      });

      it('shows a loading Update role button and disables Cancel', () => {
        expect(findUpdateButton().props('loading')).toBe(true);
        expect(findCancelButton().props('disabled')).toBe(true);
      });

      it('grants the new role on the resource, replacing the old one', async () => {
        await waitForPromises();

        expect(grantHandler).toHaveBeenCalledWith({
          assigneeId: 'gid://gitlab/User/5',
          resourceId: NAMESPACE_ID,
          role: 'ARTIFACT_ADMIN',
        });
      });

      it('emits update-role with the member and role, then close', async () => {
        await waitForPromises();

        expect(wrapper.emitted('update-role')).toEqual([[{ member, role: 'ARTIFACT_ADMIN' }]]);
        expect(wrapper.emitted('close')).toHaveLength(1);
        expect(findUpdateButton().props('loading')).toBe(false);
      });
    });

    describe.each`
      case                              | grant                                                                                     | message
      ${'the service returns an error'} | ${() => jest.fn().mockResolvedValue(grantResponse(['Keep at least one Artifact Admin']))} | ${'Keep at least one Artifact Admin'}
      ${'the request fails'}            | ${() => jest.fn().mockRejectedValue(new Error('Network error'))}                          | ${'The role could not be updated. Try again.'}
    `('when $case', ({ grant, message }) => {
      beforeEach(async () => {
        createComponent({ grant: grant() });
        await selectRole('ARTIFACT_ADMIN');
        await findUpdateButton().trigger('click');
        await waitForPromises();
      });

      it('shows the error in the drawer and keeps it open', () => {
        expect(findError().text()).toBe(message);
        expect(wrapper.emitted('update-role')).toBeUndefined();
        expect(wrapper.emitted('close')).toBeUndefined();
      });

      it('keeps the selected role so the user can retry', () => {
        expect(findRoleSelector().props('value').value).toBe('ARTIFACT_ADMIN');
      });
    });

    it('disables Update role after the member role is saved', async () => {
      await wrapper.setProps({ member: { ...member, role: 'ARTIFACT_ADMIN' } });

      expect(findRoleSelector().props('value').value).toBe('ARTIFACT_ADMIN');
      expect(findUpdateButton().props('disabled')).toBe(true);
    });

    it('keeps the selection when the parent passes a copy of the same member', async () => {
      await wrapper.setProps({ member: { ...member } });

      expect(findRoleSelector().props('value').value).toBe('ARTIFACT_ADMIN');
      expect(findUpdateButton().props('disabled')).toBe(false);
    });

    it('resets the selection when another member is opened', async () => {
      await wrapper.setProps({
        member: {
          ...member,
          assignee: { ...member.assignee, id: 'gid://gitlab/User/1' },
        },
      });

      expect(findRoleSelector().props('value').value).toBe('ARTIFACT_VIEWER');
      expect(findUpdateButton().props('disabled')).toBe(true);
    });
  });
});
