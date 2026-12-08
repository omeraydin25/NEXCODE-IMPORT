import {
  getNamespaceIndexComponent,
  getMcpServersIndexComponent,
  getPreviousRoute,
  setPreviousRoute,
  getDefaultRouteForTab,
  getMfePocRedirect,
  isMfePocEnabled,
} from 'ee/ai/duo_agents_platform/router/utils';
import {
  AGENTIC_CHAT_SHOW_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_BLOCKED_ROUTE,
  CLASSIC_CHAT_SHOW_ROUTE,
  CLASSIC_CHAT_NEW_ROUTE,
  CLASSIC_CHAT_HISTORY_ROUTE,
  AGENTS_PLATFORM_INDEX_ROUTE,
  MFE_POC_ROUTE,
  MFE_POC_NEW_ROUTE,
} from 'ee/ai/duo_agents_platform/router/constants';

import ProjectAgentsPlatformIndex from 'ee/ai/duo_agents_platform/namespace/project/project_agents_platform_index.vue';
import UserAgentsPlatformIndex from 'ee/ai/duo_agents_platform/namespace/user/user_agents_platform_index.vue';
import ProjectMcpServersIndex from 'ee/ai/duo_agents_platform/namespace/project/project_mcp_servers_index.vue';
import GroupMcpServersIndex from 'ee/ai/duo_agents_platform/namespace/group/group_mcp_servers_index.vue';
import AgentSessionInbox from 'ee/ai/duo_agents_platform/panel/agent_session_inbox.vue';

describe('getNamespaceIndexComponent', () => {
  describe('when namespace is not provided', () => {
    it('throws an error', () => {
      expect(() => getNamespaceIndexComponent()).toThrow(
        'The namespace argument must be passed to the Vue Router',
      );
    });
  });

  it.each`
    namespace       | expectedComponent             | expectedComponentName
    ${'project'}    | ${ProjectAgentsPlatformIndex} | ${'ProjectAgentsPlatformIndex'}
    ${'user'}       | ${UserAgentsPlatformIndex}    | ${'UserAgentsPlatformIndex'}
    ${'side_panel'} | ${AgentSessionInbox}          | ${'AgentSessionInbox'}
    ${'group'}      | ${undefined}                  | ${'undefined'}
    ${'unknown'}    | ${undefined}                  | ${'undefined'}
  `(
    'returns $expectedComponentName when namespace is $namespace',
    ({ namespace, expectedComponent }) => {
      expect(getNamespaceIndexComponent(namespace)).toBe(expectedComponent);
    },
  );
});

describe('getMcpServersIndexComponent', () => {
  describe('when namespace is not provided', () => {
    it('throws an error', () => {
      expect(() => getMcpServersIndexComponent()).toThrow(
        'The namespace argument must be passed to the Vue Router',
      );
    });
  });

  it.each`
    namespace    | expectedComponent         | expectedComponentName
    ${'project'} | ${ProjectMcpServersIndex} | ${'ProjectMcpServersIndex'}
    ${'group'}   | ${GroupMcpServersIndex}   | ${'GroupMcpServersIndex'}
    ${'user'}    | ${undefined}              | ${'undefined'}
    ${'unknown'} | ${undefined}              | ${'undefined'}
  `(
    'returns $expectedComponentName when namespace is $namespace',
    ({ namespace, expectedComponent }) => {
      expect(getMcpServersIndexComponent(namespace)).toBe(expectedComponent);
    },
  );
});

describe('Previous route', () => {
  beforeEach(() => {
    setPreviousRoute(null);
  });

  it('sets and gets a route', () => {
    const route = { name: 'test_route', params: { id: '123' } };
    setPreviousRoute(route);
    expect(getPreviousRoute()).toBe(route);
  });

  it('returns null when not set', () => {
    expect(getPreviousRoute()).toBeNull();
  });
});

