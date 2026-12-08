export const AGENTS_PLATFORM_INDEX_ROUTE = 'agents_platform_index_route';
export const AGENTS_PLATFORM_SHOW_ROUTE = 'agents_platform_show_route';
export const AGENTS_PLATFORM_SELECTION_ROUTE = 'agents_platform_selection_route';

export const AGENTIC_CHAT_HISTORY_ROUTE = 'agentic_chat_history_route';
export const AGENTIC_CHAT_NEW_ROUTE = 'agentic_chat_new_route';
export const AGENTIC_CHAT_SHOW_ROUTE = 'agentic_chat_show_route';
export const AGENTIC_CHAT_BLOCKED_ROUTE = 'agentic_chat_blocked_route';

export const CLASSIC_CHAT_HISTORY_ROUTE = 'classic_chat_history_route';
export const CLASSIC_CHAT_NEW_ROUTE = 'classic_chat_new_route';
export const CLASSIC_CHAT_SHOW_ROUTE = 'classic_chat_show_route';

export const CLOSED_ROUTE = 'closed_route';

export const MAX_HISTORY_STACK_SIZE = 200;

// MFE POC routes — gated by the mfe_duo_chat_poc feature flag. When enabled,
// the Chat tab renders the MFE instead of the native chat components. The
// History tab stays native (DuoAgenticChatHistoryView), which hands the selected
// thread to the MFE through the DUO_CURRENT_WORKFLOW_STORAGE_KEY sessionStorage
// entry, the same contract the native state manager reads.
export const MFE_POC_ROUTE = 'mfe_poc_route';
export const MFE_POC_NEW_ROUTE = 'mfe_poc_new_route';

// Maps route names to tab names for syncing activeTab from route
export const ROUTE_TO_TAB = {
  [MFE_POC_ROUTE]: 'chat',
  [MFE_POC_NEW_ROUTE]: 'chat',
  [AGENTIC_CHAT_SHOW_ROUTE]: 'chat',
  [AGENTIC_CHAT_NEW_ROUTE]: 'chat',
  [AGENTIC_CHAT_HISTORY_ROUTE]: 'history',
  [AGENTIC_CHAT_BLOCKED_ROUTE]: 'chat',
  [CLASSIC_CHAT_SHOW_ROUTE]: 'chat',
  [CLASSIC_CHAT_NEW_ROUTE]: 'chat',
  [CLASSIC_CHAT_HISTORY_ROUTE]: 'history',
  [AGENTS_PLATFORM_INDEX_ROUTE]: 'sessions',
  [AGENTS_PLATFORM_SHOW_ROUTE]: 'sessions',
  [AGENTS_PLATFORM_SELECTION_ROUTE]: 'sessions',
};

// Map workflow end messages to the new page
export const WORKFLOW_END_PAGE_LINK = 'workflow-new';

// Triggers routes
export const FLOW_TRIGGERS_INDEX_ROUTE = 'flow_triggers_index_route';
export const FLOW_TRIGGERS_NEW_ROUTE = 'flow_triggers_new_route';
export const FLOW_TRIGGERS_EDIT_ROUTE = 'flow_triggers_edit_route';
export const FLOW_TRIGGERS_SHOW_ROUTE = 'flow_triggers_show_route';
export const FLOW_TRIGGERS_GROUP_EDIT_ROUTE = 'flow_triggers_group_edit_route';

// MCP servers routes
export const MCP_SERVERS_INDEX_ROUTE = 'mcp_servers_index_route';
export const MCP_SERVERS_SHOW_ROUTE = 'mcp_servers_show_route';

// Software factory routes
export const SOFTWARE_FACTORY_ROUTE = 'software_factory_route';

// Unified AI Catalog routes, behind the ai_catalog_unified_views feature flag
export const AI_CATALOG_NAMESPACE_ROUTE = 'ai_catalog_namespace_route';
export const AI_CATALOG_VIEW_IN_SCOPE = 'in_scope';
export const AI_CATALOG_VIEW_DISCOVER = 'discover';
export const AI_CATALOG_VIEWS = [AI_CATALOG_VIEW_IN_SCOPE, AI_CATALOG_VIEW_DISCOVER];
