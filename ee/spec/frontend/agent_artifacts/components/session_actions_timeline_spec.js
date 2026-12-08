import { GlAlert, GlButton, GlIcon, GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import SessionActionsTimeline from 'ee/agent_artifacts/components/session_actions_timeline.vue';
import AuditEventDetailsPanel from 'ee/agent_artifacts/components/audit_event_details_panel.vue';
import ClientTypeIcon from 'ee/agent_artifacts/components/client_type_icon.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';

const mockActiveItem = {
  id: 'gid://gitlab/Ai::Governance::Session/502',
  sessionId: 'abc-123',
  source: 'CLAUDE_CODE_GLAB',
  agentType: 'claude-code',
  downloadPath: '/gitlab-org/security-scanner/-/security/agent_artifacts/502/download',
};

const mockEvents = [
  {
    id: 'event-1',
    eventName: 'ai_agent_session_started',
    createdAt: '2026-05-04T10:30:00Z',
    details: {},
    ipAddress: '127.0.0.1',
    author: null,
    humanAuthor: null,
  },
  {
    id: 'event-2',
    eventName: 'ai_tool_invoked',
    createdAt: '2026-05-04T10:31:00Z',
    details: { tool_name: 'list_merge_requests' },
    ipAddress: '127.0.0.1',
    author: null,
    humanAuthor: null,
  },
];

const mockPageInfo = {
  hasNextPage: false,
  hasPreviousPage: false,
  startCursor: 'event-1',
  endCursor: 'event-2',
};

describe('SessionActionsTimeline', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(SessionActionsTimeline, {
      propsData: {
        activeItem: mockActiveItem,
        events: mockEvents,
        pageInfo: mockPageInfo,
        flowName: 'Claude (glab)',
        ...props,
      },
      stubs: {
        AuditEventDetailsPanel: stubComponent(AuditEventDetailsPanel, {
          template: '<div><slot name="download-action" /></div>',
        }),
        GlButton,
      },
    });
  };

  const findRows = () => wrapper.findAllByTestId('audit-event-row');
  const findRow = (index) => findRows().at(index);
  const findChevron = (index) => findRow(index).findComponent(GlIcon);
  const findExpanded = () => wrapper.findAllByTestId('audit-event-expanded');
  const findDetailsPanels = () => wrapper.findAllComponents(AuditEventDetailsPanel);
  const findDownloadButton = () => wrapper.findComponentByTestId('download-audit-artifact-button');
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);

  describe('rows', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders a row for each event with its name', () => {
      expect(findRows()).toHaveLength(2);
      expect(wrapper.findAllByTestId('event-name').wrappers.map((name) => name.text())).toEqual([
        'Agent session started',
        'Tool invoked',
      ]);
    });

    it('names the session agent with its logo on each row', () => {
      expect(wrapper.findAllByTestId('event-agent').at(0).text()).toBe('Claude');
      expect(findRow(0).findComponent(ClientTypeIcon).props()).toMatchObject({
        clientType: { name: 'Claude' },
        logo: 'file-mock-claude.svg',
      });
    });

    it('shows when each event happened, relative to now', () => {
      expect(findRow(1).findComponent(TimeAgoTooltip).props('time')).toBe(mockEvents[1].createdAt);
    });

    it('renders each row as a collapsed disclosure button', () => {
      expect(findRow(0).element.tagName).toBe('BUTTON');
      expect(findRow(0).attributes('type')).toBe('button');
      expect(findRow(0).attributes('aria-expanded')).toBe('false');
      expect(findRow(0).attributes('aria-controls')).toBeUndefined();
      expect(findChevron(0).props('name')).toBe('chevron-right');
      expect(findExpanded()).toHaveLength(0);
    });
  });

  describe('when a row is clicked', () => {
    beforeEach(async () => {
      createComponent();
      await findRow(1).trigger('click');
    });

    it('expands the row in place', () => {
      expect(findRow(1).attributes('aria-expanded')).toBe('true');
      expect(findChevron(1).props('name')).toBe('chevron-down');
      expect(findExpanded()).toHaveLength(1);
      expect(findRow(1).attributes('aria-controls')).toBe(findExpanded().at(0).attributes('id'));
    });

    it('shows the event details inline, without their title', () => {
      expect(findDetailsPanels()).toHaveLength(1);
      expect(findDetailsPanels().at(0).props()).toEqual({
        event: mockEvents[1],
        flowName: 'Claude (glab)',
        sessionId: 'abc-123',
        source: 'CLAUDE_CODE_GLAB',
        inline: true,
        projectFullPath: '',
      });
    });

    it('offers the session artifacts download', () => {
      expect(findDownloadButton().props('icon')).toBe('download');
      expect(findDownloadButton().attributes('href')).toBe(mockActiveItem.downloadPath);
      expect(findDownloadButton().text()).toBe('Download Session Artifacts');
    });

    it('keeps the other rows collapsed', () => {
      expect(findRow(0).attributes('aria-expanded')).toBe('false');
    });

    it('can expand another row at the same time', async () => {
      await findRow(0).trigger('click');

      expect(findExpanded()).toHaveLength(2);
      expect(findDetailsPanels().at(0).props('event')).toBe(mockEvents[0]);
    });

    it('collapses the row when it is clicked again', async () => {
      await findRow(1).trigger('click');

      expect(findRow(1).attributes('aria-expanded')).toBe('false');
      expect(findChevron(1).props('name')).toBe('chevron-right');
      expect(findExpanded()).toHaveLength(0);
    });

    it('emits nothing for a separate event view', () => {
      expect(wrapper.emitted()).toEqual({});
    });
  });

  it('does not offer the download when the session has no artifacts', async () => {
    createComponent({ activeItem: { ...mockActiveItem, downloadPath: null } });
    await findRow(0).trigger('click');

    expect(findDetailsPanels()).toHaveLength(1);
    expect(findDownloadButton().exists()).toBe(false);
  });

  describe('when loading', () => {
    beforeEach(() => {
      createComponent({ isLoading: true, events: [] });
    });

    it('shows the loading icon only', () => {
      expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
      expect(wrapper.findByTestId('audit-events-timeline').exists()).toBe(false);
      expect(wrapper.findByTestId('empty-state').exists()).toBe(false);
    });
  });

  describe('when the events fail to load', () => {
    beforeEach(() => {
      createComponent({ hasError: true, events: [] });
    });

    it('shows the error instead of the list', () => {
      expect(wrapper.findComponent(GlAlert).text()).toBe('Failed to load audit events.');
      expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(false);
      expect(wrapper.findByTestId('audit-events-timeline').exists()).toBe(false);
    });
  });

  describe('when the session has no events', () => {
    beforeEach(() => {
      createComponent({ events: [] });
    });

    it('shows the empty state', () => {
      expect(wrapper.findByTestId('empty-state').text()).toBe('No audit events found.');
      expect(wrapper.findByTestId('audit-events-timeline').exists()).toBe(false);
    });
  });

  describe('pagination', () => {
    it('does not render when there is only one page', () => {
      createComponent();

      expect(findPagination().exists()).toBe(false);
    });

    describe('when there are more pages', () => {
      beforeEach(() => {
        createComponent({ pageInfo: { ...mockPageInfo, hasNextPage: true } });
      });

      it('renders with the page info', () => {
        expect(findPagination().props()).toMatchObject({ hasNextPage: true, endCursor: 'event-2' });
      });

      it.each(['next', 'prev'])('emits %s with the cursor', (direction) => {
        findPagination().vm.$emit(direction, 'cursor-1');

        expect(wrapper.emitted(direction)).toEqual([['cursor-1']]);
      });
    });
  });
});
