import {
  isApprovalPendingReadOnlyWebSession,
  isReadOnlyWebSession,
  isReadOnlyWebSessionAwaitingUser,
  readOnlyWebSessionApproveHint,
  readOnlyWebSessionBannerText,
  readOnlyWebSessionDisplay,
} from 'ee/ai/duo_agents_platform/panel/read_only_sessions';

describe('read only web sessions', () => {
  describe('isReadOnlyWebSession', () => {
    it.each`
      sourceType               | expected
      ${'DUO_CLI_INTERACTIVE'} | ${true}
      ${'DUO_CLI_ACP'}         | ${true}
      ${'IDE_EXTENSION'}       | ${true}
      ${'DUO_CLI_RUN'}         | ${false}
      ${'SLACK'}               | ${false}
      ${''}                    | ${false}
    `('returns $expected for $sourceType', ({ sourceType, expected }) => {
      expect(isReadOnlyWebSession({ sourceType, status: 'RUNNING' })).toBe(expected);
    });
  });

  describe('isReadOnlyWebSessionAwaitingUser', () => {
    it.each`
      sourceType               | status                           | expected
      ${'DUO_CLI_INTERACTIVE'} | ${'INPUT_REQUIRED'}              | ${true}
      ${'DUO_CLI_INTERACTIVE'} | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${true}
      ${'IDE_EXTENSION'}       | ${'INPUT_REQUIRED'}              | ${true}
      ${'IDE_EXTENSION'}       | ${'PLAN_APPROVAL_REQUIRED'}      | ${true}
      ${'IDE_EXTENSION'}       | ${'FAILED'}                      | ${false}
      ${'DUO_CLI_INTERACTIVE'} | ${'RUNNING'}                     | ${false}
      ${'DUO_CLI_INTERACTIVE'} | ${'STOPPED'}                     | ${false}
      ${'SLACK'}               | ${'INPUT_REQUIRED'}              | ${false}
    `('returns $expected for $sourceType in $status', ({ sourceType, status, expected }) => {
      expect(isReadOnlyWebSessionAwaitingUser({ sourceType, status })).toBe(expected);
    });
  });

  describe('isApprovalPendingReadOnlyWebSession', () => {
    it.each`
      sourceType               | status                           | expected
      ${'DUO_CLI_INTERACTIVE'} | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${true}
      ${'IDE_EXTENSION'}       | ${'PLAN_APPROVAL_REQUIRED'}      | ${true}
      ${'IDE_EXTENSION'}       | ${'INPUT_REQUIRED'}              | ${false}
      ${'SLACK'}               | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    `('returns $expected for $sourceType in $status', ({ sourceType, status, expected }) => {
      expect(isApprovalPendingReadOnlyWebSession({ sourceType, status })).toBe(expected);
    });
  });

  describe('presentation', () => {
    const cli = { sourceType: 'DUO_CLI_INTERACTIVE' };
    const ide = { sourceType: 'IDE_EXTENSION' };

    it('picks the icon and label by source', () => {
      expect(readOnlyWebSessionDisplay(cli)).toEqual({ icon: 'terminal', label: 'CLI' });
      expect(readOnlyWebSessionDisplay(ide)).toEqual({ icon: 'code', label: 'IDE' });
    });

    it('picks the approval hint by source', () => {
      expect(readOnlyWebSessionApproveHint(cli)).toBe('Approve in the CLI');
      expect(readOnlyWebSessionApproveHint(ide)).toBe('Approve in the IDE');
    });

    it.each`
      session                                              | text
      ${{ ...cli, status: 'INPUT_REQUIRED' }}              | ${'This session is running in the CLI. Continue it there.'}
      ${{ ...ide, status: 'INPUT_REQUIRED' }}              | ${'This session is running in the IDE. Continue it there.'}
      ${{ ...cli, status: 'TOOL_CALL_APPROVAL_REQUIRED' }} | ${'Approve this action in the CLI.'}
      ${{ ...ide, status: 'PLAN_APPROVAL_REQUIRED' }}      | ${'Approve this action in the IDE.'}
    `('returns the banner text for $session', ({ session, text }) => {
      expect(readOnlyWebSessionBannerText(session)).toBe(text);
    });
  });
});
