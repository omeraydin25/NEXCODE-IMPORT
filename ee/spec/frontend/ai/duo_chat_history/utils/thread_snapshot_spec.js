import { clearThreadSnapshot } from 'ee/ai/duo_chat_history/utils/thread_snapshot';
import { saveThreadSnapshot } from 'ee/ai/duo_agentic_chat/utils/chat_thread_snapshot';

const THREAD_ID = 'gid://gitlab/Ai::DuoWorkflows::Workflow/456';

describe('clearThreadSnapshot', () => {
  afterEach(() => {
    sessionStorage.clear();
    jest.restoreAllMocks();
  });

  it('removes the snapshot the chat saved for the thread', () => {
    saveThreadSnapshot(THREAD_ID, [{ content: 'hello' }]);
    expect(sessionStorage).toHaveLength(1);

    clearThreadSnapshot(THREAD_ID);

    expect(sessionStorage).toHaveLength(0);
  });

  it('ignores storage errors', () => {
    jest.spyOn(Storage.prototype, 'removeItem').mockImplementation(() => {
      throw new Error('denied');
    });

    expect(() => clearThreadSnapshot(THREAD_ID)).not.toThrow();
  });
});
