import { formatErrorMessage } from 'ee/ai/duo_chat_history/utils/error_handler';
import { NO_RESOURCE_PERMISSIONS } from 'ee/ai/duo_chat_history/constants';

describe('formatErrorMessage', () => {
  it('returns a friendly message for a missing-permissions GraphQL error', () => {
    const err = { graphQLErrors: [{ extensions: { code: NO_RESOURCE_PERMISSIONS } }] };

    expect(formatErrorMessage(err)).toBe(
      "I don't have access to that resource at the moment. Is there something else I can help you with?",
    );
  });

  it('falls back to the error string', () => {
    expect(formatErrorMessage(new Error('boom'))).toBe('Error: boom');
  });
});
