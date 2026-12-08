import * as Sentry from '~/sentry/sentry_browser_wrapper';

export const captureExceptionForDuoChat = (error, options = {}) => {
  Sentry.captureException(error, {
    ...options,
    tags: {
      ...options.tags,
      feature_category: 'chat_engine',
    },
  });
};
