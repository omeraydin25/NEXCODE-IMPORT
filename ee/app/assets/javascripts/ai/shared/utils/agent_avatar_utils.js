import { getIdFromGraphQLId } from '~/graphql_shared/utils';

/**
 * Derive a stable, non-negative integer from an agent id to use as a GlAvatar `entityId`.
 *
 * GlAvatar's identicon color comes from `entityId` (entityId % 7 + 1), not `entityName`. Agent
 * ids are either numeric (catalog items) or slug-based (foundational agents, e.g.
 * `gid://gitlab/Ai::FoundationalChatAgent/chat`). A slug would make `entityId % 7` evaluate to
 * `NaN`, so we hash it into an integer to give each agent a distinct, deterministic color.
 *
 * @param {String} agentId - The agent's GraphQL global id.
 * @returns {Number} A non-negative integer suitable for GlAvatar's `entityId`.
 */
export const agentAvatarEntityId = (agentId) => {
  if (!agentId) return 0;

  const numericId = getIdFromGraphQLId(agentId);
  if (Number.isInteger(numericId)) return numericId;

  let hash = 0;
  for (let i = 0; i < agentId.length; i += 1) {
    // eslint-disable-next-line no-bitwise
    hash = (hash << 5) - hash + agentId.charCodeAt(i);
    // eslint-disable-next-line no-bitwise
    hash |= 0;
  }
  return Math.abs(hash);
};
