import { s__, sprintf } from '~/locale';
import { helpPagePath } from '~/helpers/help_page_helper';
import { RESOURCE_ACCESS_ERROR } from '~/graphql_shared/constants';
import {
  VERSION_LATEST,
  VERSION_PINNED,
  VERSION_PINNED_GROUP,
  VERSION_EFFECTIVE,
  VERIFICATION_LEVEL_GITLAB_MAINTAINED,
  AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
  VISIBILITY_LEVEL_PUBLIC,
} from './constants';

/**
 * Known permission/authorization error messages returned by the GitLab GraphQL API.
 * These represent expected authorization failures (e.g. a user lacking access to a
 * catalog resource) and should not be reported to Sentry as actionable errors.
 */
const KNOWN_PERMISSION_ERROR_MESSAGES = [
  // eslint-disable-next-line @gitlab/require-i18n-strings
  "You don't have permission to access this workflow.",
  RESOURCE_ACCESS_ERROR,
];

/**
 * Known GraphQL error extension codes that indicate a permission/authorization failure.
 */
const KNOWN_PERMISSION_ERROR_CODES = ['NO_RESOURCE_PERMISSIONS'];

/**
 * Returns true if the given error is a known permission/authorization error that
 * does not need to be reported to Sentry. These are expected GraphQL authorization
 * failures, not bugs in the client.
 *
 * @param {Error|unknown} error
 * @returns {boolean}
 */
export const isKnownPermissionError = (error) => {
  if (!error) return false;

  // Check graphQLErrors extension codes (ApolloError)
  if (
    Array.isArray(error.graphQLErrors) &&
    error.graphQLErrors.some((e) => KNOWN_PERMISSION_ERROR_CODES.includes(e?.extensions?.code))
  ) {
    return true;
  }

  // Check error message against known permission error strings
  const message = error?.message ?? String(error);
  return KNOWN_PERMISSION_ERROR_MESSAGES.some((knownMessage) => message.includes(knownMessage));
};

const prerequisitesPath = helpPagePath('user/duo_agent_platform/ai_catalog', {
  anchor: 'view-the-ai-catalog',
});

export const prerequisitesError = (message, params = {}) => {
  return sprintf(
    message,
    {
      linkStart: `<a href="${prerequisitesPath}" target="_blank">`,
      linkEnd: '</a>',
      ...params,
    },
    false,
  );
};

export const itemTypeDisabledAlertLink = (message, duoSettingsPath) => {
  return sprintf(
    message,
    {
      linkStart: `<a href="${duoSettingsPath}" target="_blank">`,
      linkEnd: '</a>',
    },
    false,
  );
};

/**
 * Helper to retrieve nested version data so we don't have to pass duplicate objects around.
 *
 * @param {Object} obj - an Item or ItemConsumer
 * @param {String} keys - a dot-notated stringh where each item is a key in the obj, leading to the nested value.
 *
 * @example
 * ```
 * const pinnedVersionKey = 'configurationForProject.pinnedItemVersion';
 * const latestVersionKey = 'latestVersion';
 * ```
 */
export const getByVersionKey = (obj, keys) => {
  return (keys || '').split('.').reduce((acc, key) => acc?.[key], obj);
};

const resolveVersionKey = (item, { isGlobalNamespace, isGroupNamespace } = {}) => {
  if (isGlobalNamespace) return VERSION_LATEST;
  if (item?.configurationForProject) return VERSION_PINNED;
  if (isGroupNamespace && item?.configurationForGroup) return VERSION_PINNED_GROUP;
  if (!isGroupNamespace && item?.effectiveVersion) return VERSION_EFFECTIVE;
  return VERSION_LATEST;
};

/**
 * Determines version based on scope configuration priority:
 * 1. Project config > VERSION_PINNED
 * 2. Group config (group namespace only) > VERSION_PINNED_GROUP
 * 3. Project namespace without a project config > VERSION_EFFECTIVE, which the backend resolves
 *    to the version inherited from the top-level group, or else the latest version
 * 4. Global, or no configs and no effective version > VERSION_LATEST
 */
export const resolveVersion = (item, { isGlobalNamespace, isGroupNamespace } = {}) => {
  const key = resolveVersionKey(item, { isGlobalNamespace, isGroupNamespace });
  const data = getByVersionKey(item, key);

  return {
    ...data,
    key,
  };
};

