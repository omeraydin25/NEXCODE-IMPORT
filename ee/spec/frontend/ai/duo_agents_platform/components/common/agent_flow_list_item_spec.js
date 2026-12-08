import { GlLink, hideGlTooltip, showGlTooltip } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import { useConfigurePathHelpers } from 'helpers/configure_path_helpers';
import AgentFlowListItem from 'ee/ai/duo_agents_platform/components/common/agent_flow_list_item.vue';
import AgentStatusIcon from 'ee/ai/shared/widgets/agent_status_icon.vue';
import { AGENTS_PLATFORM_SHOW_ROUTE } from 'ee/ai/duo_agents_platform/router/constants';
import { getTimeago } from '~/lib/utils/datetime/timeago_utility';
import {
  formatAgentFlowTitle,
  formatAgentStatus,
  formatAgentStatusDescription,
  getFailureCause,
} from 'ee/ai/duo_agents_platform/utils';

jest.mock('~/lib/utils/datetime/timeago_utility');
jest.mock('ee/ai/duo_agents_platform/utils', () => ({
  formatAgentFlowTitle: jest.fn(),
  formatAgentFlowTitleTooltip: jest.requireActual('ee/ai/duo_agents_platform/utils')
    .formatAgentFlowTitleTooltip,
  formatAgentStatus: jest.fn(),
  formatAgentStatusDescription: jest.fn(),
  getFailureCause: jest.fn(),
}));

