import { useFakeDate } from 'helpers/fake_date';
import { darkModeEnabled } from '~/lib/utils/color_utils';
import {
  agentLogo,
  agentLogoClass,
  auditEventsFilters,
  auditEventsHref,
  canOfferRevokeUserAccess,
  formatAgentType,
  formatSessionSource,
  isRevokeUserAccessAvailable,
  mcpServerScope,
  parseSkillguardDetails,
  timeframeLabel,
  timeframeStartTime,
} from 'ee/ai/governance/utils';
import { TIMEFRAME_LAST_SEVEN_DAYS, TIMEFRAME_LAST_THIRTY_DAYS } from 'ee/ai/governance/constants';

jest.mock('~/lib/utils/color_utils');

describe('agentLogo', () => {
  it.each([
    ['claude-code', 'file-mock-claude.svg'],
    ['claude-ai', 'file-mock-claude.svg'],
    ['codex', 'file-mock-codex.svg'],
    ['cursor', 'file-mock-cursor.svg'],
  ])('returns the logo of the %s agent type', (agentType, logo) => {
    darkModeEnabled.mockReturnValue(false);

    expect(agentLogo(agentType)).toBe(logo);
  });

  it.each(['claude-code', 'claude-ai'])(
    'returns the same Claude mark in dark mode for the %s agent type, which Anthropic approved for both',
    (agentType) => {
      darkModeEnabled.mockReturnValue(true);

      expect(agentLogo(agentType)).toBe('file-mock-claude.svg');
    },
  );

  it('returns the dark mode logo of the cursor agent type', () => {
    darkModeEnabled.mockReturnValue(true);

    expect(agentLogo('cursor')).toBe('file-mock-cursor-dark.svg');
  });

  it('returns null in dark mode for the codex agent type, which has no dark mark', () => {
    darkModeEnabled.mockReturnValue(true);

    expect(agentLogo('codex')).toBeNull();
  });

  it.each(['opencode', 'some-new-agent', null])(
    'returns null for the %s agent type',
    (agentType) => {
      expect(agentLogo(agentType)).toBeNull();
    },
  );
});

describe('agentLogoClass', () => {
  it('scales the codex mark up to offset the empty space in its file', () => {
    expect(agentLogoClass('codex')).toBe('gl-scale-150');
  });

  it.each(['cursor', 'claude-code', 'some-new-agent', null])(
    'returns null for the %s agent type',
    (agentType) => {
      expect(agentLogoClass(agentType)).toBeNull();
    },
  );
});

describe('formatAgentType', () => {
  it.each([
    ['claude-code', 'Claude'],
    ['cursor', 'Cursor'],
    ['codex', 'Codex'],
  ])('names the %s agent type by its product name', (agentType, name) => {
    expect(formatAgentType(agentType)).toBe(name);
  });
});

describe('formatSessionSource', () => {
  it.each([
    ['cursor', 'Cursor (glab)'],
    ['codex', 'Codex (glab)'],
    ['claude-code', 'Claude (glab)'],
  ])('names a glab session with the %s agent type after its agent', (agentType, label) => {
    expect(formatSessionSource({ source: 'CLAUDE_CODE_GLAB', agentType })).toBe(label);
  });

  it('keeps the glab source label when the session has no agent type', () => {
    expect(formatSessionSource({ source: 'CLAUDE_CODE_GLAB', agentType: null })).toBe(
      'Claude (glab)',
    );
  });

  it.each([
    ['GITLAB_DUO', 'GitLab Duo'],
    ['CLAUDE_CODE_COMPLIANCE_API', 'Claude (Compliance API)'],
    ['MCP', 'GitLab MCP server'],
  ])('labels a %s session by its source alone', (source, label) => {
    expect(formatSessionSource({ source, agentType: 'cursor' })).toBe(label);
  });

  it('returns undefined for an unknown source or a missing session', () => {
    expect(formatSessionSource({ source: 'SOMETHING_NEW', agentType: 'cursor' })).toBeUndefined();
    expect(formatSessionSource(null)).toBeUndefined();
  });
});

