import { highlight } from '~/highlight_js/workers/highlight_utils';
import HighlightWorker from '~/highlight_js/workers/highlight_worker';
import waitForPromises from 'helpers/wait_for_promises';

jest.mock('~/highlight_js/workers/highlight_utils');

describe('highlight worker', () => {
  let worker;

  beforeEach(() => {
    worker = new HighlightWorker();
  });

  afterEach(() => {
    worker.terminate();
  });

  it('returns the request ID with its chunks when requests finish out of order', async () => {
    const replies = [];
    worker.addEventListener('message', ({ data }) => replies.push(data));
    let resolveOldHighlight;
    const oldChunks = [{ totalLines: 1, highlightedContent: 'old file' }];
    const newChunks = [{ totalLines: 1, highlightedContent: 'new file' }];
    highlight
      .mockReturnValueOnce(
        new Promise((resolve) => {
          resolveOldHighlight = resolve;
        }),
      )
      .mockResolvedValueOnce(newChunks);

    worker.postMessage({
      requestId: 'old-visit',
      fileType: 'text',
      content: 'old file',
      language: 'javascript',
    });
    worker.postMessage({
      requestId: 'new-visit',
      fileType: 'text',
      content: 'new file',
      language: 'javascript',
    });
    await waitForPromises();
    resolveOldHighlight(oldChunks);
    await waitForPromises();

    expect(replies).toEqual([
      { requestId: 'new-visit', chunks: newChunks },
      { requestId: 'old-visit', chunks: oldChunks },
    ]);
  });
});
