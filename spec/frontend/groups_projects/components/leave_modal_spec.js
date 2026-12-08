import { GlModal } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import LeaveModal from '~/groups_projects/components/leave_modal.vue';
import { RESOURCE_TYPES } from '~/groups_projects/constants';
import waitForPromises from 'helpers/wait_for_promises';
import { renderLeaveSuccessToast as renderGroupLeaveSuccessToast } from '~/vue_shared/components/groups_list/utils';
import { renderLeaveSuccessToast as renderProjectLeaveSuccessToast } from '~/vue_shared/components/projects_list/utils';
import { createAlert } from '~/alert';
import { deleteGroupMember } from '~/api/groups_api';
import { deleteProjectMember } from '~/api/projects_api';
import { groups } from 'jest/vue_shared/components/groups_list/mock_data';
import { projects } from 'jest/vue_shared/components/projects_list/mock_data';

jest.mock('~/vue_shared/components/groups_list/utils', () => ({
  ...jest.requireActual('~/vue_shared/components/groups_list/utils'),
  renderLeaveSuccessToast: jest.fn(),
}));
jest.mock('~/vue_shared/components/projects_list/utils', () => ({
  ...jest.requireActual('~/vue_shared/components/projects_list/utils'),
  renderLeaveSuccessToast: jest.fn(),
}));
jest.mock('~/alert');
jest.mock('~/api/groups_api');
jest.mock('~/api/projects_api');

describe('LeaveModal', () => {
  let wrapper;

  const userId = 1;
  const [group] = groups;
  const [project] = projects;

  const createComponent = ({ props = {} } = {}) => {
    window.gon.current_user_id = userId;
    wrapper = shallowMountExtended(LeaveModal, {
      propsData: props,
    });
  };

  const findGlModal = () => wrapper.findComponent(GlModal);
  const firePrimaryEvent = () => findGlModal().vm.$emit('primary', { preventDefault: jest.fn() });

  describe.each`
    resourceType              | resource   | displayName                  | primaryText        | deleteMember           | renderLeaveSuccessToast
    ${RESOURCE_TYPES.GROUP}   | ${group}   | ${group.fullName}            | ${'Leave group'}   | ${deleteGroupMember}   | ${renderGroupLeaveSuccessToast}
    ${RESOURCE_TYPES.PROJECT} | ${project} | ${project.nameWithNamespace} | ${'Leave project'} | ${deleteProjectMember} | ${renderProjectLeaveSuccessToast}
  `(
    'when resourceType is $resourceType',
    ({
      resourceType,
      resource,
      displayName,
      primaryText,
      deleteMember,
      renderLeaveSuccessToast,
    }) => {
      beforeEach(() => {
        createComponent({ props: { resourceType, resource } });
      });

      it('renders GlModal with correct props', () => {
        expect(findGlModal().props()).toMatchObject({
          visible: false,
          modalId: expect.stringContaining('leave-modal-'),
          title: `Are you sure you want to leave "${displayName}"?`,
          actionPrimary: {
            text: primaryText,
            attributes: {
              variant: 'danger',
            },
          },
          actionCancel: {
            text: 'Cancel',
          },
        });
      });

      describe('when leave is confirmed', () => {
        describe('when API call is successful', () => {
          it('deletes member, properly sets loading state, and emits success event', async () => {
            deleteMember.mockResolvedValueOnce();

            await firePrimaryEvent();

            expect(deleteMember).toHaveBeenCalledWith(resource.id, userId);
            expect(findGlModal().props('actionPrimary').attributes.loading).toEqual(true);

            await waitForPromises();

            expect(findGlModal().props('actionPrimary').attributes.loading).toEqual(false);
            expect(wrapper.emitted('success')).toEqual([[]]);
            expect(renderLeaveSuccessToast).toHaveBeenCalledWith(resource);
            expect(createAlert).not.toHaveBeenCalled();
          });
        });

        describe('when API call is not successful', () => {
          const error = new Error();

          it('deletes member, properly sets loading state, and shows error alert', async () => {
            deleteMember.mockRejectedValue(error);

            await firePrimaryEvent();

            expect(deleteMember).toHaveBeenCalledWith(resource.id, userId);
            expect(findGlModal().props('actionPrimary').attributes.loading).toEqual(true);

            await waitForPromises();

            expect(findGlModal().props('actionPrimary').attributes.loading).toEqual(false);
            expect(wrapper.emitted('success')).toBeUndefined();
            expect(renderLeaveSuccessToast).not.toHaveBeenCalled();
            expect(createAlert).toHaveBeenCalledWith({
              message: `An error occurred while leaving the ${resourceType}. Please refresh the page to try again.`,
              error,
              captureError: true,
            });
          });
        });
      });

      describe('when change is fired', () => {
        beforeEach(() => {
          findGlModal().vm.$emit('change', false);
        });

        it('emits change event with new visibility', () => {
          expect(wrapper.emitted('change')).toEqual([[false]]);
        });
      });
    },
  );

  describe('modal body', () => {
    it('renders group consequences', () => {
      createComponent({ props: { resourceType: RESOURCE_TYPES.GROUP, resource: group } });

      expect(findGlModal().text()).toContain('When you leave this group:');
      expect(findGlModal().text()).toContain('You lose access to all projects within this group.');
      expect(findGlModal().text()).toContain(
        'Your assigned issues and merge requests remain, but you cannot view or modify them.',
      );
      expect(findGlModal().text()).toContain('You need an invitation to rejoin.');
    });

    it('renders project consequences', () => {
      createComponent({ props: { resourceType: RESOURCE_TYPES.PROJECT, resource: project } });

      expect(findGlModal().text()).toContain('When you leave this project:');
      expect(findGlModal().text()).toContain(
        'You are no longer a project member and cannot contribute.',
      );
      expect(findGlModal().text()).toContain(
        'All the issues and merge requests that were assigned to you are unassigned.',
      );
    });
  });
});
