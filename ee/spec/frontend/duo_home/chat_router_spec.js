import DuoAgenticChatLight from 'ee/ai/duo_agentic_chat/components/duo_agentic_chat_state_manager_light.vue';
import { createDuoHomeChatRouter } from 'ee/duo_home/chat_router';
import {
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
  CLASSIC_CHAT_SHOW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';

describe('createDuoHomeChatRouter', () => {
  const defaultProps = { userId: 'gid://gitlab/User/1', isAgenticAvailable: true };
  const chatConfiguration = { defaultProps };

  const findRouteRecord = (router, name) =>
    router.options.routes.find((route) => route.name === name);

  const resolveMatches = (router, name) => {
    const resolution = router.resolve({ name });
    // vue-router@3 nests the resolved location; vue-router@4 returns it.
    return (resolution.resolved || resolution).matched;
  };

  it('registers the same agentic chat routes as the AI panel router', () => {
    const router = createDuoHomeChatRouter(chatConfiguration);

    [AGENTIC_CHAT_SHOW_ROUTE, AGENTIC_CHAT_NEW_ROUTE, AGENTIC_CHAT_HISTORY_ROUTE].forEach(
      (name) => {
        expect(resolveMatches(router, name)).toHaveLength(1);
      },
    );
  });

  it('registers no classic routes: classic-only users get the page placeholder', () => {
    const router = createDuoHomeChatRouter(chatConfiguration);

    expect(findRouteRecord(router, CLASSIC_CHAT_SHOW_ROUTE)).toBeUndefined();
  });

  const agenticEmbedProps = {
    chatPromptPlaceholder: 'What would you like to work on?',
  };

  it.each`
    routeName                     | mode
    ${AGENTIC_CHAT_SHOW_ROUTE}    | ${'active'}
    ${AGENTIC_CHAT_NEW_ROUTE}     | ${'new'}
    ${AGENTIC_CHAT_HISTORY_ROUTE} | ${'history'}
  `(
    'wires $routeName to the light state manager with mode $mode and the default props',
    ({ routeName, mode }) => {
      const router = createDuoHomeChatRouter(chatConfiguration);

      const record = findRouteRecord(router, routeName);

      expect(record.component).toBe(DuoAgenticChatLight);
      expect(record.props).toEqual({ ...defaultProps, mode, ...agenticEmbedProps });
    },
  );
});
