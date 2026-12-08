import { GlIcon } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import MockAdapter from 'axios-mock-adapter';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import WorkItemSystemNote from '~/work_items/components/notes/system_note.vue';
import { workItemSystemNoteWithMetadata } from 'jest/work_items/mock_data';
import axios from '~/lib/utils/axios_utils';
import { AgentActorLineStub, mockGraphqlAgentPresence } from 'jest/ai/mock_data';

jest.mock('~/behaviors/markdown/render_gfm');

describe('Work Items system note component', () => {
  let wrapper;
  let mock;

  const createComponent = ({ note = workItemSystemNoteWithMetadata, provide = {} } = {}) => {
    mock = new MockAdapter(axios);

    wrapper = shallowMount(WorkItemSystemNote, {
      propsData: {
        note,
      },
      provide,
      stubs: { AgentActorLine: AgentActorLineStub },
    });
  };

  const findTimelineIcon = () => wrapper.findComponent(GlIcon);
  const findComparePreviousVersionButton = () => wrapper.find('[data-testid="compare-btn"]');

  beforeEach(() => {
    createComponent();
    mock = new MockAdapter(axios);
  });

  afterEach(() => {
    mock.restore();
  });

  it('should render a list item with correct id', () => {
    expect(wrapper.attributes('id')).toBe(
      `note_${getIdFromGraphQLId(workItemSystemNoteWithMetadata.id)}`,
    );
  });

  it('should render svg icon only for allowed icons', () => {
    expect(findTimelineIcon().exists()).toBe(false);

    const ALLOWED_ICONS = ['issue-close'];
    ALLOWED_ICONS.forEach((icon) => {
      createComponent({ note: { ...workItemSystemNoteWithMetadata, systemNoteIconName: icon } });
      expect(findTimelineIcon().exists()).toBe(true);
    });
  });

  it('should render the issue open icon for opened notes', () => {
    createComponent({
      note: { ...workItemSystemNoteWithMetadata, systemNoteIconName: 'work-item-issue' },
    });

    expect(findTimelineIcon().props('name')).toBe('issue-open-m');
  });

  it('renders the note HTML without its wrapping paragraph', () => {
    createComponent({
      note: {
        ...workItemSystemNoteWithMetadata,
        bodyHtml: '<p dir="auto">changed the <a href="/x">title</a></p>',
      },
    });

    expect(wrapper.html()).toContain('changed the <a href="/x">title</a>');
    expect(wrapper.html()).not.toContain('<p dir="auto">');
  });

  it('should not show compare previous version for FOSS', () => {
    expect(findComparePreviousVersionButton().exists()).toBe(false);
  });

  describe('agent actor line', () => {
    const findAgentActorLine = () => wrapper.findComponent({ name: 'AgentActorLine' });
    const findNoteHeader = () => wrapper.findComponent({ name: 'NoteHeader' });

    const createSessionNote = (note = {}, agentPresenceConsolidation = true) =>
      createComponent({
        note: {
          ...workItemSystemNoteWithMetadata,
          bodyHtml: '<p>started session <a href="http://gdk.test/s/42">42</a></p>',
          agentPresence: mockGraphqlAgentPresence,
          ...note,
        },
        provide: { glFeatures: { agentPresenceConsolidation } },
      });

    describe('when agentPresenceConsolidation is disabled', () => {
      beforeEach(() => {
        createSessionNote({ agentSessionAction: 'STARTED' }, false);
      });

      it('keeps the plain note', () => {
        expect(findAgentActorLine().exists()).toBe(false);
        expect(findNoteHeader().props('hideAuthor')).toBe(false);
        expect(wrapper.text()).toContain('started session 42');
      });
    });

    describe('when the note has no session action', () => {
      beforeEach(() => {
        createSessionNote();
      });

      it('renders the actor line in place of the note author', () => {
        expect(findAgentActorLine().props()).toMatchObject({
          agentName: 'Developer Agent',
          agentCatalogPath: '/-/ai/catalog/agents/3',
          sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
          triggerSource: 'HUMAN',
          user: { id: 'gid://gitlab/User/7', username: 'nokafor', webPath: '/nokafor' },
          canViewSession: true,
          withAgentName: true,
          boldAgentName: true,
        });
        expect(findNoteHeader().props('hideAuthor')).toBe(true);
      });

      it('keeps the stored text', () => {
        expect(wrapper.text()).toContain('started session 42');
      });
    });

    describe('when the note has a session action', () => {
      beforeEach(() => {
        createSessionNote({
          agentSessionAction: 'FAILED',
          agentSessionFailureReason: 'The CI job for the session failed',
        });
      });

      it('passes what happened to the actor line and drops the stored text', () => {
        expect(findAgentActorLine().props()).toMatchObject({
          sessionAction: 'failed',
          sessionFailureReason: 'The CI job for the session failed',
        });
        expect(wrapper.text()).not.toContain('session 42');
      });
    });
  });
});
