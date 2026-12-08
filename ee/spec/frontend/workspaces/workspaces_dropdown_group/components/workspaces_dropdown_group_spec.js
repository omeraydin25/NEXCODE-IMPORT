import VueApollo from 'vue-apollo';
import Vue, { nextTick } from 'vue';
import { cloneDeep } from 'lodash-es';
import Visibility from 'visibilityjs';
import { GlLoadingIcon, GlAlert, GlDisclosureDropdownGroup, GlSprintf } from '@gitlab/ui';
import { logError } from '~/lib/logger';
import { getSlotFunction } from '~/lib/utils/vue3compat/normalize_render';
import { TYPENAME_PROJECT } from '~/graphql_shared/constants';
import { convertToGraphQLId } from '~/graphql_shared/utils';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import WorkspacesDropdownGroup from 'ee/workspaces/dropdown_group/components/workspaces_dropdown_group.vue';
import WorkspaceDropdownItem from 'ee/workspaces/dropdown_group/components/workspace_dropdown_item.vue';
import userWorkspacesListQuery from 'ee/workspaces/common/graphql/queries/user_workspaces_list.query.graphql';
import {
  WORKSPACES_DROPDOWN_GROUP_PAGE_SIZE,
  WORKSPACE_STATES,
  WORKSPACE_DESIRED_STATES,
} from 'ee/workspaces/dropdown_group/constants';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import {
  USER_WORKSPACES_LIST_QUERY_EMPTY_RESULT,
  USER_WORKSPACES_LIST_QUERY_RESULT,
  PROJECT_ID,
  PROJECT_FULL_PATH,
} from '../../mock_data';

jest.mock('~/lib/logger');
jest.mock('visibilityjs', () => ({
  hidden: jest.fn().mockReturnValue(false),
  change: jest.fn().mockReturnValue('visibility-change-id'),
  unbind: jest.fn(),
}));

Vue.use(VueApollo);