describe('AgentFlowListItem', () => {
  let wrapper;

  useConfigurePathHelpers();

  const mockTimeago = { format: jest.fn() };
  const mockRouterPush = jest.fn();

  const mockItem = {
    id: 'gid://gitlab/DuoWorkflow::Workflow/1',
    title: 'Custom generated title',
    status: 'FINISHED',
    humanStatus: 'finished',
    updatedAt: '2024-01-01T00:00:00Z',
    workflowDefinition: 'software_development',
    webPath: '/group/project/-/automate/agent-sessions/1',
    project: {
      id: 'gid://gitlab/Project/1',
      name: 'Test Project',
      fullPath: 'group/project',
    },
  };

  beforeEach(() => {
    formatAgentStatus.mockReturnValue('Finished');
    formatAgentStatusDescription.mockReturnValue('The session finished its work.');
    formatAgentFlowTitle.mockReturnValue('Custom generated title');
    getFailureCause.mockReturnValue(null);
    getTimeago.mockReturnValue(mockTimeago);
    mockTimeago.format.mockReturnValue('2 days ago');
    mockRouterPush.mockClear();
  });

  const findLink = () => wrapper.findComponent(GlLink);
  const findStatusIcon = () => wrapper.findComponent(AgentStatusIcon);
  const findItemTitle = () => wrapper.findByTestId('item-title');
  const findItemStatus = () => wrapper.findByTestId('item-status');
  const findUpdatedAt = () => wrapper.findByTestId('item-updated-date');
  const findItemProject = () => wrapper.findByTestId('item-project');
  const findFailureCause = () => wrapper.findByTestId('item-failure-cause');

  const createWrapper = (props = {}, { glFeatures = {} } = {}) => {
    wrapper = shallowMountExtended(AgentFlowListItem, {
      propsData: {
        item: mockItem,
        ...props,
      },
      provide: { glFeatures },
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      mocks: {
        $router: { push: mockRouterPush },
      },
    });
  };

  beforeEach(() => {
    createWrapper();
  });

  it('renders the link with a real href to the session page', () => {
    expect(findLink().exists()).toBe(true);
    expect(findLink().attributes('href')).toBe('/group/project/-/automate/agent-sessions/1');
  });

  describe('when the session belongs to a group', () => {
    const groupSessionUrl = '/groups/gitlab-duo/-/automate/agent-sessions/1';
    const groupItem = { ...mockItem, project: null, webPath: groupSessionUrl };

    describe('when dapGroupSessionLinks is enabled', () => {
      beforeEach(() => {
        createWrapper({ item: groupItem }, { glFeatures: { dapGroupSessionLinks: true } });
      });

      it('renders the link with the group session URL', () => {
        expect(findLink().attributes('href')).toBe(groupSessionUrl);
      });
    });

    describe('when dapGroupSessionLinks is disabled', () => {
      beforeEach(() => {
        createWrapper({ item: groupItem });
      });

      it('renders the link without an href', () => {
        expect(findLink().attributes('href')).toBeUndefined();
      });
    });
  });

  describe('click behavior', () => {
    let event;

    const clickLink = (modifiers = {}) => {
      event = {
        metaKey: false,
        ctrlKey: false,
        shiftKey: false,
        preventDefault: jest.fn(),
        ...modifiers,
      };
      findLink().vm.$emit('click', event);
    };

    describe('when the link is clicked without a modifier key', () => {
      beforeEach(() => {
        clickLink();
      });

      it('prevents the default navigation', () => {
        expect(event.preventDefault).toHaveBeenCalled();
      });

      it('pushes the session route', () => {
        expect(mockRouterPush).toHaveBeenCalledWith({
          name: AGENTS_PLATFORM_SHOW_ROUTE,
          params: { id: 1 },
        });
      });
    });

    describe.each`
      modifier      | description
      ${'metaKey'}  | ${'Cmd+click opens a new tab'}
      ${'ctrlKey'}  | ${'Ctrl+click opens a new tab'}
      ${'shiftKey'} | ${'Shift+click opens a new window'}
      ${'altKey'}   | ${'Alt+click is left to the browser'}
    `('when the link is clicked with $modifier held ($description)', ({ modifier }) => {
      beforeEach(() => {
        clickLink({ [modifier]: true });
      });

      it('does not prevent the default navigation', () => {
        expect(event.preventDefault).not.toHaveBeenCalled();
      });

      it('does not push a route', () => {
        expect(mockRouterPush).not.toHaveBeenCalled();
      });
    });
  });

  describe('when the session has no URL', () => {
    beforeEach(() => {
      createWrapper({ item: { ...mockItem, webPath: null } });
    });

    it('renders the link without an href', () => {
      expect(findLink().attributes('href')).toBeUndefined();
    });
  });

  it('labels the status icon with the status description', () => {
    expect(formatAgentStatusDescription).toHaveBeenCalledWith('FINISHED', null);
    expect(findStatusIcon().props('label')).toBe('The session finished its work.');
  });

  describe('when the session is not failed', () => {
    beforeEach(() => createWrapper());

    it('renders no cause', () => {
      expect(findFailureCause().exists()).toBe(false);
    });
  });

  describe('when the session is failed', () => {
    const failedItem = { ...mockItem, status: 'FAILED', humanStatus: 'failed' };

    describe('with a failure cause', () => {
      beforeEach(() => {
        getFailureCause.mockReturnValue('The model was unavailable');
        createWrapper({ item: { ...failedItem, failureCause: 'The model was unavailable' } });
      });

      it('renders the cause', () => {
        expect(findFailureCause().text()).toBe('The model was unavailable');
      });

      it('passes the cause to the status description', () => {
        expect(formatAgentStatusDescription).toHaveBeenCalledWith(
          'FAILED',
          'The model was unavailable',
        );
      });
    });

    describe('without a failure cause', () => {
      beforeEach(() => createWrapper({ item: failedItem }));

      it('renders no cause', () => {
        expect(findFailureCause().exists()).toBe(false);
      });
    });
  });

  describe('item title', () => {
    it('displays the title', () => {
      expect(findItemTitle().text()).toContain('Custom generated title');
    });

    it('sets the tooltip on the title text to title with numeric id, so it sits over the title', () => {
      expect(getBinding(findItemTitle().element, 'gl-tooltip')).toBeDefined();
      expect(findItemTitle().attributes('title')).toBe('Custom generated title 1');
      expect(findItemTitle().attributes('id')).toMatch(/^agent-session-title-\d+$/);
      expect(findLink().attributes('title')).toBeUndefined();
    });

    it('shows the title tooltip when the link gains focus', async () => {
      await findLink().vm.$emit('focus');

      expect(showGlTooltip).toHaveBeenCalledWith(findItemTitle().attributes('id'));
    });

    it('hides the title tooltip when the link loses focus', async () => {
      await findLink().vm.$emit('blur');

      expect(hideGlTooltip).toHaveBeenCalledWith(findItemTitle().attributes('id'));
    });

    it('derives the title from the item title and workflow definition', () => {
      expect(formatAgentFlowTitle).toHaveBeenCalledWith(
        'Custom generated title',
        'software_development',
      );
    });
  });

  describe('project info', () => {
    it('does not show project name by default', () => {
      expect(findItemProject().exists()).toBe(false);
    });

    describe('when showProjectInfo is true', () => {
      beforeEach(() => {
        createWrapper({ showProjectInfo: true });
      });

      it('shows the project name', () => {
        expect(findItemProject().text()).toBe('Test Project');
      });
    });
  });

  it('displays the formatted status', () => {
    expect(findItemStatus().text()).toBe('Finished');
  });

  it('hides the visible status from screen readers, since the icon label describes it', () => {
    expect(findItemStatus().attributes('aria-hidden')).toBe('true');
  });

  it('displays the formatted updated time', () => {
    expect(findUpdatedAt().text()).toContain('2 days ago');
  });
});
