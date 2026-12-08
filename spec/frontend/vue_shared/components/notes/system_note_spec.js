import Vue from 'vue';
import MockAdapter from 'axios-mock-adapter';
import { mount } from '@vue/test-utils';
import { PiniaVuePlugin } from 'pinia';
import { createTestingPinia } from '@pinia/testing';
import waitForPromises from 'helpers/wait_for_promises';
import IssueSystemNote from '~/vue_shared/components/notes/system_note.vue';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { renderGFM } from '~/behaviors/markdown/render_gfm';
import { globalAccessorPlugin } from '~/pinia/plugins';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { useNotes } from '~/notes/store/legacy_notes';
import { AgentActorLineStub, mockRestAgentPresence } from 'jest/ai/mock_data';

jest.mock('~/behaviors/markdown/render_gfm');

Vue.use(PiniaVuePlugin);

describe('system note component', () => {
  let pinia;
  let vm;
  let props;
  let mock;

  function createComponent(propsData = {}, provide = {}) {
    useNotes().setTargetNoteHash(`note_${props.note.id}`);

    vm = mount(IssueSystemNote, {
      global: { plugins: [pinia] },
      propsData,
      provide,
      stubs: { AgentActorLine: AgentActorLineStub },
    });
  }

  beforeEach(() => {
    pinia = createTestingPinia({ plugins: [globalAccessorPlugin], stubActions: false });
    props = {
      note: {
        id: '1424',
        author: {
          id: 1,
          name: 'Root',
          username: 'root',
          state: 'active',
          avatar_url: 'path',
          path: '/root',
        },
        note_html: '<p dir="auto">closed</p>',
        system_note_icon_name: 'status_closed',
        created_at: '2017-08-02T10:51:58.559Z',
      },
    };

    mock = new MockAdapter(axios);
    useLegacyDiffs();
    useNotes();
  });

  afterEach(() => {
    mock.restore();
  });

  it('should render a list item with correct id', () => {
    createComponent(props);

    expect(vm.attributes('id')).toEqual(`note_${props.note.id}`);
  });

  it('should render target class is note is target note', () => {
    createComponent(props);

    expect(vm.classes()).toContain('target');
  });

  it('should render svg icon only for certain icons', () => {
    const ALLOWED_ICONS = [
      'check',
      'merge',
      'merge-request-close',
      'issue-close',
      'work-item-issue',
      'error',
      'review-warning',
      'comment-lines',
    ];
    createComponent(props);

    expect(vm.find('[data-testid="timeline-icon"]').exists()).toBe(false);

    ALLOWED_ICONS.forEach((icon) => {
      createComponent({ note: { ...props.note, system_note_icon_name: icon } });
      expect(vm.find('[data-testid="timeline-icon"]').exists()).toBe(true);
    });
  });

  it.each`
    noteableType      | icon
    ${'Issue'}        | ${'issue-open-m'}
    ${'MergeRequest'} | ${'merge-request-open'}
  `('renders the $icon icon for reopened notes on $noteableType', ({ noteableType, icon }) => {
    createComponent({
      note: {
        ...props.note,
        system_note_icon_name: 'work-item-issue',
        noteable_type: noteableType,
      },
    });

    expect(vm.findComponent('[data-testid="timeline-icon"]').props('name')).toBe(icon);
  });

  // Redcarpet Markdown renderer wraps text in `<p>` tags
  // we need to strip them because they break layout of commit lists in system notes:
  // https://gitlab.com/gitlab-org/gitlab-foss/uploads/b07a10670919254f0220d3ff5c1aa110/jqzI.png
  it('removes wrapping paragraph from note HTML', () => {
    createComponent(props);

    expect(vm.find('.system-note-message').html()).toContain('<span>closed</span>');
  });

  it('keeps the markup inside the wrapping paragraph', () => {
    createComponent({
      note: {
        ...props.note,
        note_html: '<p dir="auto">added <a href="/commit/1">1 commit</a></p>',
      },
    });

    expect(vm.find('.system-note-message').html()).toContain(
      '<span>added <a href="/commit/1">1 commit</a></span>',
    );
  });

  describe('commit lists', () => {
    const commitList = (count) =>
      `<ul>${Array.from({ length: count }, (_, i) => `<li>commit ${i}</li>`).join('')}</ul>`;
    const findToggle = () => vm.find('[data-testid="toggle-commit-list"]');

    it('shows the toggle when the list has more commits than the visible limit', () => {
      createComponent({
        note: { ...props.note, note_html: `<p dir="auto">added 4 commits</p>${commitList(4)}` },
      });

      expect(findToggle().exists()).toBe(true);
    });

    it('does not show the toggle when the list fits', () => {
      createComponent({
        note: { ...props.note, note_html: `<p dir="auto">added 3 commits</p>${commitList(3)}` },
      });

      expect(findToggle().exists()).toBe(false);
    });

    it('counts only the items of top level lists', () => {
      createComponent({
        note: {
          ...props.note,
          note_html: `<ul><li>${commitList(5)}</li></ul>`,
        },
      });

      expect(findToggle().exists()).toBe(false);
    });
  });

  it('should renderGFM onMount', () => {
    createComponent(props);

    expect(renderGFM).toHaveBeenCalled();
  });

  it('renders outdated code lines', async () => {
    mock
      .onGet('/outdated_line_change_path')
      .reply(HTTP_STATUS_OK, [
        { rich_text: 'console.log', type: 'new', line_code: '123', old_line: null, new_line: 1 },
      ]);

    createComponent({
      note: { ...props.note, outdated_line_change_path: '/outdated_line_change_path' },
    });

    await vm.find("[data-testid='outdated-lines-change-btn']").trigger('click');
    await waitForPromises();

    expect(vm.find("[data-testid='outdated-lines']").exists()).toBe(true);
  });

  describe('agent actor line', () => {
    const findAgentActorLine = () => vm.findComponent({ name: 'AgentActorLine' });
    const findNoteHeader = () => vm.findComponent({ name: 'NoteHeader' });

    const createSessionNote = (note = {}, agentPresenceConsolidation = true) =>
      createComponent(
        {
          note: {
            ...props.note,
            note_html: '<p>started session <a href="http://gdk.test/s/42">42</a></p>',
            agent_presence: mockRestAgentPresence,
            ...note,
          },
        },
        { glFeatures: { agentPresenceConsolidation } },
      );

    describe('when agentPresenceConsolidation is disabled', () => {
      beforeEach(() => {
        createSessionNote({ agent_session_action: 'started' }, false);
      });

      it('keeps the plain note', () => {
        expect(findAgentActorLine().exists()).toBe(false);
        expect(findNoteHeader().props('hideAuthor')).toBe(false);
        expect(findNoteHeader().text()).toContain('started session 42');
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
        expect(findNoteHeader().text()).toContain('started session 42');
      });
    });

    describe('when the note has a session action', () => {
      beforeEach(() => {
        createSessionNote({
          agent_session_action: 'failed',
          agent_session_failure_reason: 'The CI job for the session failed',
        });
      });

      it('passes what happened to the actor line and drops the stored text', () => {
        expect(findAgentActorLine().props()).toMatchObject({
          sessionAction: 'failed',
          sessionFailureReason: 'The CI job for the session failed',
        });
        expect(findNoteHeader().text()).not.toContain('session 42');
      });
    });
  });
});