describe('workspaces/dropdown_group/components/workspaces_dropdown_group.vue', () => {
  let wrapper;
  let mockApollo;
  let userWorkspacesListQueryHandler;
  let updateWorkspaceMutationMock;
  const newWorkspacePath = '/workspaces/create';
  const { bindInternalEventDocument } = useMockInternalEventsTracking();

  const UpdateWorkspaceMutationStub = {
    // Vue 3-style zero-arg render; opt out of @vue/compat's legacy
    // render-function emulation, which misclassifies it.
    compatConfig: { RENDER_FUNCTION: false },
    render() {
      return getSlotFunction(this)({ update: updateWorkspaceMutationMock });
    },
  };

  const buildMockApollo = () => {
    userWorkspacesListQueryHandler = jest
      .fn()
      .mockResolvedValueOnce(USER_WORKSPACES_LIST_QUERY_RESULT);

    mockApollo = createMockApollo([[userWorkspacesListQuery, userWorkspacesListQueryHandler]]);
  };
  const createWrapper = ({ propsData = {} } = {}) => {
    updateWorkspaceMutationMock = jest.fn();

    // noinspection JSCheckFunctionSignatures - TODO: Address in https://gitlab.com/gitlab-org/gitlab/-/issues/437600
    wrapper = shallowMountExtended(WorkspacesDropdownGroup, {
      apolloProvider: mockApollo,
      propsData: {
        projectId: PROJECT_ID,
        projectFullPath: PROJECT_FULL_PATH,
        newWorkspacePath,
        supportsWorkspaces: true,
        borderPosition: 'top',
        ...propsData,
      },
      stubs: {
        UpdateWorkspaceMutation: UpdateWorkspaceMutationStub,
        GlSprintf,
      },
    });
  };
  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findAllWorkspaceItems = () => wrapper.findAllComponents(WorkspaceDropdownItem);
  const findNoWorkspacesMessage = () => wrapper.findByTestId('no-workspaces-message');
  const findLoadingWorkspacesErrorMessage = () => wrapper.findComponent(GlAlert);
  const findUpdateWorkspaceErrorAlert = () => wrapper.findByTestId('update-workspace-error-alert');
  const findUpdateWorkspaceMutation = () => wrapper.findComponent(UpdateWorkspaceMutationStub);
  const findNewWorkspaceButton = () => wrapper.findComponentByTestId('new-workspace-button');

  beforeEach(() => {
    buildMockApollo();
  });

  it('passes through border-position property', () => {
    createWrapper({ propsData: { borderPosition: 'bottom' } });

    expect(wrapper.findComponent(GlDisclosureDropdownGroup).props().borderPosition).toBe('bottom');
  });

  describe('when loading data', () => {
    beforeEach(() => {
      createWrapper();
    });

    it('executes GraphQL query', () => {
      expect(userWorkspacesListQueryHandler).toHaveBeenCalledWith({
        first: WORKSPACES_DROPDOWN_GROUP_PAGE_SIZE,
        after: null,
        before: null,
        includeActualStates: [
          WORKSPACE_STATES.creationRequested,
          WORKSPACE_STATES.starting,
          WORKSPACE_STATES.running,
          WORKSPACE_STATES.stopping,
          WORKSPACE_STATES.stopped,
          WORKSPACE_STATES.terminating,
          WORKSPACE_STATES.failed,
          WORKSPACE_STATES.error,
          WORKSPACE_STATES.unknown,
        ],
        projectIds: [convertToGraphQLId(TYPENAME_PROJECT, 1)],
      });
    });

    it('renders loading icon', () => {
      expect(findLoadingIcon().exists()).toBe(true);
    });

    it('displays loading indicator', () => {
      expect(findLoadingIcon().exists()).toBe(true);
    });

    it('does not display no workspaces message', () => {
      expect(findNoWorkspacesMessage().exists()).toBe(false);
    });
  });

  describe('when user workspaces graphql query fails', () => {
    const error = new Error('Error message');

    beforeEach(async () => {
      userWorkspacesListQueryHandler.mockReset();
      userWorkspacesListQueryHandler.mockRejectedValueOnce(error);

      createWrapper();

      await waitForPromises();
    });

    it('logs error', () => {
      expect(logError).toHaveBeenCalledWith(error);
    });

    it('displays loading workspaces error message', () => {
      expect(findLoadingWorkspacesErrorMessage().props()).toMatchObject({
        dismissible: false,
        variant: 'danger',
      });
    });

    it('does not display workspaces', () => {
      expect(findAllWorkspaceItems()).toHaveLength(0);
    });

    it('does not display empty workspaces message', () => {
      expect(findNoWorkspacesMessage().exists()).toBe(false);
    });
  });

  describe('polling', () => {
    const buildResult = (states) => {
      const result = cloneDeep(USER_WORKSPACES_LIST_QUERY_RESULT);
      const { nodes } = result.data.currentUser.workspaces;
      result.data.currentUser.workspaces.nodes = states.map(([desiredState, actualState], i) => ({
        ...nodes[i % nodes.length],
        id: `gid://gitlab/RemoteDevelopment::Workspace/${i + 1}`,
        desiredState,
        actualState,
      }));
      return result;
    };
    const CHANGING_RESULT = buildResult([
      ['Running', 'Starting'],
      ['Stopped', 'Stopped'],
    ]);
    const SETTLED_RESULT = buildResult([
      ['Running', 'Running'],
      ['Stopped', 'Stopped'],
    ]);
    const advancePollInterval = async () => {
      jest.advanceTimersByTime(3000);
      await waitForPromises();
    };
    const setPageHidden = async (hidden) => {
      Visibility.hidden.mockReturnValue(hidden);
      Visibility.change.mock.calls.at(-1)[0]();
      await waitForPromises();
    };

    afterEach(() => {
      Visibility.hidden.mockReturnValue(false);
    });

    describe('when a workspace is changing state', () => {
      beforeEach(async () => {
        userWorkspacesListQueryHandler.mockReset();
        userWorkspacesListQueryHandler.mockResolvedValue(CHANGING_RESULT);
        createWrapper();
        await waitForPromises();
      });

      it('polls the workspaces list', async () => {
        await advancePollInterval();

        expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(2);
      });

      describe('when the page is hidden', () => {
        beforeEach(async () => {
          await setPageHidden(true);
        });

        it('stops polling', async () => {
          await advancePollInterval();

          expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(1);
        });

        describe('when the page is visible again', () => {
          beforeEach(async () => {
            await setPageHidden(false);
          });

          it('refetches the workspaces list', () => {
            expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(2);
          });

          it('resumes polling', async () => {
            await advancePollInterval();

            expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(3);
          });
        });
      });
    });

    describe('when every workspace has reached its desired state', () => {
      beforeEach(async () => {
        userWorkspacesListQueryHandler.mockReset();
        userWorkspacesListQueryHandler.mockResolvedValue(SETTLED_RESULT);
        createWrapper();
        await waitForPromises();
      });

      it('fetches the workspaces list once', async () => {
        await advancePollInterval();

        expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(1);
      });

      describe('when the page becomes visible after being hidden', () => {
        beforeEach(async () => {
          await setPageHidden(true);
          userWorkspacesListQueryHandler.mockReturnValue(new Promise(() => {}));
          await setPageHidden(false);
        });

        it('refetches the workspaces list', () => {
          expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(2);
        });

        it('keeps showing the current workspaces while refetching', () => {
          expect(findLoadingIcon().exists()).toBe(false);
          expect(findAllWorkspaceItems()).toHaveLength(2);
        });
      });

      describe('when the component is mounted again', () => {
        beforeEach(async () => {
          wrapper.destroy();
          userWorkspacesListQueryHandler.mockReturnValue(new Promise(() => {}));
          createWrapper();
          await waitForPromises();
        });

        it('shows the cached workspaces without a loading icon', () => {
          expect(findLoadingIcon().exists()).toBe(false);
          expect(findAllWorkspaceItems()).toHaveLength(2);
        });

        it('refetches the workspaces list', () => {
          expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(2);
        });
      });
    });

    describe('when a changing workspace settles', () => {
      beforeEach(async () => {
        userWorkspacesListQueryHandler.mockReset();
        userWorkspacesListQueryHandler
          .mockResolvedValueOnce(CHANGING_RESULT)
          .mockResolvedValue(SETTLED_RESULT);
        createWrapper();
        await waitForPromises();
        await advancePollInterval();
      });

      it('stops polling', async () => {
        await advancePollInterval();

        expect(userWorkspacesListQueryHandler).toHaveBeenCalledTimes(2);
      });
    });

    describe('when the component is destroyed', () => {
      beforeEach(async () => {
        createWrapper();
        await waitForPromises();
        wrapper.destroy();
      });

      it('removes the visibility listener', () => {
        expect(Visibility.unbind).toHaveBeenCalledWith('visibility-change-id');
      });
    });
  });

  describe('when user has workspaces', () => {
    beforeEach(async () => {
      userWorkspacesListQueryHandler.mockReset();
      userWorkspacesListQueryHandler.mockResolvedValueOnce(USER_WORKSPACES_LIST_QUERY_RESULT);

      createWrapper();

      await waitForPromises();
    });

    it('does not display loading indicator', () => {
      expect(findLoadingIcon().exists()).toBe(false);
    });

    it('displays workspaces dropdown items', () => {
      const { nodes: workspaces } = USER_WORKSPACES_LIST_QUERY_RESULT.data.currentUser.workspaces;

      workspaces.forEach((workspace, index) => {
        expect(findAllWorkspaceItems().at(index).props().workspace).toEqual(workspace);
      });
    });

    it('does not display no workspaces message', () => {
      expect(findNoWorkspacesMessage().exists()).toBe(false);
    });

    it('does not display error message', () => {
      expect(findLoadingWorkspacesErrorMessage().exists()).toBe(false);
    });

    describe('when a workspace item emits "update-workspace" event', () => {
      it('calls the update method provided by the WorkspaceUpdateMutation component', () => {
        const { nodes: workspaces } = USER_WORKSPACES_LIST_QUERY_RESULT.data.currentUser.workspaces;
        const eventPayload = { desiredState: WORKSPACE_DESIRED_STATES.running };

        findAllWorkspaceItems().at(0).vm.$emit('update-workspace', eventPayload);

        expect(updateWorkspaceMutationMock).toHaveBeenCalledWith(workspaces[0].id, eventPayload);
      });
    });
  });

  describe('when executing the update workspace mutation fails', () => {
    const error = 'error message';

    beforeEach(async () => {
      createWrapper();

      findUpdateWorkspaceMutation().vm.$emit('update-failed', { error });

      await nextTick();
    });

    it('displays error message', () => {
      expect(findUpdateWorkspaceErrorAlert().text()).toContain(error);
    });

    describe('when the update workspace mutation succeeds after failing', () => {
      it('hides the previous error message', async () => {
        expect(findUpdateWorkspaceErrorAlert().exists()).toBe(true);

        findUpdateWorkspaceMutation().vm.$emit('update-succeed');

        await nextTick();

        expect(findUpdateWorkspaceErrorAlert().exists()).toBe(false);
      });
    });
  });

  describe('when user does not have workspaces', () => {
    beforeEach(async () => {
      userWorkspacesListQueryHandler.mockReset();
      userWorkspacesListQueryHandler.mockResolvedValueOnce(USER_WORKSPACES_LIST_QUERY_EMPTY_RESULT);

      createWrapper();

      await waitForPromises();
    });

    it('does not display loading indicator', () => {
      expect(findLoadingIcon().exists()).toBe(false);
    });

    it('displays no workspaces message', () => {
      expect(findNoWorkspacesMessage().exists()).toBe(true);
    });

    it('does not display error message', () => {
      expect(findLoadingWorkspacesErrorMessage().exists()).toBe(false);
    });
  });

  describe('when does not support workspaces', () => {
    beforeEach(async () => {
      createWrapper({ propsData: { supportsWorkspaces: false } });

      await waitForPromises();
    });

    it('does not execute GraphQL query', () => {
      expect(userWorkspacesListQueryHandler).not.toHaveBeenCalled();
    });

    it('does not display New Workspace button', () => {
      expect(findNewWorkspaceButton().exists()).toBe(false);
    });

    it('displays "no workspaces support" message', () => {
      expect(wrapper.text()).toContain(
        'No agents available to create workspaces. Please consult Workspaces documentation',
      );
    });

    it('shows a link to the troubleshooting page', () => {
      expect(wrapper.findByTestId('workspaces-troubleshooting-doc-link').attributes('href')).toBe(
        '/help/user/workspace/workspaces_troubleshooting.html',
      );
    });
  });

  describe('when supports workspaces', () => {
    beforeEach(async () => {
      createWrapper({ propsData: { supportsWorkspaces: true } });

      await waitForPromises();
    });

    it('displays "New Workspace" button', () => {
      expect(findNewWorkspaceButton().attributes().href).toBe(
        `${newWorkspacePath}?project=${encodeURIComponent(PROJECT_FULL_PATH)}`,
      );
    });

    it('calls trackEvent method when clicked on "New Workspace" button', () => {
      const { trackEventSpy } = bindInternalEventDocument(wrapper.element);
      findNewWorkspaceButton().vm.$emit('click');

      expect(trackEventSpy).toHaveBeenCalledWith('click_new_workspace_button', {}, undefined);
    });

    describe('when gitRef property is provided', () => {
      beforeEach(async () => {
        createWrapper({ propsData: { supportsWorkspaces: true, gitRef: 'v1.0.0' } });

        await waitForPromises();
      });

      it('generates a new workspace link button that contains the gitref', () => {
        expect(findNewWorkspaceButton().attributes().href).toBe(
          `${newWorkspacePath}?project=${encodeURIComponent(PROJECT_FULL_PATH)}&gitRef=v1.0.0`,
        );
      });
    });

    it('does not display "no workspaces support" message', () => {
      expect(wrapper.text()).not.toContain(
        'No agents available to create workspaces. Please consult Workspaces documentation',
      );
    });
  });
});
