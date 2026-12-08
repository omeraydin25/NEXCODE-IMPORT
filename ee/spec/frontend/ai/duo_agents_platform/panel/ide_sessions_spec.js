import {
  isApprovalPendingIdeSession,
  isIdeSession,
  isIdleIdeSession,
} from 'ee/ai/duo_agents_platform/panel/ide_sessions';

describe('isIdeSession', () => {
  it.each`
    sourceType               | expected
    ${'IDE_EXTENSION'}       | ${true}
    ${'DUO_CLI_INTERACTIVE'} | ${false}
    ${null}                  | ${false}
    ${undefined}             | ${false}
  `('returns $expected when sourceType is $sourceType', ({ sourceType, expected }) => {
    expect(isIdeSession({ sourceType })).toBe(expected);
  });
});

describe('isApprovalPendingIdeSession', () => {
  it.each`
    sourceType               | status                           | expected
    ${'IDE_EXTENSION'}       | ${'PLAN_APPROVAL_REQUIRED'}      | ${true}
    ${'IDE_EXTENSION'}       | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${true}
    ${'IDE_EXTENSION'}       | ${'INPUT_REQUIRED'}              | ${false}
    ${'IDE_EXTENSION'}       | ${'RUNNING'}                     | ${false}
    ${'DUO_CLI_INTERACTIVE'} | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    ${null}                  | ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
  `('returns $expected for $sourceType in $status', ({ sourceType, status, expected }) => {
    expect(isApprovalPendingIdeSession({ sourceType, status })).toBe(expected);
  });
});

describe('isIdleIdeSession', () => {
  describe('when the session is an IDE session', () => {
    it.each`
      status                           | expected
      ${'INPUT_REQUIRED'}              | ${true}
      ${'FAILED'}                      | ${false}
      ${'FINISHED'}                    | ${false}
      ${'RUNNING'}                     | ${false}
      ${'PLAN_APPROVAL_REQUIRED'}      | ${false}
      ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${false}
    `('returns $expected for status $status', ({ status, expected }) => {
      expect(isIdleIdeSession({ sourceType: 'IDE_EXTENSION', status })).toBe(expected);
    });
  });

  describe('when the session is in INPUT_REQUIRED', () => {
    it.each`
      sourceType               | expected
      ${'IDE_EXTENSION'}       | ${true}
      ${'DUO_CLI_INTERACTIVE'} | ${false}
      ${'SLACK'}               | ${false}
      ${null}                  | ${false}
      ${undefined}             | ${false}
    `('returns $expected when sourceType is $sourceType', ({ sourceType, expected }) => {
      expect(isIdleIdeSession({ sourceType, status: 'INPUT_REQUIRED' })).toBe(expected);
    });
  });
});
