import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { captureExceptionForDuoChat } from 'ee/ai/duo_chat_history/utils/sentry_utils';

jest.mock('~/sentry/sentry_browser_wrapper');

describe('captureExceptionForDuoChat', () => {
  const error = new Error('something went wrong');

  it.each`
    description                           | options                                            | expectedHint
    ${'tags the error with chat_engine'}  | ${undefined}                                       | ${{ tags: { feature_category: 'chat_engine' } }}
    ${'keeps caller-supplied options'}    | ${{ extra: { threadId: '1' } }}                    | ${{ extra: { threadId: '1' }, tags: { feature_category: 'chat_engine' } }}
    ${'keeps caller-supplied tags'}       | ${{ tags: { area: 'history' } }}                   | ${{ tags: { area: 'history', feature_category: 'chat_engine' } }}
    ${'does not let callers override it'} | ${{ tags: { feature_category: 'other_feature' } }} | ${{ tags: { feature_category: 'chat_engine' } }}
  `('$description', ({ options, expectedHint }) => {
    captureExceptionForDuoChat(error, options);

    expect(Sentry.captureException).toHaveBeenCalledWith(error, expectedHint);
  });
});
