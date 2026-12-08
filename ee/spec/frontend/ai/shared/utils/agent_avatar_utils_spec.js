import { agentAvatarEntityId } from 'ee/ai/shared/utils/agent_avatar_utils';

describe('agentAvatarEntityId', () => {
  it('returns the numeric record id from a numeric GraphQL global id', () => {
    expect(agentAvatarEntityId('gid://gitlab/Ai::Catalog::Item/123')).toBe(123);
  });

  it('hashes a non-numeric (slug) id into a stable non-negative integer so the color is not NaN', () => {
    const result = agentAvatarEntityId('gid://gitlab/Ai::FoundationalChatAgent/agent-v1');

    expect(Number.isInteger(result)).toBe(true);
    expect(result).toBeGreaterThanOrEqual(0);
  });
});
