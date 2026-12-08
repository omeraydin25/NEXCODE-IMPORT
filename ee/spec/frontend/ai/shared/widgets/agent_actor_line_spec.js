import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlPopover, GlSprintf, GlTruncate } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import createMockApollo from 'helpers/mock_apollo_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import waitForPromises from 'helpers/wait_for_promises';
import AgentActorLine from 'ee/ai/shared/widgets/agent_actor_line.vue';
import { eventHub, SHOW_SESSION } from 'ee/ai/events/panel';
import duoChatAvailableQuery from 'ee/ai/graphql/duo_chat_available.query.graphql';
import {
  AGENT_ACTOR_LINE_PART_AUTHOR,
  AGENT_ACTOR_LINE_PART_SESSION,
  SESSION_TRIGGER_SOURCE_FLOW,
  SESSION_TRIGGER_SOURCE_HUMAN,
  SESSION_TRIGGER_SOURCE_SCHEDULED,
  SESSION_TRIGGER_SOURCE_SYSTEM,
  SESSION_TRIGGER_SOURCE_VERIFICATION,
  USER_STATE_DEACTIVATED,
} from 'ee/ai/shared/widgets/constants';
import { mockAgentActorLineProps, mockAgentActorLinePropsWithoutAgentName } from './mock_data';

Vue.use(VueApollo);