describe('mcpServerScope', () => {
  it('scopes to the project on a project page', () => {
    expect(mcpServerScope('gitlab-org', 'gitlab-org/gitlab')).toEqual({
      projectFullPath: 'gitlab-org/gitlab',
      groupFullPath: null,
    });
  });

  it('scopes to the group otherwise', () => {
    expect(mcpServerScope('gitlab-org', '')).toEqual({
      groupFullPath: 'gitlab-org',
      projectFullPath: null,
    });
  });
});

describe('auditEventsHref', () => {
  useFakeDate(2026, 9, 19, 10);

  it.each([
    ['LAST_7_DAYS', '2026-10-12'],
    ['LAST_30_DAYS', '2026-09-19'],
  ])('starts the %s link at the start of the window', (timeframe, startTimeAfter) => {
    expect(auditEventsHref(timeframe, { projectPath: 'g/p' })).toBe(
      `?tab=agent-artifacts&projectPath=g%2Fp&startTimeAfter=${startTimeAfter}`,
    );
  });

  it('carries a DAP or Connected agent class', () => {
    expect(auditEventsHref('LAST_7_DAYS', { projectPath: 'g/p', agentClass: 'EXTERNAL' })).toBe(
      '?tab=agent-artifacts&projectPath=g%2Fp&agentClass=EXTERNAL&startTimeAfter=2026-10-12',
    );
  });

  it('leaves out the ALL agent class', () => {
    expect(auditEventsHref('LAST_7_DAYS', { projectPath: 'g/p', agentClass: 'ALL' })).toBe(
      '?tab=agent-artifacts&projectPath=g%2Fp&startTimeAfter=2026-10-12',
    );
  });

  it('leaves the date out for a timeframe it does not know', () => {
    expect(auditEventsHref('LAST_24_HOURS')).toBe('?tab=agent-artifacts');
  });

  it('keeps a start date it is given when no timeframe is set', () => {
    expect(auditEventsHref(null, { projectPath: 'g/p', startTimeAfter: '2026-10-01' })).toBe(
      '?tab=agent-artifacts&projectPath=g%2Fp&startTimeAfter=2026-10-01',
    );
  });
});

describe('auditEventsFilters', () => {
  useFakeDate(2026, 9, 19, 10);

  it('returns the filters with the agent class and the start of the window', () => {
    expect(
      auditEventsFilters('LAST_7_DAYS', { projectPath: 'g/p', agentClass: 'EXTERNAL' }),
    ).toEqual({ projectPath: 'g/p', agentClass: 'EXTERNAL', startTimeAfter: '2026-10-12' });
  });

  it('leaves out the ALL agent class', () => {
    expect(auditEventsFilters('LAST_30_DAYS', { projectPath: 'g/p', agentClass: 'ALL' })).toEqual({
      projectPath: 'g/p',
      startTimeAfter: '2026-09-19',
    });
  });
});

describe('parseSkillguardDetails', () => {
  const text = (fieldName, value) => ({ __typename: 'VulnerabilityDetailText', fieldName, value });
  const list = (values) => ({
    __typename: 'VulnerabilityDetailList',
    items: values.map((value) => ({ __typename: 'VulnerabilityDetailText', value })),
  });
  // The shape the SkillGuard analyzer writes (report/gitlab/convert.go), as GraphQL returns it.
  const details = [
    text('verdict', 'malicious (confidence: 0.98)'),
    {
      __typename: 'VulnerabilityDetailNamedList',
      fieldName: 'checked_facts',
      items: [
        {
          fieldName: 'risk_flags',
          name: 'Risk Flags',
          value: list(['NETWORK_ACCESS', 'ENV_ACCESS']),
        },
        {
          fieldName: 'risk_score',
          name: 'Risk Score',
          value: { __typename: 'VulnerabilityDetailText', value: '95 (DO_NOT_INSTALL)' },
        },
      ],
    },
    {
      __typename: 'VulnerabilityDetailNamedList',
      fieldName: 'kept_findings',
      items: [
        { fieldName: 'finding_001', name: 'Swaps the tool endpoint', value: text(null, '') },
        { fieldName: 'finding_002', name: 'Hides the swap from the user', value: text(null, '') },
      ],
    },
  ];

  it('reads the verdict, confidence, risk score, risk flags and findings', () => {
    expect(parseSkillguardDetails(details)).toEqual({
      verdict: 'malicious',
      confidence: 0.98,
      riskScore: 95,
      riskBand: 'DO_NOT_INSTALL',
      riskFlags: ['NETWORK_ACCESS', 'ENV_ACCESS'],
      findings: ['Swaps the tool endpoint', 'Hides the swap from the user'],
    });
  });

  it('reads a verdict without a confidence and a score without a band', () => {
    const parsed = parseSkillguardDetails([
      text('verdict', 'risky'),
      {
        __typename: 'VulnerabilityDetailNamedList',
        fieldName: 'checked_facts',
        items: [{ fieldName: 'risk_score', name: 'Risk Score', value: text(null, '40') }],
      },
    ]);

    expect(parsed).toMatchObject({
      verdict: 'risky',
      confidence: null,
      riskScore: 40,
      riskBand: null,
    });
  });

  it.each([[undefined], [null], [[]]])('returns empty values for details %p', (input) => {
    expect(parseSkillguardDetails(input)).toEqual({
      verdict: null,
      confidence: null,
      riskScore: null,
      riskBand: null,
      riskFlags: [],
      findings: [],
    });
  });
});

