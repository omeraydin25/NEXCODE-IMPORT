import * as Sentry from '~/sentry/sentry_browser_wrapper';

export const initAgentPresence = () => {
  if (!document.querySelector('.js-mr-agent-author')) return;

  import('ee_else_ce/merge_requests/init_merge_request_agent_presence')
    .then(({ initMergeRequestAgentPresence }) => initMergeRequestAgentPresence())
    .catch((error) => Sentry.captureException(error));
};