describe('AgentActorLine component', () => {
  let wrapper;
  let duoChatAvailableHandler;

  const duoChatAvailableResponse = (duoChatAvailable = true) => ({
    data: { currentUser: { id: 'gid://gitlab/User/1', duoChatAvailable } },
  });

  const createComponent = async ({
    duoChatAvailable = true,
    baseProps = mockAgentActorLineProps,
    ...props
  } = {}) => {
    duoChatAvailableHandler = jest
      .fn()
      .mockResolvedValue(duoChatAvailableResponse(duoChatAvailable));
    wrapper = shallowMountExtended(AgentActorLine, {
      propsData: { ...baseProps, ...props },
      stubs: { GlSprintf, GlTruncate },
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
      apolloProvider: createMockApollo([[duoChatAvailableQuery, duoChatAvailableHandler]]),
    });
    await waitForPromises();
  };

  const findSessionButton = () => wrapper.findComponentByTestId('session-button');
  const findNoAccess = () => wrapper.findComponentByTestId('session-no-access');
  const findNoAccessPopover = () => wrapper.findComponent(GlPopover);
  const findAgentLink = () => wrapper.findByTestId('agent-link');
  const findAgentName = () => wrapper.findByTestId('agent-name');
  const findInitiatorLink = () => wrapper.findByTestId('initiator-link');
  const findInitiatorName = () => wrapper.findByTestId('initiator-name');
  const findFullLineTooltip = () => getBinding(wrapper.element, 'gl-tooltip').value;
  const findSessionLink = () => wrapper.findComponentByTestId('session-link');
  const findAuthorFull = () => wrapper.findByTestId('author-full');
  const findAuthorCompact = () => wrapper.findByTestId('author-compact');
  const normalizedText = () => wrapper.text().replace(/\s+/g, ' ');
  const normalizedAuthorText = () => findAuthorFull().text().replace(/\s+/g, ' ');

  describe('when the current user can view the session', () => {
    beforeEach(() => createComponent());

    it('reads as one sentence naming the agent and the user', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe(
        'Session by Developer Agent on behalf of @nokafor',
      );
    });

    it('opens the session panel when the session is activated', () => {
      jest.spyOn(eventHub, '$emit');

      findSessionButton().vm.$emit('click');

      expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
    });

    it('does not render the no-access state', () => {
      expect(findNoAccess().exists()).toBe(false);
      expect(findNoAccessPopover().exists()).toBe(false);
    });
  });

  describe('when the current user cannot view the session', () => {
    beforeEach(() => createComponent({ canViewSession: false }));

    it('still names the agent and the user', () => {
      expect(wrapper.text()).toContain('Developer Agent');
      expect(wrapper.text()).toContain('@nokafor');
    });

    it('offers no way to open the session', () => {
      expect(findSessionButton().exists()).toBe(false);
    });

    it('renders the session label as an accessible-disabled button', () => {
      expect(findNoAccess().props()).toMatchObject({ disabled: true, accessibleDisabled: true });
    });

    it('explains why the session cannot be opened in a popover on the button', () => {
      expect(findNoAccessPopover().props()).toMatchObject({ triggers: 'hover focus' });
      expect(findNoAccessPopover().props('target')()).toBe(findNoAccess().element);
      expect(findNoAccessPopover().text()).toBe('You do not have access to this session.');
    });

    describe('and Duo is unavailable to them as well', () => {
      beforeEach(() => createComponent({ canViewSession: false, duoChatAvailable: false }));

      it('still blames the missing access, not the platform', () => {
        expect(findNoAccessPopover().text()).toBe('You do not have access to this session.');
      });
    });
  });

  describe('agent name', () => {
    describe('when the agent has a catalog profile', () => {
      beforeEach(() => createComponent({ agentCatalogPath: '/-/ai/catalog/agents/3' }));

      it('links to the profile', () => {
        expect(findAgentLink().attributes('href')).toBe('/-/ai/catalog/agents/3');
      });
    });

    describe('when the agent has no catalog profile', () => {
      beforeEach(() => createComponent());

      it('renders as plain text', () => {
        expect(findAgentLink().exists()).toBe(false);
        expect(findAgentName().text()).toBe('Developer Agent');
      });
    });

    describe.each`
      agentCatalogPath            | findName
      ${'/-/ai/catalog/agents/3'} | ${() => findAgentLink()}
      ${''}                       | ${() => findAgentName()}
    `('when the catalog path is "$agentCatalogPath"', ({ agentCatalogPath, findName }) => {
      describe('when boldAgentName is false', () => {
        beforeEach(() => createComponent({ agentCatalogPath }));

        it('does not bold or unfade the name', () => {
          expect(findName().classes()).not.toContain('gl-font-bold');
          expect(findName().classes().join(' ')).not.toContain('gl-text-default');
        });
      });

      describe('when boldAgentName is true', () => {
        beforeEach(() => createComponent({ agentCatalogPath, boldAgentName: true }));

        it('bolds and unfades the name', () => {
          expect(findName().classes()).toContain('gl-font-bold');
          expect(findName().classes().join(' ')).toContain('gl-text-default');
        });
      });
    });
  });

  describe('when a person started the session', () => {
    beforeEach(() => createComponent());

    it('links them by their profile path', () => {
      expect(findInitiatorLink().attributes('href')).toBe('/nokafor');
    });

    it('attaches the user popover to their link', () => {
      expect(findInitiatorLink().classes()).toContain('js-user-link');
      expect(findInitiatorLink().attributes()).toMatchObject({
        'data-user-id': '7',
        'data-username': 'nokafor',
      });
    });
  });

  describe('when the person has no user id or profile path', () => {
    beforeEach(() => createComponent({ user: { username: 'nokafor' } }));

    it('names them without a link or user popover', () => {
      expect(findInitiatorLink().exists()).toBe(false);
      expect(findInitiatorName().text()).toBe('@nokafor');
    });
  });

  describe('with a session action', () => {
    describe.each`
      triggerSource                          | sessionAction  | sessionFailureReason | text
      ${SESSION_TRIGGER_SOURCE_HUMAN}        | ${'started'}   | ${''}                | ${'Session by Developer Agent started on behalf of @nokafor'}
      ${SESSION_TRIGGER_SOURCE_HUMAN}        | ${'completed'} | ${''}                | ${'Session by Developer Agent completed on behalf of @nokafor'}
      ${SESSION_TRIGGER_SOURCE_HUMAN}        | ${'failed'}    | ${''}                | ${'Session by Developer Agent failed on behalf of @nokafor'}
      ${SESSION_TRIGGER_SOURCE_HUMAN}        | ${'failed'}    | ${'dropped'}         | ${'Session by Developer Agent failed (dropped) on behalf of @nokafor'}
      ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${'started'}   | ${''}                | ${'Session by Developer Agent started, triggered by a schedule'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${'completed'} | ${''}                | ${'Session by Developer Agent completed, triggered by another session'}
      ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${'failed'}    | ${''}                | ${'Session by Developer Agent failed, triggered by a verification check'}
      ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${'failed'}    | ${'stopped'}         | ${'Session by Developer Agent failed (stopped), triggered by GitLab'}
      ${SESSION_TRIGGER_SOURCE_HUMAN}        | ${'stopped'}   | ${''}                | ${'Session by Developer Agent stopped on behalf of @nokafor'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${'stopped'}   | ${''}                | ${'Session by Developer Agent stopped, triggered by another session'}
      ${''}                                  | ${'started'}   | ${''}                | ${'Session by Developer Agent started'}
      ${''}                                  | ${'failed'}    | ${'dropped'}         | ${'Session by Developer Agent failed (dropped)'}
    `(
      'when the trigger is "$triggerSource" and the action is "$sessionAction"',
      ({ triggerSource, sessionAction, sessionFailureReason, text }) => {
        beforeEach(() => createComponent({ triggerSource, sessionAction, sessionFailureReason }));

        it(`reads "${text}"`, () => {
          expect(wrapper.text().replace(/\s+/g, ' ')).toBe(text);
        });
      },
    );

    describe.each`
      description      | user                                                                  | text
      ${'deleted'}     | ${null}                                                               | ${'Session by Developer Agent started on behalf of a deleted user'}
      ${'deactivated'} | ${{ ...mockAgentActorLineProps.user, state: USER_STATE_DEACTIVATED }} | ${'Session by Developer Agent started on behalf of a deactivated user'}
    `('when the person who started the session was $description', ({ user, text }) => {
      beforeEach(() =>
        createComponent({
          triggerSource: SESSION_TRIGGER_SOURCE_HUMAN,
          sessionAction: 'started',
          user,
        }),
      );

      it(`reads "${text}"`, () => {
        expect(wrapper.text().replace(/\s+/g, ' ')).toBe(text);
      });

      it('does not link a person', () => {
        expect(findInitiatorLink().exists()).toBe(false);
      });
    });

    describe.each`
      sessionAction | withAgentName
      ${'UNKNOWN'}  | ${true}
      ${'started'}  | ${false}
    `(
      'when sessionAction is $sessionAction and withAgentName is $withAgentName',
      ({ sessionAction, withAgentName }) => {
        beforeEach(() => createComponent({ sessionAction, withAgentName }));

        it('does not say what happened', () => {
          expect(wrapper.text()).not.toMatch(/started|unknown/i);
        });
      },
    );
  });

  describe('when a known source type started the session', () => {
    it.each`
      triggerSource                          | withAgentName | text
      ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${true}       | ${'Session by Developer Agent triggered by a schedule'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${true}       | ${'Session by Developer Agent triggered by another session'}
      ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${true}       | ${'Session by Developer Agent triggered by a verification check'}
      ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${true}       | ${'Session by Developer Agent triggered by GitLab'}
      ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${false}      | ${'Session triggered by a schedule'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${false}      | ${'Session triggered by another session'}
      ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${false}      | ${'Session triggered by a verification check'}
      ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${false}      | ${'Session triggered by GitLab'}
    `(
      'reads "$text" for $triggerSource when withAgentName is $withAgentName',
      async ({ triggerSource, withAgentName, text }) => {
        await createComponent({ triggerSource, withAgentName });

        expect(wrapper.text().replace(/\s+/g, ' ')).toBe(text);
      },
    );

    it('does not name the account the trigger runs as', async () => {
      await createComponent({ triggerSource: SESSION_TRIGGER_SOURCE_SCHEDULED });

      expect(findInitiatorLink().exists()).toBe(false);
      expect(wrapper.text()).not.toContain('@nokafor');
    });

    it('drops the trigger along with the initiator', async () => {
      await createComponent({
        triggerSource: SESSION_TRIGGER_SOURCE_SCHEDULED,
        withAgentName: false,
        withInitiator: false,
      });

      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session');
    });
  });

  describe('when the person has no user id', () => {
    beforeEach(() => createComponent({ user: { username: 'nokafor', webPath: '/nokafor' } }));

    it('links them by their profile path without a user popover', () => {
      expect(findInitiatorLink().attributes('href')).toBe('/nokafor');
      expect(findInitiatorLink().attributes('data-user-id')).toBeUndefined();
    });
  });

  describe('when the source type has no wording', () => {
    beforeEach(() => createComponent({ triggerSource: 'UNKNOWN', withAgentName: false }));

    it('drops the trigger', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session');
    });
  });

  describe('when a non-human source type started the session', () => {
    beforeEach(() => createComponent({ triggerSource: SESSION_TRIGGER_SOURCE_SCHEDULED }));

    it('does not render a user link', () => {
      expect(findInitiatorLink().exists()).toBe(false);
    });
  });

  describe('when the session had no triggering user', () => {
    beforeEach(() => createComponent({ user: null }));

    it('drops the on-behalf-of clause', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session by Developer Agent');
    });

    it('renders no user link', () => {
      expect(findInitiatorLink().exists()).toBe(false);
    });
  });

  describe('while the Duo availability answer is still in flight', () => {
    beforeEach(() => {
      wrapper = shallowMountExtended(AgentActorLine, {
        propsData: mockAgentActorLineProps,
        stubs: { GlSprintf },
        apolloProvider: createMockApollo([[duoChatAvailableQuery, jest.fn()]]),
      });
    });

    it('does not yet render the session as unavailable', () => {
      expect(findNoAccess().exists()).toBe(false);
      expect(findSessionButton().exists()).toBe(false);
    });

    it('still names the agent and the user', () => {
      expect(wrapper.text()).toContain('Developer Agent');
      expect(wrapper.text()).toContain('@nokafor');
    });
  });

  describe('when the viewer can read the session but Duo is unavailable', () => {
    beforeEach(() => createComponent({ duoChatAvailable: false }));

    it('offers no way to open the session, which could not open anyway', () => {
      expect(findSessionButton().exists()).toBe(false);
    });

    it('blames the unavailable platform rather than the viewer', () => {
      expect(findNoAccessPopover().text()).toBe('GitLab Duo Agent Platform is not available.');
    });

    it('still names the agent and the user', () => {
      expect(wrapper.text()).toContain('Developer Agent');
      expect(wrapper.text()).toContain('@nokafor');
    });
  });

  describe('when no agent name is given', () => {
    beforeEach(() => createComponent({ baseProps: mockAgentActorLinePropsWithoutAgentName }));

    it('leaves the agent out of the sentence', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session on behalf of @nokafor');
    });

    it('renders no agent name', () => {
      expect(findAgentLink().exists()).toBe(false);
      expect(findAgentName().exists()).toBe(false);
    });
  });

  describe('when the agent name is suppressed', () => {
    beforeEach(() => createComponent({ withAgentName: false }));

    it('drops it from the sentence', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session on behalf of @nokafor');
    });
  });

  describe('when the initiator is suppressed', () => {
    beforeEach(() => createComponent({ withInitiator: false }));

    it('drops it from the sentence', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session by Developer Agent');
    });
  });

  describe('when both are suppressed', () => {
    beforeEach(() => createComponent({ withAgentName: false, withInitiator: false }));

    it('keeps the session label and its button', () => {
      expect(wrapper.text().replace(/\s+/g, ' ')).toBe('Session');
      expect(findSessionButton().exists()).toBe(true);
    });
  });

  describe('full line tooltip', () => {
    describe('when the surface drops words', () => {
      describe('and the initiator was dropped', () => {
        beforeEach(() => createComponent({ withInitiator: false }));

        it('shows the full line, naming the agent and the user', () => {
          expect(findFullLineTooltip()).toEqual({
            title: 'Session by Developer Agent on behalf of @nokafor',
            disabled: false,
          });
        });
      });

      describe('and the agent name is suppressed too', () => {
        beforeEach(() =>
          createComponent({
            withAgentName: false,
            withInitiator: false,
          }),
        );

        it('shows the sentence without the agent', () => {
          expect(findFullLineTooltip()).toEqual({
            title: 'Session on behalf of @nokafor',
            disabled: false,
          });
        });
      });

      describe('and the session says what happened', () => {
        beforeEach(() =>
          createComponent({
            sessionAction: 'failed',
            sessionFailureReason: 'dropped',
            withInitiator: false,
          }),
        );

        it('shows the full line with what happened and the reason', () => {
          expect(findFullLineTooltip()).toEqual({
            title: 'Session by Developer Agent failed (dropped) on behalf of @nokafor',
            disabled: false,
          });
        });
      });

      describe('and a trigger started the session that says what happened', () => {
        beforeEach(() =>
          createComponent({
            triggerSource: SESSION_TRIGGER_SOURCE_SCHEDULED,
            sessionAction: 'started',
            withInitiator: false,
          }),
        );

        it('shows the full line with the trigger', () => {
          expect(findFullLineTooltip()).toEqual({
            title: 'Session by Developer Agent started, triggered by a schedule',
            disabled: false,
          });
        });
      });

      describe('and nothing was dropped', () => {
        beforeEach(() => createComponent({ withInitiator: true }));

        it('is disabled, since the tooltip would repeat the visible line', () => {
          expect(findFullLineTooltip().disabled).toBe(true);
        });
      });

      describe('and there is no initiator or trigger to drop', () => {
        beforeEach(() =>
          createComponent({
            user: null,
            triggerSource: 'UNKNOWN',
            withInitiator: false,
          }),
        );

        it('is disabled, since the full line is the visible line', () => {
          expect(findFullLineTooltip().disabled).toBe(true);
        });
      });

      it.each`
        triggerSource                          | title
        ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${'Session by Developer Agent triggered by a schedule'}
        ${SESSION_TRIGGER_SOURCE_FLOW}         | ${'Session by Developer Agent triggered by another session'}
        ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${'Session by Developer Agent triggered by a verification check'}
        ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${'Session by Developer Agent triggered by GitLab'}
      `('words the tooltip as "$title" for $triggerSource', async ({ triggerSource, title }) => {
        await createComponent({ triggerSource, withInitiator: false });

        expect(findFullLineTooltip()).toEqual({ title, disabled: false });
      });
    });
  });

  describe('as the author part of the v7 line', () => {
    const createAuthorPart = (props = {}) =>
      createComponent({ part: AGENT_ACTOR_LINE_PART_AUTHOR, ...props });

    describe('when a person started the session', () => {
      beforeEach(() => createAuthorPart({ agentCatalogPath: '/-/ai/catalog/agents/3' }));

      it('names the agent on behalf of the person, without the session', () => {
        expect(normalizedAuthorText()).toBe('Developer Agent on behalf of @nokafor');
      });

      it('has a version without the person for narrow containers', () => {
        expect(findAuthorCompact().text()).toBe('Developer Agent');
      });

      it('links the agent to its catalog profile', () => {
        expect(findAgentLink().attributes('href')).toBe('/-/ai/catalog/agents/3');
      });

      it('links the person to their profile with a user popover', () => {
        expect(findInitiatorLink().attributes()).toMatchObject({
          href: '/nokafor',
          'data-user-id': '7',
          'data-username': 'nokafor',
        });
      });

      it('does not ask whether Duo is available', () => {
        expect(duoChatAvailableHandler).not.toHaveBeenCalled();
      });
    });

    describe('when the agent has no catalog profile', () => {
      beforeEach(() => createAuthorPart());

      it('renders the agent name as plain text', () => {
        expect(findAgentLink().exists()).toBe(false);
        expect(findAgentName().text()).toBe('Developer Agent');
      });
    });

    describe('when the person has no profile path', () => {
      beforeEach(() => createAuthorPart({ user: { username: 'nokafor' } }));

      it('names them without a link', () => {
        expect(findInitiatorLink().exists()).toBe(false);
        expect(findInitiatorName().text()).toBe('@nokafor');
      });
    });

    describe('when the person who started the session was deleted', () => {
      beforeEach(() => createAuthorPart({ user: null }));

      it('names a deleted user without a link', () => {
        expect(normalizedAuthorText()).toBe('Developer Agent on behalf of a deleted user');
        expect(findInitiatorLink().exists()).toBe(false);
      });
    });

    describe('when the person who started the session was deactivated', () => {
      beforeEach(() =>
        createAuthorPart({
          user: { ...mockAgentActorLineProps.user, state: USER_STATE_DEACTIVATED },
        }),
      );

      it('names a deactivated user without a link', () => {
        expect(normalizedAuthorText()).toBe('Developer Agent on behalf of a deactivated user');
        expect(findInitiatorLink().exists()).toBe(false);
      });
    });

    describe('when the initiator is left out', () => {
      beforeEach(() => createAuthorPart({ withInitiator: false }));

      it('names only the agent', () => {
        expect(normalizedText()).toBe('Developer Agent');
      });

      it('has no separate version for narrow containers', () => {
        expect(findAuthorCompact().exists()).toBe(false);
      });
    });

    it.each`
      triggerSource                          | expected
      ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${'Developer Agent triggered by a schedule'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${'Developer Agent triggered by another session'}
      ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${'Developer Agent triggered by a verification check'}
      ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${'Developer Agent triggered by GitLab'}
    `('reads "$expected" for $triggerSource', async ({ triggerSource, expected }) => {
      await createAuthorPart({ triggerSource });

      expect(normalizedAuthorText()).toBe(expected);
    });
  });

  describe('as the session part of the v7 line', () => {
    const createSessionPart = (props = {}) =>
      createComponent({
        part: AGENT_ACTOR_LINE_PART_SESSION,
        sessionWebPath: '/group/project/-/automate/agent-sessions/42',
        ...props,
      });

    const clickSessionLink = (eventInit = {}) => {
      const event = { preventDefault: jest.fn(), ...eventInit };
      findSessionLink().vm.$emit('click', event);
      return event;
    };

    beforeEach(() => {
      jest.spyOn(eventHub, '$emit');
    });

    describe('when the current user can view the session', () => {
      beforeEach(() => createSessionPart());

      it('renders only the session link, without the agent or the person', () => {
        expect(normalizedText()).toBe('· Session');
      });

      it('links to the session page', () => {
        expect(findSessionLink().attributes('href')).toBe(
          '/group/project/-/automate/agent-sessions/42',
        );
      });

      it('names the agent and the person in the accessible name', () => {
        expect(findSessionLink().attributes('aria-label')).toBe(
          'Session by Developer Agent on behalf of @nokafor',
        );
      });

      it('opens the session in the panel on click', () => {
        const event = clickSessionLink();

        expect(event.preventDefault).toHaveBeenCalled();
        expect(eventHub.$emit).toHaveBeenCalledWith(SHOW_SESSION, { id: 42 });
      });

      describe('when a modifier key is held', () => {
        it('leaves the click to the browser', () => {
          const event = clickSessionLink({ metaKey: true });

          expect(event.preventDefault).not.toHaveBeenCalled();
          expect(eventHub.$emit).not.toHaveBeenCalled();
        });
      });
    });

    describe('when the person who started the session was deleted', () => {
      beforeEach(() => createSessionPart({ user: null }));

      it('names a deleted user in the accessible name', () => {
        expect(findSessionLink().attributes('aria-label')).toBe(
          'Session by Developer Agent on behalf of a deleted user',
        );
      });
    });

    describe('when the person who started the session was deactivated', () => {
      beforeEach(() =>
        createSessionPart({
          user: { ...mockAgentActorLineProps.user, state: USER_STATE_DEACTIVATED },
        }),
      );

      it('names a deactivated user in the accessible name', () => {
        expect(findSessionLink().attributes('aria-label')).toBe(
          'Session by Developer Agent on behalf of a deactivated user',
        );
      });
    });

    describe('when Duo is unavailable', () => {
      beforeEach(() => createSessionPart({ duoChatAvailable: false }));

      it('follows the link to the session page', () => {
        const event = clickSessionLink();

        expect(event.preventDefault).not.toHaveBeenCalled();
        expect(eventHub.$emit).not.toHaveBeenCalled();
      });
    });

    describe('when the current user cannot view the session', () => {
      beforeEach(() => createSessionPart({ canViewSession: false }));

      it('renders nothing', () => {
        expect(findSessionLink().exists()).toBe(false);
        expect(findNoAccess().exists()).toBe(false);
        expect(normalizedText()).toBe('');
      });
    });

    describe('when the session has no web path', () => {
      beforeEach(() => createSessionPart({ sessionWebPath: '' }));

      it('renders nothing', () => {
        expect(findSessionLink().exists()).toBe(false);
        expect(normalizedText()).toBe('');
      });
    });

    it.each`
      triggerSource                          | expected
      ${SESSION_TRIGGER_SOURCE_SCHEDULED}    | ${'Session by Developer Agent triggered by a schedule'}
      ${SESSION_TRIGGER_SOURCE_FLOW}         | ${'Session by Developer Agent triggered by another session'}
      ${SESSION_TRIGGER_SOURCE_VERIFICATION} | ${'Session by Developer Agent triggered by a verification check'}
      ${SESSION_TRIGGER_SOURCE_SYSTEM}       | ${'Session by Developer Agent triggered by GitLab'}
    `(
      'names the trigger in the accessible name for $triggerSource',
      async ({ triggerSource, expected }) => {
        await createSessionPart({ triggerSource });

        expect(findSessionLink().attributes('aria-label')).toBe(expected);
      },
    );
  });
});