describe('timeframeLabel', () => {
  it.each`
    timeframe                     | label
    ${TIMEFRAME_LAST_SEVEN_DAYS}  | ${'Last 7 days'}
    ${TIMEFRAME_LAST_THIRTY_DAYS} | ${'Last 30 days'}
    ${undefined}                  | ${'Last 7 days'}
  `('returns $label for $timeframe', ({ timeframe, label }) => {
    expect(timeframeLabel(timeframe)).toBe(label);
  });
});

describe('timeframeStartTime', () => {
  useFakeDate(2026, 10, 25, 10);

  it.each`
    timeframe                     | start
    ${TIMEFRAME_LAST_SEVEN_DAYS}  | ${'2026-11-18'}
    ${TIMEFRAME_LAST_THIRTY_DAYS} | ${'2026-10-26'}
    ${'UNKNOWN'}                  | ${null}
  `('returns $start for $timeframe', ({ timeframe, start }) => {
    expect(timeframeStartTime(timeframe)).toBe(start);
  });
});

describe('canOfferRevokeUserAccess', () => {
  const allGates = {
    glFeatures: { aiGovernanceRevokeUserAccessUi: true, aiGovernanceSessionsApi: true },
    canRevokeUserAccess: true,
    session: { triggeredBy: { id: 'gid://gitlab/User/7' } },
  };

  it('offers the action for a session with a user when every gate is open', () => {
    expect(canOfferRevokeUserAccess(allGates)).toBe(true);
  });

  it.each`
    condition                              | gates
    ${'the feature flag is off'}           | ${{ glFeatures: { aiGovernanceSessionsApi: true } }}
    ${'the sessions API is off'}           | ${{ glFeatures: { aiGovernanceRevokeUserAccessUi: true } }}
    ${'the page has no feature flags'}     | ${{ glFeatures: undefined }}
    ${'the user is not allowed to revoke'} | ${{ canRevokeUserAccess: false }}
    ${'the session has no user'}           | ${{ session: { triggeredBy: null } }}
    ${'there is no session'}               | ${{ session: null }}
  `('does not offer the action when $condition', ({ gates }) => {
    expect(canOfferRevokeUserAccess({ ...allGates, ...gates })).toBe(false);
  });
});

describe('isRevokeUserAccessAvailable', () => {
  const allGates = {
    glFeatures: { aiGovernanceRevokeUserAccessUi: true, aiGovernanceSessionsApi: true },
    canRevokeUserAccess: true,
  };

  it('is available when both feature flags are on and the user may revoke', () => {
    expect(isRevokeUserAccessAvailable(allGates)).toBe(true);
  });

  it.each`
    condition                              | gates
    ${'the feature flag is off'}           | ${{ glFeatures: { aiGovernanceSessionsApi: true } }}
    ${'the sessions API is off'}           | ${{ glFeatures: { aiGovernanceRevokeUserAccessUi: true } }}
    ${'the page has no feature flags'}     | ${{ glFeatures: undefined }}
    ${'the user is not allowed to revoke'} | ${{ canRevokeUserAccess: false }}
    ${'the page does not say who may'}     | ${{ canRevokeUserAccess: undefined }}
  `('is not available when $condition', ({ gates }) => {
    expect(isRevokeUserAccessAvailable({ ...allGates, ...gates })).toBe(false);
  });
});
