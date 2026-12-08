import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import SessionDetailsDrawer from 'ee/agent_artifacts/components/session_details_drawer.vue';
import GovernanceDrawer from 'ee/ai/governance/components/side_panel/governance_drawer.vue';
import GovernanceSidePanel from 'ee/ai/governance/components/side_panel/governance_side_panel.vue';
import AuditEventsPanelView from 'ee/ai/governance/components/side_panel/audit_events_panel_view.vue';
import McpServerPanelView from 'ee/ai/governance/components/side_panel/mcp_server_panel_view.vue';
import SkillPanelView from 'ee/ai/governance/components/side_panel/skill_panel_view.vue';
import RevokeUserAccess from 'ee/ai/governance/components/revoke_access/revoke_user_access.vue';

const filters = { projectPath: 'gitlab-duo/web-app', startTimeAfter: '2026-11-03' };
const session = { id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/1', sessionId: '1' };
const listEntry = { view: 'audit-events', props: { filters } };
const sessionEntry = { view: 'session', props: { session } };
const skillEntry = {
  view: 'skill',
  props: {
    vulnerabilityId: 'gid://gitlab/Vulnerability/7',
    title: '0x-swap',
    href: '/gitlab-duo/data-pipeline/-/security/vulnerabilities/7',
  },
};
const mcpServerEntry = {
  view: 'mcp-server',
  props: { serverId: 'gid://gitlab/Ai::Catalog::McpServer/7', title: 'Linear' },
};

describe('GovernanceSidePanel', () => {
  let wrapper;
  let focusSession;
  let focusDrawer;

  const createComponent = ({ props = {}, attachTo, gaLayout = false } = {}) => {
    focusSession = jest.fn();
    focusDrawer = jest.fn();
    wrapper = shallowMountExtended(GovernanceSidePanel, {
      attachTo,
      propsData: { stack: [listEntry], ...props },
      provide: { aiGovernanceGaLayout: gaLayout },
      stubs: {
        MountingPortal: { template: '<div><slot /></div>' },
        DynamicPanel: stubComponent(DynamicPanel),
        GovernanceDrawer: stubComponent(GovernanceDrawer, {
          methods: { focus: focusDrawer },
        }),
        SessionDetailsDrawer: stubComponent(SessionDetailsDrawer, {
          template: '<div><slot name="actions"></slot></div>',
          methods: { focus: focusSession },
        }),
      },
    });
  };

  const findDrawer = () => wrapper.findComponent(GovernanceDrawer);
  const findPanel = () => wrapper.findComponent(DynamicPanel);
  const findList = () => wrapper.findComponent(AuditEventsPanelView);
  const findSession = () => wrapper.findComponent(SessionDetailsDrawer);
  const findSkill = () => wrapper.findComponent(SkillPanelView);
  const findAllRevokeUserAccess = () => wrapper.findAllComponents(RevokeUserAccess);
  const pressEscape = () => document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' }));

  describe('with the Audit events list on top', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the list with its filters in a panel titled Audit events', () => {
      expect(findPanel().props('header')).toBe('Audit events');
      expect(findPanel().isVisible()).toBe(true);
      expect(findList().props()).toEqual({ filters, drawerLayout: false });
      expect(findSession().exists()).toBe(false);
      expect(findDrawer().exists()).toBe(false);
    });

    it('opens the Audit events tab with the same filters in full page', () => {
      expect(findPanel().props('maximizeUrl')).toBe(
        '?tab=agent-artifacts&projectPath=gitlab-duo%2Fweb-app&startTimeAfter=2026-11-03',
      );
    });

    it('pushes the session a row opens', () => {
      findList().vm.$emit('open-session', session);

      expect(wrapper.emitted('push')).toEqual([[sessionEntry]]);
    });

    it('offers no revoke user access action, which belongs to a session', () => {
      expect(findAllRevokeUserAccess()).toHaveLength(0);
    });

    it('starts the list over when a card opens a new panel', async () => {
      const firstList = findList().vm;
      const newFilters = { projectPath: 'gitlab-duo/api-service' };

      await wrapper.setProps({ stack: [{ view: 'audit-events', props: { filters: newFilters } }] });

      expect(findList().vm).not.toBe(firstList);
      expect(findList().props('filters')).toEqual(newFilters);
    });

    it('emits close when the panel is closed', () => {
      findPanel().vm.$emit('close');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    it('emits close on Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    it('stops listening for Escape once it is gone', () => {
      wrapper.destroy();
      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    describe('when Escape belongs to something else', () => {
      it('stays open while a modal is open', () => {
        document.body.classList.add('modal-open');
        pressEscape();
        document.body.classList.remove('modal-open');

        expect(wrapper.emitted('close')).toBeUndefined();
      });

      it('stays open while typing in an input, such as the filter bar', () => {
        const input = document.createElement('input');
        document.body.appendChild(input);
        input.focus();
        pressEscape();
        input.remove();

        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });
  });

  describe('when the card names what it opened', () => {
    beforeEach(() => {
      createComponent({
        props: { stack: [{ ...listEntry, props: { ...listEntry.props, title: 'web-app' } }] },
      });
    });

    it('titles the panel with that name', () => {
      expect(findPanel().props('header')).toBe('web-app');
    });
  });

  describe('with a skill', () => {
    beforeEach(() => {
      createComponent({ props: { stack: [skillEntry] } });
    });

    it('shows the skill in a panel titled with its name', () => {
      expect(findPanel().props('header')).toBe('0x-swap');
      expect(findSkill().props('vulnerabilityId')).toBe('gid://gitlab/Vulnerability/7');
      expect(findList().exists()).toBe(false);
    });

    it('emits close on Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    it('offers no revoke user access action', () => {
      expect(findAllRevokeUserAccess()).toHaveLength(0);
    });

    it('opens its vulnerability in full page', () => {
      expect(findPanel().props('maximizeUrl')).toBe(
        '/gitlab-duo/data-pipeline/-/security/vulnerabilities/7',
      );
    });

    it('emits close when the panel is closed', () => {
      findPanel().vm.$emit('close');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });
  });

  describe('with a session on top of the list', () => {
    beforeEach(() => {
      createComponent({ props: { stack: [listEntry, sessionEntry] } });
    });

    it('shows the session details in the panel layout with a back button', () => {
      expect(findSession().props()).toMatchObject({
        activeItem: session,
        selectedEvent: null,
        backLabel: 'Back',
        panelLayout: true,
        embedded: false,
      });
      expect(findDrawer().exists()).toBe(false);
    });

    it('offers revoke user access for the session in the session actions', () => {
      expect(findAllRevokeUserAccess()).toHaveLength(1);
      expect(findSession().findComponent(RevokeUserAccess).props('session')).toEqual(session);
    });

    it('opens the Audit events tab with the same filters and this session in full page', () => {
      expect(findSession().props('maximizeUrl')).toBe(
        '?tab=agent-artifacts&projectPath=gitlab-duo%2Fweb-app&startTimeAfter=2026-11-03&session=1',
      );
    });

    it('takes the list out of the panel while the session shows', () => {
      expect(findList().exists()).toBe(false);
    });

    it('emits back from the session', () => {
      findSession().vm.$emit('back');

      expect(wrapper.emitted('back')).toHaveLength(1);
    });

    it('leaves an open audit event before going back', async () => {
      const event = { id: 'gid://gitlab/AuditEvent/1' };

      findSession().vm.$emit('select', event);
      await nextTick();
      expect(findSession().props('selectedEvent')).toBe(event);

      findSession().vm.$emit('back');
      await nextTick();

      expect(findSession().props('selectedEvent')).toBeNull();
      expect(wrapper.emitted('back')).toBeUndefined();
    });

    it('emits close when the session closes', () => {
      findSession().vm.$emit('close');

      expect(wrapper.emitted('close')).toHaveLength(1);
    });

    it('leaves Escape to the session view', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });
  });

  it('shows no back button for a session with nothing under it', () => {
    createComponent({ props: { stack: [sessionEntry] } });

    expect(findSession().props('backLabel')).toBeNull();
    expect(findSession().props('maximizeUrl')).toBe('?tab=agent-artifacts&session=1');
    expect(findList().exists()).toBe(false);
  });

  describe('with an MCP server', () => {
    beforeEach(() => {
      createComponent({ props: { stack: [mcpServerEntry] } });
    });

    it('shows that server in a panel titled with its name', () => {
      expect(findPanel().props('header')).toBe('Linear');
      expect(wrapper.findComponent(McpServerPanelView).props('serverId')).toBe(
        'gid://gitlab/Ai::Catalog::McpServer/7',
      );
      expect(findList().exists()).toBe(false);
    });

    it('offers no revoke user access action', () => {
      expect(findAllRevokeUserAccess()).toHaveLength(0);
    });

    it('opens the MCP registry tab in full page', () => {
      expect(findPanel().props('maximizeUrl')).toBe('?tab=mcp-registry');
    });

    it('starts a new view for another server, so nothing of the first one shows', async () => {
      const first = wrapper.findComponent(McpServerPanelView).vm;
      await wrapper.setProps({
        stack: [
          { ...mcpServerEntry, props: { serverId: 'gid://gitlab/Ai::Catalog::McpServer/8' } },
        ],
      });

      expect(wrapper.findComponent(McpServerPanelView).vm).not.toBe(first);
    });
  });

  describe('focus', () => {
    let opener;

    const focusNewOpener = () => {
      const button = document.createElement('button');
      document.body.appendChild(button);
      button.focus();
      return button;
    };

    beforeEach(() => {
      opener = focusNewOpener();
      createComponent({ attachTo: document.body });
    });

    afterEach(() => {
      opener.remove();
    });

    it('moves focus into the panel when it opens', async () => {
      await nextTick();

      expect(document.activeElement).toBe(findPanel().element);
    });

    it('keeps the panel out of the click focus order once focus leaves it', async () => {
      await nextTick();
      opener.focus();

      expect(findPanel().attributes('tabindex')).toBeUndefined();
    });

    it('moves focus into the session when one is pushed, and back to the list after', async () => {
      await wrapper.setProps({ stack: [listEntry, sessionEntry] });
      await nextTick();
      expect(focusSession).toHaveBeenCalled();

      await wrapper.setProps({ stack: [listEntry] });
      await nextTick();
      expect(document.activeElement).toBe(findPanel().element);
    });

    it('returns focus to what opened the panel when it closes', async () => {
      await nextTick();
      wrapper.destroy();

      expect(document.activeElement).toBe(opener);
    });

    it('returns focus to the card that opened the latest panel', async () => {
      const secondOpener = focusNewOpener();
      await wrapper.setProps({ stack: [{ view: 'audit-events', props: { filters: {} } }] });
      await nextTick();
      wrapper.destroy();

      expect(document.activeElement).toBe(secondOpener);
      secondOpener.remove();
    });
  });

  describe('with the GA layout', () => {
    const namedListEntry = { ...listEntry, props: { ...listEntry.props, title: 'web-app' } };

    const createGaComponent = (options = {}) => createComponent({ ...options, gaLayout: true });

    describe('with the Audit events list on top', () => {
      beforeEach(() => {
        createGaComponent({ props: { stack: [namedListEntry] } });
      });

      it('shows the list in the drawer instead of the split panel', () => {
        expect(findDrawer().exists()).toBe(true);
        expect(findPanel().exists()).toBe(false);
        expect(findDrawer().findComponent(AuditEventsPanelView).props()).toEqual({
          filters,
          drawerLayout: true,
        });
      });

      it('titles the drawer Audit log and names what the card filtered on', () => {
        expect(findDrawer().props()).toMatchObject({
          title: 'Audit log',
          subtitle: 'Filtered to sessions with web-app',
          showBack: false,
        });
      });

      it('pushes the session a row opens', () => {
        findList().vm.$emit('open-session', session);

        expect(wrapper.emitted('push')).toEqual([[sessionEntry]]);
      });

      it('emits close when the drawer is closed', () => {
        findDrawer().vm.$emit('close');

        expect(wrapper.emitted('close')).toHaveLength(1);
      });

      it('emits close on Escape', () => {
        pressEscape();

        expect(wrapper.emitted('close')).toHaveLength(1);
      });

      it('stays open on Escape while a modal is open', () => {
        document.body.classList.add('modal-open');
        pressEscape();
        document.body.classList.remove('modal-open');

        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    it('shows no subtitle for a restored deep link, which has no name', () => {
      createGaComponent();

      expect(findDrawer().props('title')).toBe('Audit log');
      expect(findDrawer().props('subtitle')).toBeNull();
    });

    it('does not escape the name in the subtitle, since it renders as text', () => {
      createGaComponent({
        props: { stack: [{ ...listEntry, props: { ...listEntry.props, title: 'R&D <tools>' } }] },
      });

      expect(findDrawer().props('subtitle')).toBe('Filtered to sessions with R&D <tools>');
    });

    describe('with a session on top of the list', () => {
      beforeEach(() => {
        createGaComponent({ props: { stack: [namedListEntry, sessionEntry] } });
      });

      it('shows the session details embedded in the same drawer, titled with its id', () => {
        expect(findDrawer().findComponent(SessionDetailsDrawer).props()).toMatchObject({
          activeItem: session,
          embedded: true,
        });
        expect(findDrawer().props()).toMatchObject({
          title: 'Session #1',
          subtitle: null,
          showBack: true,
        });
        expect(findList().exists()).toBe(false);
        expect(findPanel().exists()).toBe(false);
      });

      it('offers revoke user access for the session above the embedded details', () => {
        expect(findAllRevokeUserAccess()).toHaveLength(1);
        expect(findDrawer().findComponent(RevokeUserAccess).props('session')).toEqual(session);
        expect(findSession().findComponent(RevokeUserAccess).exists()).toBe(false);
      });

      it('emits back from the drawer', () => {
        findDrawer().vm.$emit('back');

        expect(wrapper.emitted('back')).toHaveLength(1);
      });

      it('closes on Escape, since the drawer owns it for every view', () => {
        pressEscape();

        expect(wrapper.emitted('close')).toHaveLength(1);
      });

      it('stays open on Escape while typing in an input', () => {
        const input = document.createElement('input');
        document.body.appendChild(input);
        input.focus();
        pressEscape();
        input.remove();

        expect(wrapper.emitted('close')).toBeUndefined();
      });
    });

    it('shows no Back button for a session with nothing under it', () => {
      createGaComponent({ props: { stack: [sessionEntry] } });

      expect(findDrawer().props('showBack')).toBe(false);
      expect(findDrawer().props('title')).toBe('Session #1');
    });

    it('titles a session without an id plainly', () => {
      createGaComponent({ props: { stack: [{ view: 'session', props: { session: {} } }] } });

      expect(findDrawer().props('title')).toBe('Session');
    });

    describe('with a skill', () => {
      beforeEach(() => {
        createGaComponent({ props: { stack: [skillEntry] } });
      });

      it('shows the skill in the drawer titled with its name', () => {
        expect(findDrawer().props()).toMatchObject({ title: '0x-swap', subtitle: null });
        expect(findDrawer().findComponent(SkillPanelView).props('vulnerabilityId')).toBe(
          'gid://gitlab/Vulnerability/7',
        );
        expect(findPanel().exists()).toBe(false);
      });

      it('emits close on Escape', () => {
        pressEscape();

        expect(wrapper.emitted('close')).toHaveLength(1);
      });
    });

    it('shows an MCP server in the drawer titled with its name', () => {
      createGaComponent({ props: { stack: [mcpServerEntry] } });

      expect(findDrawer().props()).toMatchObject({ title: 'Linear', subtitle: null });
      expect(findDrawer().findComponent(McpServerPanelView).props('serverId')).toBe(
        'gid://gitlab/Ai::Catalog::McpServer/7',
      );
      expect(findPanel().exists()).toBe(false);
    });

    describe('focus', () => {
      let opener;

      beforeEach(() => {
        opener = document.createElement('button');
        document.body.appendChild(opener);
        opener.focus();
        createGaComponent({ attachTo: document.body });
      });

      afterEach(() => {
        opener.remove();
      });

      it('moves focus into the drawer when it opens, and again for a pushed session', async () => {
        await nextTick();
        expect(focusDrawer).toHaveBeenCalledTimes(1);

        await wrapper.setProps({ stack: [listEntry, sessionEntry] });
        await nextTick();

        expect(focusDrawer).toHaveBeenCalledTimes(2);
        expect(focusSession).not.toHaveBeenCalled();
      });

      it('returns focus to what opened the drawer when it closes', async () => {
        await nextTick();
        wrapper.destroy();

        expect(document.activeElement).toBe(opener);
      });
    });
  });
});