describe('getDefaultRouteForTab', () => {
  describe('when the MFE POC is disabled', () => {
    it.each`
      tab           | isAgenticMode | expected
      ${'chat'}     | ${true}       | ${AGENTIC_CHAT_SHOW_ROUTE}
      ${'chat'}     | ${false}      | ${CLASSIC_CHAT_SHOW_ROUTE}
      ${'history'}  | ${true}       | ${AGENTIC_CHAT_HISTORY_ROUTE}
      ${'history'}  | ${false}      | ${CLASSIC_CHAT_HISTORY_ROUTE}
      ${'sessions'} | ${true}       | ${AGENTS_PLATFORM_INDEX_ROUTE}
    `('maps $tab (agentic=$isAgenticMode) to $expected', ({ tab, isAgenticMode, expected }) => {
      expect(getDefaultRouteForTab(tab, isAgenticMode)).toBe(expected);
    });
  });

  describe('when the MFE POC is enabled', () => {
    it('routes the chat tab to the MFE chat route', () => {
      expect(getDefaultRouteForTab('chat', true, true)).toBe(MFE_POC_ROUTE);
    });

    it('routes the new-chat tab to the MFE new-chat route', () => {
      expect(getDefaultRouteForTab('new', true, true)).toBe(MFE_POC_NEW_ROUTE);
    });

    it('keeps the history tab on the native agentic history route', () => {
      expect(getDefaultRouteForTab('history', true, true)).toBe(AGENTIC_CHAT_HISTORY_ROUTE);
    });

    it.each`
      tab          | expected
      ${'chat'}    | ${CLASSIC_CHAT_SHOW_ROUTE}
      ${'new'}     | ${CLASSIC_CHAT_NEW_ROUTE}
      ${'history'} | ${CLASSIC_CHAT_HISTORY_ROUTE}
    `('keeps classic chat native: $tab maps to $expected', ({ tab, expected }) => {
      expect(getDefaultRouteForTab(tab, false, true)).toBe(expected);
    });

    it('leaves other tabs (sessions) on their native route', () => {
      expect(getDefaultRouteForTab('sessions', true, true)).toBe(AGENTS_PLATFORM_INDEX_ROUTE);
    });
  });
});

describe('isMfePocEnabled', () => {
  let originalGon;

  beforeEach(() => {
    originalGon = window.gon;
  });

  afterEach(() => {
    window.gon = originalGon;
  });

  it.each`
    flag     | mfeLocalMode | mfeServerOrigin       | expected
    ${true}  | ${false}     | ${'https://mfe.test'} | ${true}
    ${true}  | ${true}      | ${null}               | ${true}
    ${true}  | ${false}     | ${null}               | ${false}
    ${false} | ${true}      | ${'https://mfe.test'} | ${false}
  `(
    'is $expected with flag=$flag, localMode=$mfeLocalMode, origin=$mfeServerOrigin',
    ({ flag, mfeLocalMode, mfeServerOrigin, expected }) => {
      window.gon = { features: { mfeDuoChatPoc: flag } };

      expect(isMfePocEnabled({ mfeLocalMode, mfeServerOrigin })).toBe(expected);
    },
  );

  it('is false without settings', () => {
    window.gon = { features: { mfeDuoChatPoc: true } };

    expect(isMfePocEnabled()).toBe(false);
  });
});

describe('getMfePocRedirect', () => {
  it.each`
    routeName                     | expected
    ${AGENTIC_CHAT_SHOW_ROUTE}    | ${MFE_POC_ROUTE}
    ${AGENTIC_CHAT_NEW_ROUTE}     | ${MFE_POC_NEW_ROUTE}
    ${AGENTIC_CHAT_BLOCKED_ROUTE} | ${MFE_POC_ROUTE}
    ${CLASSIC_CHAT_SHOW_ROUTE}    | ${null}
    ${CLASSIC_CHAT_NEW_ROUTE}     | ${null}
    ${AGENTIC_CHAT_HISTORY_ROUTE} | ${null}
    ${MFE_POC_ROUTE}              | ${null}
  `('maps $routeName to $expected', ({ routeName, expected }) => {
    expect(getMfePocRedirect(routeName)).toBe(expected);
  });
});
