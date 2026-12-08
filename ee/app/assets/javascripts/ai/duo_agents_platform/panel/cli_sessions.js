import { INTERACTIVE_CLI_SOURCE_TYPES } from '../constants';
import { AGENT_SESSION_INBOX_ACTION_STATUSES } from './constants';

const INPUT_REQUIRED = 'INPUT_REQUIRED';

export const isCliSession = (session) => INTERACTIVE_CLI_SOURCE_TYPES.includes(session?.sourceType);

// INPUT_REQUIRED is misleading for a CLI session (the user closed the terminal).
// Failed, finished and running CLI sessions keep their real status.
export const isIdleCliSession = (session) =>
  session?.status === INPUT_REQUIRED && isCliSession(session);

// Approval can only be given in the CLI, so the row and details say so.
export const isApprovalPendingCliSession = (session) =>
  AGENT_SESSION_INBOX_ACTION_STATUSES.includes(session?.status) && isCliSession(session);
