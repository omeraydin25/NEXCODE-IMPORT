import { IDE_SOURCE_TYPE } from '../constants';
import { AGENT_SESSION_INBOX_ACTION_STATUSES } from './constants';

const INPUT_REQUIRED = 'INPUT_REQUIRED';

export const isIdeSession = (session) => session?.sourceType === IDE_SOURCE_TYPE;

export const isIdleIdeSession = (session) =>
  session?.status === INPUT_REQUIRED && isIdeSession(session);

export const isApprovalPendingIdeSession = (session) =>
  AGENT_SESSION_INBOX_ACTION_STATUSES.includes(session?.status) && isIdeSession(session);
