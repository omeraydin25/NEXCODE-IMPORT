// Kept apart from ./utils, which imports page components, so that code needing
// only the default route does not pull in those pages.
import {
  AGENTS_PLATFORM_INDEX_ROUTE,
  AGENTIC_CHAT_HISTORY_ROUTE,
  AGENTIC_CHAT_NEW_ROUTE,
  AGENTIC_CHAT_SHOW_ROUTE,
  CLASSIC_CHAT_HISTORY_ROUTE,
  CLASSIC_CHAT_NEW_ROUTE,
  CLASSIC_CHAT_SHOW_ROUTE,
  MFE_POC_ROUTE,
  MFE_POC_NEW_ROUTE,
} from './constants';

/**
 * Returns the default route name for a given tab and chat mode.
 * @param {string} tab - The tab name ('chat', 'sessions', 'suggestions')
 * @param {boolean} isAgenticMode - Whether agentic mode is enabled
 * @param {boolean} mfePocEnabled - Whether the MFE POC replaces agentic chat
 * @returns {string} The route name to navigate to
 */
export const getDefaultRouteForTab = (tab, isAgenticMode, mfePocEnabled = false) => {
  // When the MFE POC is enabled it serves agentic chat; classic chat and both
  // history views stay native.
  if (mfePocEnabled && isAgenticMode) {
    if (tab === 'new') return MFE_POC_NEW_ROUTE;
    if (tab === 'chat') return MFE_POC_ROUTE;
  }

  switch (tab) {
    case 'chat':
      return isAgenticMode ? AGENTIC_CHAT_SHOW_ROUTE : CLASSIC_CHAT_SHOW_ROUTE;
    case 'new':
      return isAgenticMode ? AGENTIC_CHAT_NEW_ROUTE : CLASSIC_CHAT_NEW_ROUTE;
    case 'history':
      return isAgenticMode ? AGENTIC_CHAT_HISTORY_ROUTE : CLASSIC_CHAT_HISTORY_ROUTE;
    case 'sessions':
      return AGENTS_PLATFORM_INDEX_ROUTE;
    default:
      return isAgenticMode ? AGENTIC_CHAT_SHOW_ROUTE : CLASSIC_CHAT_SHOW_ROUTE;
  }
};
