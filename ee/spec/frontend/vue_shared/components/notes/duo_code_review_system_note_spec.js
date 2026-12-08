import Vue from 'vue';
import { mount } from '@vue/test-utils';
import { PiniaVuePlugin } from 'pinia';
import { createTestingPinia } from '@pinia/testing';
import DuoCodeReviewSystemNote from 'ee/vue_shared/components/notes/duo_code_review_system_note.vue';
import { globalAccessorPlugin } from '~/pinia/plugins';
import { useNotes } from '~/notes/store/legacy_notes';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import NoteHeader from '~/notes/components/note_header.vue';

Vue.use(PiniaVuePlugin);

describe('Duo code review system note component', () => {
  let pinia;
  let vm;

  function createComponent(propsData = {}, provide = {}) {
    useNotes().setTargetNoteHash(`note_${propsData.note.id}`);

    vm = mount(DuoCodeReviewSystemNote, {
      global: { plugins: [pinia] },
      propsData,
      provide,
      stubs: {
        AgentActorLine: {
          name: 'AgentActorLine',
          props: {
            agentName: { type: String, default: '' },
            agentCatalogPath: { type: String, default: '' },
            sessionId: { type: [String, Number], default: '' },
            user: { type: Object, default: null },
            triggerSource: { type: String, default: '' },
            canViewSession: { type: Boolean, default: false },
            withAgentName: { type: Boolean, default: true },
          },
          template: '<span></span>',
        },
      },
    });
  }

  const findAgentActorLine = () => vm.findComponent({ name: 'AgentActorLine' });
  const findNoteHeader = () => vm.findComponent(NoteHeader);

  const defaultNote = {
    id: '1424',
    author: {
      id: 1,
      name: 'Root',
      username: 'root',
      state: 'active',
      avatar_url: 'path',
      path: '/root',
      user_type: 'duo_code_review_bot',
    },
    note_html: '<p dir="auto">closed</p>',
    created_at: '2017-08-02T10:51:58.559Z',
  };

  beforeEach(() => {
    pinia = createTestingPinia({ plugins: [globalAccessorPlugin], stubActions: false });
    useLegacyDiffs();
    useNotes();
    createComponent({ note: defaultNote });
  });

  it('renders avatar', () => {
    expect(vm.find('[data-testid="system-note-avatar"]').exists()).toBe(true);
  });

  describe('loading icon', () => {
    it('renders the loading icon', () => {
      expect(vm.find('[data-testid="duo-loading-icon"]').exists()).toBe(true);
    });

    it('is shown and animated (is-on=true) when duo_session_status is absent', () => {
      createComponent({ note: { ...defaultNote, duo_session_status: undefined } });
      const icon = vm.findComponent('[data-testid="duo-loading-icon"]');
      expect(icon.exists()).toBe(true);
      expect(icon.props('isOn')).toBe(true);
    });

    it('is shown and animated (is-on=true) when duo_session_status is null', () => {
      createComponent({ note: { ...defaultNote, duo_session_status: null } });
      const icon = vm.findComponent('[data-testid="duo-loading-icon"]');
      expect(icon.exists()).toBe(true);
      expect(icon.props('isOn')).toBe(true);
    });

    it.each(['created', 'running'])(
      'is shown and animated (is-on=true) when duo_session_status is %s',
      (status) => {
        createComponent({ note: { ...defaultNote, duo_session_status: status } });
        const icon = vm.findComponent('[data-testid="duo-loading-icon"]');
        expect(icon.exists()).toBe(true);
        expect(icon.props('isOn')).toBe(true);
      },
    );

    it.each(['finished', 'failed', 'stopped', 'paused', 'input_required'])(
      'is hidden when duo_session_status is %s',
      (status) => {
        createComponent({ note: { ...defaultNote, duo_session_status: status } });
        expect(vm.find('[data-testid="duo-loading-icon"]').exists()).toBe(false);
      },
    );
  });

  describe('AgentActorLine', () => {
    const agentPresence = {
      session_id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
      agent_name: 'Code Review Agent',
      agent_catalog_web_path: '/-/ai/catalog/agents/3',
      trigger_source: 'HUMAN',
      source_link: null,
      user: { id: 'gid://gitlab/User/7', username: 'nokafor', web_path: '/nokafor' },
      user_permissions: { read_duo_workflow: true },
    };

    const presenceNote = { ...defaultNote, agent_presence: agentPresence };

    const createWithFlag = (note = presenceNote) =>
      createComponent({ note }, { glFeatures: { agentPresenceConsolidation: true } });

    describe('when the agentPresenceConsolidation feature flag is disabled', () => {
      beforeEach(() => {
        createComponent(
          { note: presenceNote },
          { glFeatures: { agentPresenceConsolidation: false } },
        );
      });

      it('does not render the actor line', () => {
        expect(findAgentActorLine().exists()).toBe(false);
      });
    });

    describe('when the note has agent presence', () => {
      beforeEach(() => createWithFlag());

      it('renders the actor line for the agent and its session', () => {
        expect(findAgentActorLine().props()).toMatchObject({
          agentCatalogPath: '/-/ai/catalog/agents/3',
          sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
          triggerSource: 'HUMAN',
          user: { id: 'gid://gitlab/User/7', username: 'nokafor', webPath: '/nokafor' },
          canViewSession: true,
        });
      });

      it('leaves out the agent name, which the note author already shows', () => {
        expect(findAgentActorLine().props('withAgentName')).toBe(false);
      });

      it('keeps the system note text', () => {
        expect(vm.text()).toContain('closed');
      });

      it('lets the header wrap rather than truncate', () => {
        expect(findNoteHeader().props('singleLine')).toBe(false);
      });
    });
  });
});
