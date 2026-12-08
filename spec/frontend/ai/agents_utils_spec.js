import {
  isAgentSessionAction,
  noteAgentSession,
  parseAgentPresence,
  userIsAgent,
  userHasFlowTriggerEvent,
  userDisabledReason,
  userIsDisabled,
  userDisabledAttributes,
} from '~/ai/agents_utils';
import { FLOW_TRIGGER_EVENTS } from '~/vue_shared/constants';

describe('Agents utils', () => {
  const noAutomationsForThisEventMessage = 'No automations for this event';
  const cannotBeAssignedMessage = 'Cannot be assigned';

  // non-agent users
  const undefinedUser = null;
  const unknownUser = {};

  // human users
  const humanUser = {
    compositeIdentityEnforced: false,
  };
  const disabledHumanUserWithReason = {
    compositeIdentityEnforced: false,
    disabled: true,
    disabledReason: 'User is disabled',
  };
  const disabledHumanUserWithNoReason = {
    compositeIdentityEnforced: false,
    disabled: true,
    disabledReason: null,
  };

  // agents with duoStatus attributes
  const agentWithDuoStatus = {
    compositeIdentityEnforced: true,
    duoStatus: {
      disabled: false,
      flowTriggerEvents: [],
    },
  };
  const agentWithDuoStatusAndAssignTrigger = {
    compositeIdentityEnforced: true,
    duoStatus: {
      disabled: false,
      flowTriggerEvents: [FLOW_TRIGGER_EVENTS.ASSIGN],
    },
  };
  const disabledAgentWithDuoStatusAndReason = {
    compositeIdentityEnforced: true,
    duoStatus: {
      disabled: true,
      disabledReason: 'User is disabled',
    },
  };
  const disabledAgentWithDuoStatusAndNoReason = {
    compositeIdentityEnforced: true,
    duoStatus: {
      disabled: true,
      disabledReason: null,
    },
  };

  // agents with flat snake_case attributes
  const agentWithSnakeCase = {
    composite_identity_enforced: true,
    disabled: false,
    flow_trigger_events: [],
  };
  const agentWithSnakeCaseAndAssignTrigger = {
    composite_identity_enforced: true,
    disabled: false,
    flow_trigger_events: [FLOW_TRIGGER_EVENTS.ASSIGN],
  };
  const disabledAgentWithSnakeCaseAndReason = {
    composite_identity_enforced: true,
    disabled: true,
    disabled_reason: 'User is disabled',
  };
  const disabledAgentWithSnakeCaseAndNoReason = {
    composite_identity_enforced: true,
    disabled: true,
    disabled_reason: null,
  };

  // agents with flat camelCase attributes
  const agentWithCamelCase = {
    compositeIdentityEnforced: true,
    disabled: false,
    flowTriggerEvents: [],
  };
  const agentWithCamelCaseAndAssignTrigger = {
    compositeIdentityEnforced: true,
    disabled: false,
    flowTriggerEvents: [FLOW_TRIGGER_EVENTS.ASSIGN],
  };
  const disabledAgentWithCamelCaseAndReason = {
    compositeIdentityEnforced: true,
    disabled: true,
    disabledReason: 'User is disabled',
  };
  const disabledAgentWithCamelCaseAndNoReason = {
    compositeIdentityEnforced: true,
    disabled: true,
    disabledReason: null,
  };

  describe('userIsAgent', () => {
    it.each([
      [undefinedUser, false],
      [unknownUser, false],
      [humanUser, false],
      [agentWithDuoStatus, true],
      [agentWithCamelCase, true],
      [agentWithSnakeCase, true],
    ])('with %s returns %s', (user, expected) => {
      expect(userIsAgent(user)).toBe(expected);
    });
  });

  describe('userHasFlowTriggerEvent', () => {
    it.each([
      [undefinedUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [unknownUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [humanUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, false],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, false],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, false],
    ])('with %s returns %s', (user, trigger, expected) => {
      expect(userHasFlowTriggerEvent(user, trigger)).toBe(expected);
    });
  });

  describe('userDisabledReason', () => {
    it.each([
      [undefinedUser, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [unknownUser, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [humanUser, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, null],
      [disabledAgentWithDuoStatusAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, cannotBeAssignedMessage],
      [disabledAgentWithSnakeCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, cannotBeAssignedMessage],
      [disabledAgentWithCamelCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, cannotBeAssignedMessage],
      [disabledHumanUserWithNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, cannotBeAssignedMessage],
      [
        disabledHumanUserWithReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        disabledHumanUserWithReason.disabledReason,
      ],
      [
        agentWithDuoStatusAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        noAutomationsForThisEventMessage,
      ],
      [
        agentWithCamelCaseAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        noAutomationsForThisEventMessage,
      ],
      [
        agentWithSnakeCaseAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        noAutomationsForThisEventMessage,
      ],
      [
        disabledAgentWithDuoStatusAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        disabledAgentWithDuoStatusAndReason.duoStatus.disabledReason,
      ],
      [
        disabledAgentWithSnakeCaseAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        disabledAgentWithSnakeCaseAndReason.disabled_reason,
      ],
      [
        disabledAgentWithCamelCaseAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        disabledAgentWithCamelCaseAndReason.disabledReason,
      ],
    ])('with %s returns %s', (user, trigger, expected) => {
      expect(userDisabledReason(user, trigger)).toBe(expected);
    });
  });

  describe('userIsDisabled', () => {
    it.each([
      [undefinedUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [unknownUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [humanUser, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [disabledHumanUserWithReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, false],
      [disabledAgentWithDuoStatusAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [disabledAgentWithSnakeCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [disabledAgentWithCamelCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, true],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, true],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.MENTION, true],
      [disabledAgentWithDuoStatusAndReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [disabledAgentWithSnakeCaseAndReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
      [disabledAgentWithCamelCaseAndReason, FLOW_TRIGGER_EVENTS.ASSIGN, true],
    ])('with %s returns %s', (user, trigger, expected) => {
      expect(userIsDisabled(user, trigger)).toBe(expected);
    });
  });

  describe('userDisabledAttributes', () => {
    const disabled = {
      isDisabled: true,
    };
    const notDisabled = {
      isDisabled: false,
    };
    const disabledWithNoReason = {
      ...disabled,
      disabledReason: cannotBeAssignedMessage,
    };

    it.each([
      [undefinedUser, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [unknownUser, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [humanUser, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [agentWithDuoStatusAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [agentWithCamelCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [agentWithSnakeCaseAndAssignTrigger, FLOW_TRIGGER_EVENTS.ASSIGN, notDisabled],
      [disabledAgentWithDuoStatusAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, disabledWithNoReason],
      [disabledAgentWithSnakeCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, disabledWithNoReason],
      [disabledAgentWithCamelCaseAndNoReason, FLOW_TRIGGER_EVENTS.ASSIGN, disabledWithNoReason],
      [
        disabledHumanUserWithReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        { ...disabled, disabledReason: disabledHumanUserWithReason.disabledReason },
      ],
      [
        disabledAgentWithDuoStatusAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        {
          ...disabled,
          disabledReason: disabledAgentWithDuoStatusAndReason.duoStatus.disabledReason,
        },
      ],
      [
        disabledAgentWithSnakeCaseAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        { ...disabled, disabledReason: disabledAgentWithSnakeCaseAndReason.disabled_reason },
      ],
      [
        disabledAgentWithCamelCaseAndReason,
        FLOW_TRIGGER_EVENTS.ASSIGN,
        { ...disabled, disabledReason: disabledAgentWithCamelCaseAndReason.disabledReason },
      ],
      [
        agentWithDuoStatusAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        { ...disabled, disabledReason: noAutomationsForThisEventMessage },
      ],
      [
        agentWithCamelCaseAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        { ...disabled, disabledReason: noAutomationsForThisEventMessage },
      ],
      [
        agentWithSnakeCaseAndAssignTrigger,
        FLOW_TRIGGER_EVENTS.MENTION,
        { ...disabled, disabledReason: noAutomationsForThisEventMessage },
      ],
    ])('with %s returns %s', (user, trigger, expected) => {
      expect(userDisabledAttributes(user, trigger)).toEqual(expected);
    });
  });

  describe('parseAgentPresence', () => {
    const graphqlPresence = {
      sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
      agentName: 'Developer Agent',
      triggerSource: 'HUMAN',
      sourceLink: null,
      user: { id: 'gid://gitlab/User/7', username: 'root', webPath: '/root' },
      userPermissions: { readDuoWorkflow: true },
    };

    it('returns the GraphQL shape as is', () => {
      expect(parseAgentPresence(graphqlPresence)).toEqual(graphqlPresence);
    });

    it('converts the REST shape to camelCase, including nested objects', () => {
      expect(
        parseAgentPresence({
          session_id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
          agent_name: 'Developer Agent',
          trigger_source: 'HUMAN',
          source_link: null,
          user: { id: 'gid://gitlab/User/7', username: 'root', web_path: '/root' },
          user_permissions: { read_duo_workflow: true },
        }),
      ).toEqual(graphqlPresence);
    });

    describe.each`
      description             | presence
      ${'missing'}            | ${undefined}
      ${'null'}               | ${null}
      ${'without agent name'} | ${{ ...graphqlPresence, agentName: null }}
      ${'without session'}    | ${{ ...graphqlPresence, sessionId: null }}
    `('when the presence is $description', ({ presence }) => {
      it('returns null', () => {
        expect(parseAgentPresence(presence)).toBeNull();
      });
    });
  });

  describe('noteAgentSession', () => {
    const glFeatures = { agentPresenceConsolidation: true };
    const presence = {
      agent_name: 'Developer Agent',
      agent_catalog_web_path: '/-/ai/catalog/agents/3',
      session_id: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
      trigger_source: 'HUMAN',
      user: { id: 'gid://gitlab/User/7', username: 'nokafor', web_path: '/nokafor' },
      user_permissions: { read_duo_workflow: true },
    };
    const note = { presence, action: 'FAILED', failureReason: 'dropped' };
    let session;

    describe('when agentPresenceConsolidation is enabled', () => {
      describe('when a session posted the note', () => {
        beforeEach(() => {
          session = noteAgentSession(glFeatures, note);
        });

        it('returns the lowercased session action and the actor line props', () => {
          expect(session).toEqual({
            sessionAction: 'failed',
            actorLineProps: {
              agentName: 'Developer Agent',
              agentCatalogPath: '/-/ai/catalog/agents/3',
              sessionId: 'gid://gitlab/Ai::DuoWorkflows::Workflow/42',
              triggerSource: 'HUMAN',
              user: { id: 'gid://gitlab/User/7', username: 'nokafor', webPath: '/nokafor' },
              canViewSession: true,
              sessionAction: 'failed',
              sessionFailureReason: 'dropped',
            },
          });
        });
      });

      describe('when no session posted the note', () => {
        beforeEach(() => {
          session = noteAgentSession(glFeatures, { ...note, presence: null });
        });

        it('returns null', () => {
          expect(session).toBeNull();
        });
      });

      describe.each`
        description                       | userPermissions
        ${'cannot read the session'}      | ${{ read_duo_workflow: false }}
        ${'has no permissions available'} | ${null}
      `('when the viewer $description', ({ userPermissions }) => {
        beforeEach(() => {
          session = noteAgentSession(glFeatures, {
            ...note,
            presence: { ...presence, user_permissions: userPermissions },
          });
        });

        it('marks the session as not openable', () => {
          expect(session.actorLineProps.canViewSession).toBe(false);
        });
      });

      describe.each`
        description              | action       | expected
        ${'a lowercase action'}  | ${'failed'}  | ${'failed'}
        ${'an uppercase action'} | ${'FAILED'}  | ${'failed'}
        ${'an unknown action'}   | ${'unknown'} | ${''}
        ${'no action'}           | ${null}      | ${''}
      `('when the note has $description', ({ action, expected }) => {
        beforeEach(() => {
          session = noteAgentSession(glFeatures, { ...note, action });
        });

        it('returns it lowercased, or empty when it is not a session action', () => {
          expect(session.sessionAction).toBe(expected);
        });
      });
    });

    describe.each`
      description                 | flags
      ${'the flag is disabled'}   | ${{ agentPresenceConsolidation: false }}
      ${'no flags are available'} | ${undefined}
    `('when $description', ({ flags }) => {
      beforeEach(() => {
        session = noteAgentSession(flags, note);
      });

      it('returns null', () => {
        expect(session).toBeNull();
      });
    });
  });

  describe('isAgentSessionAction', () => {
    it.each`
      action         | expected
      ${'started'}   | ${true}
      ${'completed'} | ${true}
      ${'failed'}    | ${true}
      ${'stopped'}   | ${true}
      ${'STARTED'}   | ${false}
      ${'unknown'}   | ${false}
      ${''}          | ${false}
      ${null}        | ${false}
    `('returns $expected for $action', ({ action, expected }) => {
      expect(isAgentSessionAction(action)).toBe(expected);
    });
  });
});
