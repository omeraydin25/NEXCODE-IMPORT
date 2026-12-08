import { fetchCommitSessions } from 'ee/commit/commit_sessions_list';

describe('fetchCommitSessions', () => {
  it('fails until it requests the commit sessions', async () => {
    await expect(fetchCommitSessions(['1'])).rejects.toThrow(Error);
  });
});
