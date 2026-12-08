import { s__ } from '~/locale';
import { isApprovalPendingCliSession, isCliSession, isIdleCliSession } from './cli_sessions';
import { isApprovalPendingIdeSession, isIdeSession, isIdleIdeSession } from './ide_sessions';

// CLI and IDE sessions cannot be acted on from the web.
export const isReadOnlyWebSession = (session) => isCliSession(session) || isIdeSession(session);

// Read-only sessions whose status reads like a call to action on the web.
export const isReadOnlyWebSessionAwaitingUser = (session) =>
  isIdleCliSession(session) ||
  isIdleIdeSession(session) ||
  isApprovalPendingCliSession(session) ||
  isApprovalPendingIdeSession(session);

export const isApprovalPendingReadOnlyWebSession = (session) =>
  isApprovalPendingCliSession(session) || isApprovalPendingIdeSession(session);

export const readOnlyWebSessionDisplay = (session) =>
  isCliSession(session)
    ? { icon: 'terminal', label: s__('DuoAgentPlatform|CLI') }
    : { icon: 'code', label: s__('DuoAgentPlatform|IDE') };

export const readOnlyWebSessionApproveHint = (session) =>
  isCliSession(session)
    ? s__('DuoAgentPlatform|Approve in the CLI')
    : s__('DuoAgentPlatform|Approve in the IDE');

export const readOnlyWebSessionBannerText = (session) => {
  if (isApprovalPendingReadOnlyWebSession(session)) {
    return isCliSession(session)
      ? s__('DuoAgentPlatform|Approve this action in the CLI.')
      : s__('DuoAgentPlatform|Approve this action in the IDE.');
  }
  return isCliSession(session)
    ? s__('DuoAgentPlatform|This session is running in the CLI. Continue it there.')
    : s__('DuoAgentPlatform|This session is running in the IDE. Continue it there.');
};