/**
 * Returns the cancel route for an AI Catalog form.
 * Navigates to the show page when editing an existing item, or the index page when creating.
 *
 * @param {Object} routeParams - The current route's params object (e.g. this.$route.params)
 * @param {string} showRouteName - Route name for the item's show page
 * @param {string} indexRouteName - Route name for the catalog index page
 * @returns {{ name: string, params?: { id: string } }}
 */
export const getCancelRoute = (routeParams, showRouteName, indexRouteName) => {
  if (routeParams.id) {
    return { name: showRouteName, params: { id: routeParams.id } };
  }
  return { name: indexRouteName };
};

/**
 * Returns the submit button label for an AI Catalog form.
 *
 * @param {boolean} isEditMode - Whether or not the form is in edit mode
 * @param {string} createLabel - Label to display in create mode (e.g. s__('AICatalog|Create agent'))
 * @returns {string}
 */
export const getSubmitButtonText = (isEditMode, createLabel) => {
  return isEditMode ? s__('AICatalog|Save changes') : createLabel;
};

/**
 * Checks if an item is GitLab-maintained to avoid the long comparison throughout the codebase.
 * Drives display concerns (tanuki badge, "GitLab" attribution, report button).
 *
 * @param {Object} item - The AI Catalog item
 * @returns {Boolean}
 */
export const isGitLabMaintainedItem = (item) => {
  return item?.verificationLevel === VERIFICATION_LEVEL_GITLAB_MAINTAINED;
};

// The first version is saved a few milliseconds after its item, so exact equality can miss it
const FIRST_VERSION_MAX_DELAY_MS = 60 * 1000;

/**
 * Checks whether a version is the item's first version. Items have no creator field, so
 * the first version's author is the item's creator.
 *
 * @param {Object} item - The AI Catalog item
 * @param {Object} version - The version being shown
 * @returns {Boolean}
 */
export const isFirstItemVersion = (item, version) => {
  if (!version) return true;
  if (!item?.createdAt || !version.createdAt) return version.createdAt === item?.createdAt;

  const delay = new Date(version.createdAt) - new Date(item.createdAt);
  return Math.abs(delay) < FIRST_VERSION_MAX_DELAY_MS;
};

/**
 * Normalizes a node from the `aiCatalogCustomAndFoundationalItems` query into the
 * shape the catalog list components expect.
 *
 * Foundational chat agents are injected via fixtures (no database record) and are
 * returned as `AiFoundationalChatAgent` nodes, which expose a smaller set of fields
 * than `AiCatalogItem`. This fills in the fields the list item relies on so the two
 * node types can be rendered uniformly.
 *
 * @param {Object} node - A node from the custom and foundational items query
 * @returns {Object} A list-item-compatible item
 */
export const normalizeCustomOrFoundationalItem = (node) => {
  if (node?.itemType !== AI_CATALOG_TYPE_FOUNDATIONAL_AGENT) {
    return node;
  }

  return {
    foundational: true,
    visibility: VISIBILITY_LEVEL_PUBLIC,
    verificationLevel: VERIFICATION_LEVEL_GITLAB_MAINTAINED,
    starCount: 0,
    starred: false,
    last30DayUsageCount: 0,
    ...node,
  };
};

/**
 * Transforms a raw `AiFoundationalChatAgent` GraphQL type into an
 * `AiCatalogItem`-compatible type expected by the show page and its children.
 *
 * @param {Object} foundationalAgent - Raw `AiFoundationalChatAgent` node
 * @returns {Object}
 */
export const transformFoundationalAgentToItem = (foundationalAgent) => {
  const versionName = foundationalAgent.flowConfig?.flowVersion || undefined;

  return {
    ...foundationalAgent,
    itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
    foundational: true,
    visibility: VISIBILITY_LEVEL_PUBLIC,
    verificationLevel: VERIFICATION_LEVEL_GITLAB_MAINTAINED,
    foundationalAgentReference: foundationalAgent.reference,
    latestVersion: {
      humanVersionName: versionName,
      versionName,
      systemPrompt: foundationalAgent.systemPrompt,
      tools: {
        nodes: foundationalAgent.tools,
      },
      mcpServers: {
        nodes: [],
      },
    },
  };
};
