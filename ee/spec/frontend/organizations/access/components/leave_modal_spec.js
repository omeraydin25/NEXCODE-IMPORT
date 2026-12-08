import { GlModal } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import LeaveModal from 'ee/organizations/access/components/leave_modal.vue';
import revokeRole from 'ee/organizations/access/graphql/mutations/revoke_role.mutation.graphql';

Vue.use(VueApollo);

const NAMESPACE_ID = '0b5b2a8e-6f0a-4c1e-9d2a-1f7d3c4b5a69';

const resource = { key: 'artifact-registry', label: 'Artifact Registry' };

const member = {
  assignee: { id: 'gid://gitlab/User/5', name: 'Jordan Kim', username: 'jkim' },
  role: 'ARTIFACT_VIEWER',
};

const revokeResponse = (errors = []) => ({
  data: {
    artifactRegistryRoleRevoke: { __typename: 'ArtifactRegistryRoleRevokePayload', errors },
  },
});

describe('OrganizationAccessLeaveModal', () => {
  let wrapper;
  let revokeHandler;

  const createComponent = ({
    props = {},
    revoke = jest.fn().mockResolvedValue(revokeResponse()),
  } = {}) => {
    revokeHandler = revoke;
    wrapper = shallowMountExtended(LeaveModal, {
      apolloProvider: createMockApollo([[revokeRole, revokeHandler]]),
      propsData: { resource, resourceId: NAMESPACE_ID, member, ...props },
    });
  };

  const findModal = () => wrapper.findComponent(GlModal);
  const findError = () => wrapper.findByTestId('leave-error');
  const primaryAttributes = () => findModal().props('actionPrimary').attributes;
  const submit = async () => {
    const event = { preventDefault: jest.fn() };

    findModal().vm.$emit('primary', event);
    await waitForPromises();

    return event;
  };

  it('hides the modal when there is no member', () => {
    createComponent({ props: { member: null } });

    expect(findModal().props('visible')).toBe(false);
  });

  describe('when a member is set', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the modal with the resource in the title and body', () => {
      expect(findModal().props()).toMatchObject({
        visible: true,
        title: 'Leave "Artifact Registry"',
        actionPrimary: { text: 'Leave', attributes: { variant: 'danger', loading: false } },
        actionCancel: { text: 'Cancel' },
      });
      expect(findModal().text()).toBe('Are you sure you want to leave "Artifact Registry"?');
    });

    it('emits close when hidden', () => {
      findModal().vm.$emit('hidden');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    describe('when Leave is clicked', () => {
      let event;

      beforeEach(async () => {
        event = await submit();
      });

      it('keeps the modal open until the revoke finishes', () => {
        expect(event.preventDefault).toHaveBeenCalled();
      });

      it("revokes the user's own role on the registry namespace", () => {
        expect(revokeHandler).toHaveBeenCalledWith({
          assigneeId: 'gid://gitlab/User/5',
          resourceId: NAMESPACE_ID,
        });
      });

      it('emits leave with the member', () => {
        expect(wrapper.emitted('leave')).toEqual([[{ member }]]);
      });

      it('lets the modal close after the revoke succeeds', () => {
        const hideEvent = { preventDefault: jest.fn() };

        findModal().vm.$emit('hide', hideEvent);

        expect(hideEvent.preventDefault).not.toHaveBeenCalled();
      });
    });
  });

  describe('while the revoke runs', () => {
    beforeEach(async () => {
      createComponent({ revoke: jest.fn().mockReturnValue(new Promise(() => {})) });
      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();
    });

    it('shows Leave as loading', () => {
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

    it('ignores a second click on Leave', async () => {
      findModal().vm.$emit('primary', { preventDefault: jest.fn() });
      await nextTick();

      expect(revokeHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe.each`
    description                      | revoke                                                                                             | message
    ${'the revoke returns an error'} | ${() => jest.fn().mockResolvedValue(revokeResponse(['At least one Artifact Admin is required.']))} | ${'At least one Artifact Admin is required.'}
    ${'the request fails'}           | ${() => jest.fn().mockRejectedValue(new Error('Network error'))}                                   | ${'You could not leave. Try again.'}
  `('when $description', ({ revoke, message }) => {
    beforeEach(async () => {
      createComponent({ revoke: revoke() });
      await submit();
    });

    it('shows the error in the modal', () => {
      expect(findError().text()).toBe(message);
    });

    it('does not emit leave', () => {
      expect(wrapper.emitted('leave')).toBeUndefined();
    });

    it('stops loading', () => {
      expect(primaryAttributes().loading).toBe(false);
    });

    it('clears the error when the modal opens for another member', async () => {
      await wrapper.setProps({ member: null });

      expect(findError().exists()).toBe(false);
    });
  });
});
