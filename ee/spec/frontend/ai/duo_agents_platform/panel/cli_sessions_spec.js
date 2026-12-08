import {
  isApprovalPendingCliSession,
  isCliSession,
  isIdleCliSession,
} from 'ee/ai/duo_agents_platform/panel/cli_sessions';

describe('isCliSession', () => {
  it.each`
    sourceType               | expected
    ${'DUO_CLI_INTERACTIVE'} | ${true}
    ${'DUO_CLI_ACP'}         | ${true}
    ${'DUO_CLI_RUN'}         | ${false}
    ${'IDE_EXTENSION'}       | ${false}
    ${null}                  | ${false}
    ${undefined}             | ${false}
  `('returns $expected when sourceType is $sourceType', ({ sourceType, expected }) => {
    expect(isCliSession({ sourceType })).toBe(expected);
  });
});

describe('isApprovalPendingCliSession', () => {
  it.each`
    sourceType               | status                           | expected
    ${'DUO_CLI_INTERACTIVE'} | ${'PLAN_APPROVAL_REQUIRED'}      | ${true}
    ${'DUO_CLI_ACP'}         | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${true}
    ${'DUO_CLI_INTERACTIVE'} | ${'INPUT_REQUIRED'}              | ${false}
    ${'DUO_CLI_INTERACTIVE'} | ${'RUNNING'}                     | ${false}
    ${'DUO_CLI_RUN'}         | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    ${'IDE_EXTENSION'}       | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    ${null}                  | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
  `('returns $expected for $sourceType in $status', ({ sourceType, status, expected }) => {
    expect(isApprovalPendingCliSession({ sourceType, status })).toBe(expected);
  });
});

describe('isIdleCliSession', () => {
  describe('when the session is an interactive CLI session', () => {
    let session;

    beforeEach(() => {
      session = { sourceType: 'DUO_CLI_INTERACTIVE' };
    });

    it.each`
      status                           | expected
      ${'INPUT_REQUIRED'}              | ${true}
      ${'FAILED'}                      | ${false}
      ${'FINISHED'}                    | ${false}
      ${'RUNNING'}                     | ${false}
      ${'PLAN_APPROVAL_REQUIRED'}      | ${false}
      ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    `('returns $expected for status $status', ({ status, expected }) => {
      expect(isIdleCliSession({ ...session, status })).toBe(expected);
    });
  });

  describe('when the session is in INPUT_REQUIRED', () => {
    it.each`
      reason                                                     | sourceType               | expected
      ${'sourceType is DUO_CLI_INTERACTIVE'}                     | ${'DUO_CLI_INTERACTIVE'} | ${true}
      ${'sourceType is DUO_CLI_ACP'}                             | ${'DUO_CLI_ACP'}         | ${true}
      ${'sourceType is DUO_CLI_RUN (headless, not interactive)'} | ${'DUO_CLI_RUN'}         | ${false}
      ${'sourceType is the retired CLI literal'}                 | ${'CLI'}                 | ${false}
      ${'sourceType is not CLI'}                                 | ${'SLACK'}               | ${false}
      ${'sourceType is null'}                                    | ${null}                  | ${false}
      ${'sourceType is undefined'}                               | ${undefined}             | ${false}
    `('returns $expected when $reason', ({ sourceType, expected }) => {
      expect(isIdleCliSession({ sourceType, status: 'INPUT_REQUIRED' })).toBe(expected);
    });
  });
});
