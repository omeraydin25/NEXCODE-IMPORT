import {
  AGENT_PLATFORM_PROJECT_PAGE,
  AGENT_PLATFORM_GROUP_PAGE,
  AGENT_PLATFORM_USER_PAGE,
  AGENT_PLATFORM_SIDE_PANEL_PAGE,
} from '../constants';
import ProjectAgentsPlatformIndex from '../namespace/project/project_agents_platform_index.vue';
import userAgentsPlatformIndex from '../namespace/user/user_agents_platform_index.vue';
import AgentSessionInbox from '../panel/agent_session_inbox.vue';
import ProjectMcpServersIndex from '../namespace/project/project_mcp_servers_index.vue';
import GroupMcpServersIndex from '../namespace/group/group_mcp_servers_index.vue';
import {
  AGENTIC_CHAT_BLOCKED_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
  MFE_POC_ROUTE,
  MFE_POC_NEW_ROUTE,
} from './constants';

export { getDefaultRouteForTab } from './default_route';

export const getNamespaceIndexComponent = (namespace) => {
  if (!namespace) {
    throw new Error(`The namespace argument must be passed to the Vue Router`);
  }

  const componentMappings = {
    [AGENT_PLATFORM_PROJECT_PAGE]: ProjectAgentsPlatformIndex,
    [AGENT_PLATFORM_USER_PAGE]: userAgentsPlatformIndex,
    [AGENT_PLATFORM_SIDE_PANEL_PAGE]: AgentSessionInbox,
  };

  return componentMappings[namespace];
};

export const getMcpServersIndexComponent = (namespace) => {
  if (!namespace) {
    throw new Error(`The namespace argument must be passed to the Vue Router`);
  }

  const componentMappings = {
    [AGENT_PLATFORM_PROJECT_PAGE]: ProjectMcpServersIndex,
    [AGENT_PLATFORM_GROUP_PAGE]: GroupMcpServersIndex,
  };

  return componentMappings[namespace];
};

let previousRoute = null;
export const getPreviousRoute = () => previousRoute;
export const setPreviousRoute = (route) => {
  previousRoute = route;
};

/**
 * Whether the MFE POC takes over the Chat tab. Needs the feature flag and a
 * source for the remote: same-origin assets (local mode) or an explicitly
 * configured server origin. Without either the native chat path is used, so
 * nothing fetches a missing remote.
 * @param {Object} options
 * @param {boolean} options.mfeLocalMode - Serve the remote from the monolith's assets
 * @param {string|null} options.mfeServerOrigin - Origin serving mf-manifest.json
 * @returns {boolean}
 */
export const isMfePocEnabled = ({ mfeLocalMode = false, mfeServerOrigin = null } = {}) =>
  Boolean(window.gon?.features?.mfeDuoChatPoc) && (mfeLocalMode || Boolean(mfeServerOrigin));

// Agentic chat routes and the MFE route that replaces each while the POC is on.
// Only agentic chat moves to the MFE; classic chat stays native. Components that
// navigate to an agentic chat route themselves (the history view selecting a
// thread or starting a new chat, the SHOW_NEW_CHAT event) are redirected by the
// panel router rather than taught about the MFE. The blocked state goes too: the
// MFE renders it from the panel data it receives as pageData.
const MFE_POC_ROUTE_REDIRECTS = {
  [AGENTIC_CHAT_SHOW_ROUTE]: MFE_POC_ROUTE,
  [AGENTIC_CHAT_NEW_ROUTE]: MFE_POC_NEW_ROUTE,
  [AGENTIC_CHAT_BLOCKED_ROUTE]: MFE_POC_ROUTE,
};

/**
 * Returns the MFE route that replaces a native chat route, if any.
 * @param {string} routeName - The route being navigated to
 * @returns {string|null} The MFE route name, or null to keep the route
 */
export const getMfePocRedirect = (routeName) => MFE_POC_ROUTE_REDIRECTS[routeName] ?? null;
