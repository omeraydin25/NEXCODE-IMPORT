import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlBadge } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useMockInternalEventsTracking } from 'helpers/tracking_internal_events_helper';
import SkillguardCard from 'ee/ai/governance/components/dashboard/cards/skillguard_card.vue';
import getSkillguardSummaryQuery from 'ee/ai/governance/graphql/queries/get_skillguard_summary.query.graphql';

Vue.use(VueApollo);

const NO_COUNTS = {
  __typename: 'VulnerabilitySeveritiesCount',
  critical: 0,
  high: 0,
  medium: 0,
  low: 0,
  unknown: 0,
  info: 0,
};

const skillNode = (id, severity, name = `skill-${id}`) => ({
  __typename: 'Vulnerability',
  id: `gid://gitlab/Vulnerability/${id}`,
  title: name,
  severity,
  vulnerabilityPath: `/acme/data-pipeline/-/security/vulnerabilities/${id}`,
  project: {
    __typename: 'Project',
    id: `gid://gitlab/Project/${id}`,
    name: 'data-pipeline',
  },
  details: [],
});

// The analyzer's verdict as its report converter writes it into the finding's details.
const withVerdict = (node, verdict) => ({
  ...node,
  details: [{ __typename: 'VulnerabilityDetailText', fieldName: 'verdict', value: verdict }],
});

const namespacePayload = (nodes, counts) => ({
  vulnerabilitySeveritiesCount: { ...NO_COUNTS, ...counts },
  vulnerabilities: { __typename: 'VulnerabilityConnection', nodes },
});

const groupResponse = (nodes = [], counts = {}) => ({
  data: {
    group: {
      __typename: 'Group',
      id: 'gid://gitlab/Group/1',
      ...namespacePayload(nodes, counts),
    },
  },
});

const SETTINGS_PATH = '/groups/gitlab-duo/-/settings/gitlab_duo/configuration';
const PROJECT_SETTINGS_PATH = '/gitlab-duo/test/edit#js-gitlab-duo-settings';
const CONFIGURE_PATH = '/groups/gitlab-duo/-/security/configuration#/scanners/SKILLGUARD';
const PROJECT_CONFIGURE_PATH = '/gitlab-duo/test/-/security/configuration';

const skillguardStatus = (status = {}) => ({
  licensed: true,
  available: true,
  configured: true,
  canConfigure: true,
  configurePath: CONFIGURE_PATH,
  enabled: true,
  disabledByProject: false,
  projectFixable: false,
  scanned: true,
  scanFailed: false,
  canEnable: true,
  settingsPath: SETTINGS_PATH,
  canEnableProject: false,
  projectSettingsPath: null,
  ...status,
});

const withoutLicensedField = ({ licensed, ...status }) => status;

const projectResponse = (nodes = [], counts = {}) => ({
  data: {
    project: {
      __typename: 'Project',
      id: 'gid://gitlab/Project/1',
      ...namespacePayload(nodes, counts),
    },
  },
});

describe('SkillguardCard', () => {
  let wrapper;

  const createComponent = ({ provide = {}, handler } = {}) => {
    const apolloProvider = createMockApollo([
      [getSkillguardSummaryQuery, handler ?? jest.fn().mockResolvedValue(groupResponse())],
    ]);

    wrapper = mountExtended(SkillguardCard, {
      apolloProvider,
      directives: { GlTooltip: createMockDirective('gl-tooltip') },
      provide: {
        groupFullPath: 'gitlab-duo',
        projectId: null,
        projectFullPath: '',
        ...provide,
      },
    });
  };

  const findRows = () => wrapper.findAllByTestId('skillguard-row');
  const findEmptyState = () => wrapper.findByTestId('empty-state');
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findViewAllLink = () => wrapper.findByTestId('view-all-link');
  const findSeverityCounts = () => wrapper.findByTestId('severity-counts');
  const findTotalFlagged = () => wrapper.findByTestId('total-flagged');
  const findEmptyIcon = () => wrapper.findComponentByTestId('skillguard-empty-icon');
  const findEmptyTitle = () => wrapper.findByTestId('skillguard-empty-title');
  const findEmptyMessage = () => wrapper.findByTestId('skillguard-empty-message');
  const findEnableButton = () => wrapper.findByTestId('skillguard-enable-button');

  it('shows the GA title with the GA layout', () => {
    createComponent({ provide: { aiGovernanceGaLayout: true } });

    expect(wrapper.find('h3').text()).toBe('Most risky skills');
  });

  it('filters both the counts and the list by the SkillGuard scanner', async () => {
    const handler = jest.fn().mockResolvedValue(groupResponse());
    createComponent({ handler });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(expect.objectContaining({ scanner: ['skillguard'] }));
  });

  it('renders a row per flagged skill', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL'), skillNode(2, 'HIGH')])),
    });
    await waitForPromises();

    expect(findRows()).toHaveLength(2);
  });

  it('shows the skill name and its project on each row', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL', '0x-swap')])),
    });
    await waitForPromises();

    const row = findRows().at(0);
    expect(row.text()).toContain('0x-swap');
    expect(row.text()).toContain('data-pipeline');
  });

  it('links each row to that vulnerability', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([skillNode(7, 'CRITICAL')])),
    });
    await waitForPromises();

    expect(findRows().at(0).attributes('href')).toBe(
      '/acme/data-pipeline/-/security/vulnerabilities/7',
    );
  });

  it('summarises the severity counts and the flagged total', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')], { critical: 4, high: 17 })),
    });
    await waitForPromises();

    expect(findSeverityCounts().text()).toBe('4 Critical · 17 High');
    expect(findTotalFlagged().text()).toBe('21 flagged skills');
  });

  it('omits severities with no findings from the summary', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')], { critical: 2 })),
    });
    await waitForPromises();

    expect(findSeverityCounts().text()).toBe('2 Critical');
    expect(wrapper.findByTestId('risk-bar-critical').exists()).toBe(true);
    expect(wrapper.findByTestId('risk-bar-high').exists()).toBe(false);
  });

  it('sizes each risk bar segment by its share of the flagged total', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')], { critical: 1, high: 3 })),
    });
    await waitForPromises();

    expect(wrapper.findByTestId('risk-bar-critical').attributes('style')).toContain('width: 25%');
    expect(wrapper.findByTestId('risk-bar-high').attributes('style')).toContain('width: 75%');
  });

  it('names the severity and count of each risk bar segment on hover and keyboard focus', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')], { critical: 1, high: 3 })),
    });
    await waitForPromises();

    const critical = wrapper.findByTestId('risk-bar-critical');
    const high = wrapper.findByTestId('risk-bar-high');

    expect(getBinding(critical.element, 'gl-tooltip').value).toBe('1 Critical');
    expect(getBinding(high.element, 'gl-tooltip').value).toBe('3 High');
    expect(critical.attributes()).toMatchObject({
      'aria-label': '1 Critical',
      role: 'img',
      tabindex: '0',
    });
  });

  // Without the analyzer's verdict, the agreed critical/high fallback applies.
  it('names the verdict and project of each skill row on hover and keyboard focus', async () => {
    const withoutProject = { ...skillNode(2, 'HIGH'), project: null };
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(
          groupResponse([skillNode(1, 'CRITICAL'), withoutProject, skillNode(3, 'MEDIUM')]),
        ),
    });
    await waitForPromises();

    expect(getBinding(findRows().at(0).element, 'gl-tooltip').value).toBe(
      'Malicious skill in data-pipeline',
    );
    expect(getBinding(findRows().at(1).element, 'gl-tooltip').value).toBe('Suspicious skill');
    expect(getBinding(findRows().at(2).element, 'gl-tooltip').value).toBe('');
  });

  // The analyzer sets verdict and severity independently: a High finding can be malicious.
  it.each`
    severity      | verdict                           | tooltip
    ${'HIGH'}     | ${'malicious (confidence: 0.80)'} | ${'Malicious skill in data-pipeline'}
    ${'CRITICAL'} | ${'risky (confidence: 0.70)'}     | ${'Risky skill in data-pipeline'}
    ${'MEDIUM'}   | ${'dangerous'}                    | ${'Dangerous skill in data-pipeline'}
    ${'LOW'}      | ${'Suspicious (confidence: 0.6)'} | ${'Suspicious skill in data-pipeline'}
  `(
    'names a $severity finding with the "$verdict" verdict by its verdict',
    async ({ severity, verdict, tooltip }) => {
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValue(groupResponse([withVerdict(skillNode(1, severity), verdict)])),
      });
      await waitForPromises();

      expect(getBinding(findRows().at(0).element, 'gl-tooltip').value).toBe(tooltip);
      expect(wrapper.findComponentByTestId('skill-severity-icon').props('name')).toBe(
        `severity-${severity.toLowerCase()}`,
      );
    },
  );

  // `constructor` is an inherited object property, so a plain lookup would take it for a verdict.
  it.each(['safe', 'constructor'])(
    'falls back to the severity verdict when the analyzer verdict is "%s", not one it publishes',
    async (verdict) => {
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValue(groupResponse([withVerdict(skillNode(1, 'HIGH'), verdict)])),
      });
      await waitForPromises();

      expect(getBinding(findRows().at(0).element, 'gl-tooltip').value).toBe(
        'Suspicious skill in data-pipeline',
      );
    },
  );

  it('labels the card with the SkillGuard scanner badge', async () => {
    createComponent();
    await waitForPromises();

    expect(wrapper.findComponent(GlBadge).text()).toBe('SkillGuard');
  });

  // The group report has no scanner token, so it is filtered by identifier name.
  it('deep-links "View all vulnerable skills" to the group report filtered by the SkillGuard identifier', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')])),
    });
    await waitForPromises();

    expect(findViewAllLink().attributes('href')).toBe(
      '/groups/gitlab-duo/-/security/vulnerabilities?identifier=SkillGuard+Skill+Analysis',
    );
  });

  // Project scope has the scanner token, so it filters on the canonical scanner ID.
  it('deep-links to the project vulnerability report filtered by scanner', async () => {
    createComponent({
      provide: { projectId: '1', projectFullPath: 'gitlab-duo/test' },
      handler: jest.fn().mockResolvedValue(projectResponse([skillNode(1, 'CRITICAL')])),
    });
    await waitForPromises();

    expect(findViewAllLink().attributes('href')).toBe(
      '/gitlab-duo/test/-/security/vulnerability_report?scanner=skillguard',
    );
  });

  it('uses the project-level query in project mode', async () => {
    const handler = jest.fn().mockResolvedValue(projectResponse([skillNode(1, 'CRITICAL')]));
    createComponent({
      provide: { projectId: '1', projectFullPath: 'gitlab-duo/test' },
      handler,
    });
    await waitForPromises();

    expect(handler).toHaveBeenCalledWith(
      expect.objectContaining({ projectFullPath: 'gitlab-duo/test', isProject: true }),
    );
    expect(findRows()).toHaveLength(1);
  });

  it('shows a loading state, without the view-all link, while the query is in flight', () => {
    createComponent({ handler: jest.fn().mockReturnValue(new Promise(() => {})) });

    expect(findViewAllLink().exists()).toBe(false);
    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(false);
  });

  it('shows the empty state, without the view-all link, when no skill has been flagged', async () => {
    createComponent();
    await waitForPromises();

    expect(findRows()).toHaveLength(0);
    expect(findEmptyState().exists()).toBe(true);
    expect(findViewAllLink().exists()).toBe(false);
  });

  describe('empty states', () => {
    const createEmptyCard = async (status) => {
      createComponent({ provide: { skillguardStatus: status } });
      await waitForPromises();
    };

    const notConfigured = (status = {}) =>
      skillguardStatus({ configured: false, enabled: false, scanned: false, ...status });
    const flowOff = (status = {}) =>
      skillguardStatus({ enabled: false, scanned: false, ...status });
    const disabledByProject = (status = {}) =>
      flowOff({
        disabledByProject: true,
        projectFixable: true,
        canEnableProject: true,
        projectSettingsPath: PROJECT_SETTINGS_PATH,
        ...status,
      });

    it('keeps the generic message when the SkillGuard status is missing', async () => {
      await createEmptyCard(null);

      expect(findEmptyMessage().text()).toBe('No skills have been flagged by SkillGuard.');
      expect(findEmptyTitle().exists()).toBe(false);
      expect(findEmptyIcon().exists()).toBe(false);
      expect(findEnableButton().exists()).toBe(false);
    });

    it.each([
      {
        state: 'the group lacks the plan SkillGuard needs',
        status: skillguardStatus({ licensed: false, available: false, enabled: false }),
        icon: 'lock',
        message: 'SkillGuard needs GitLab Ultimate and the GitLab Duo Agent Platform.',
      },
      {
        state: 'SkillGuard scanned and found nothing',
        status: skillguardStatus(),
        icon: 'check-circle',
        message: 'No risky skills found.',
      },
      {
        state: 'SkillGuard scanned and found nothing, even if another scan failed',
        status: skillguardStatus({ scanFailed: true }),
        icon: 'check-circle',
        message: 'No risky skills found.',
      },
      {
        state: 'a SkillGuard scan failed',
        status: skillguardStatus({ scanned: false, scanFailed: true }),
        icon: 'warning',
        message: 'A SkillGuard scan failed. Check the SkillGuard job log for errors.',
      },
      {
        state: 'a project scanned while the top-level group leaves SkillGuard out',
        status: skillguardStatus({ enabled: false }),
        icon: 'check-circle',
        message: 'No risky skills found.',
      },
      {
        state: 'a scan failed while the top-level group leaves SkillGuard out',
        status: skillguardStatus({ enabled: false, scanned: false, scanFailed: true }),
        icon: 'warning',
        message: 'A SkillGuard scan failed. Check the SkillGuard job log for errors.',
      },
    ])(
      'shows one line with an icon and no action when $state',
      async ({ status, icon, message }) => {
        await createEmptyCard(status);

        expect(findEmptyIcon().props('name')).toBe(icon);
        expect(findEmptyTitle().exists()).toBe(false);
        expect(findEmptyMessage().text()).toBe(message);
        expect(findEnableButton().exists()).toBe(false);
      },
    );

    it.each([
      [
        'SkillGuard is not turned on for the group',
        skillguardStatus({ available: false, enabled: false }),
      ],
      [
        'the status has no licensed field',
        withoutLicensedField(skillguardStatus({ available: false, enabled: false })),
      ],
      [
        'the user could configure it and there are no findings',
        skillguardStatus({ available: false, configured: false, enabled: false, scanned: false }),
      ],
    ])('shows the limited beta state, with no button, when %s', async (_, status) => {
      await createEmptyCard(status);

      expect(findEmptyIcon().props('name')).toBe('information-o');
      expect(findEmptyTitle().text()).toBe('SkillGuard is in limited beta');
      expect(findEmptyMessage().text()).toBe('To join, contact your GitLab account team.');
      expect(findEnableButton().exists()).toBe(false);
    });

    describe('when SkillGuard is off', () => {
      it.each([
        [
          'no SkillGuard profile is attached, even if the flow is off',
          notConfigured(),
          CONFIGURE_PATH,
        ],
        ['the flow is not selected in GitLab Duo settings', flowOff(), SETTINGS_PATH],
        ['the project turns the flow off itself', disabledByProject(), PROJECT_SETTINGS_PATH],
        [
          'the profile is detached after a scan failed',
          notConfigured({ scanFailed: true }),
          CONFIGURE_PATH,
        ],
      ])('links Configure now to the switch that is off when %s', async (_, status, path) => {
        await createEmptyCard(status);

        expect(findEmptyIcon().props('name')).toBe('shield');
        expect(findEmptyTitle().text()).toBe('SkillGuard is off');
        expect(findEmptyMessage().text()).toBe('Turn it on to find risky skills your agents use.');
        expect(findEnableButton().text()).toBe('Configure now');
        expect(findEnableButton().attributes('href')).toBe(path);
      });

      it('uses the same copy on a project dashboard', async () => {
        createComponent({
          provide: {
            projectId: 'gid://gitlab/Project/1',
            projectFullPath: 'gitlab-duo/test',
            skillguardStatus: notConfigured({ configurePath: PROJECT_CONFIGURE_PATH }),
          },
          handler: jest.fn().mockResolvedValue(projectResponse()),
        });
        await waitForPromises();

        expect(findEmptyTitle().text()).toBe('SkillGuard is off');
        expect(findEnableButton().attributes('href')).toBe(PROJECT_CONFIGURE_PATH);
      });

      it.each([
        ['cannot attach scan profiles', notConfigured({ canConfigure: false })],
        ['has no Security configuration path', notConfigured({ configurePath: '' })],
        ['cannot change the project settings', disabledByProject({ canEnableProject: false })],
        ['has no project settings path', disabledByProject({ projectSettingsPath: null })],
      ])('asks a user who %s to ask a Maintainer', async (_, status) => {
        await createEmptyCard(status);

        expect(findEmptyTitle().text()).toBe('SkillGuard is off');
        expect(findEmptyMessage().text()).toBe('Ask a Maintainer to turn it on.');
        expect(findEnableButton().exists()).toBe(false);
      });

      it.each([
        ['cannot change the GitLab Duo settings', flowOff({ canEnable: false })],
        ['has no GitLab Duo settings path', flowOff({ settingsPath: '' })],
        ['cannot change a setting a group controls', disabledByProject({ projectFixable: false })],
      ])('asks a user who %s to ask a group Owner', async (_, status) => {
        await createEmptyCard(status);

        expect(findEmptyTitle().text()).toBe('SkillGuard is off');
        expect(findEmptyMessage().text()).toBe('Ask a group Owner to turn it on.');
        expect(findEnableButton().exists()).toBe(false);
      });
    });

    it('says the card waits for the first scan when SkillGuard is on but has not scanned', async () => {
      await createEmptyCard(skillguardStatus({ scanned: false }));

      expect(findEmptyIcon().props('name')).toBe('hourglass');
      expect(findEmptyTitle().text()).toBe('Waiting for the first scan');
      expect(findEmptyMessage().text()).toBe(
        'Results show after the next default-branch pipeline.',
      );
      expect(findEnableButton().exists()).toBe(false);
    });

    it('lists the flagged skills even when SkillGuard is now off', async () => {
      createComponent({
        provide: { skillguardStatus: skillguardStatus({ enabled: false }) },
        handler: jest.fn().mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')])),
      });
      await waitForPromises();

      expect(findRows()).toHaveLength(1);
      expect(findEmptyState().exists()).toBe(false);
      expect(findEnableButton().exists()).toBe(false);
      expect(findViewAllLink().exists()).toBe(true);
    });

    it('keeps the error alert, without the view-all link, when the query fails', async () => {
      createComponent({
        provide: { skillguardStatus: skillguardStatus({ enabled: false }) },
        handler: jest.fn().mockRejectedValue(new Error('failed')),
      });
      await waitForPromises();

      expect(findAlert().exists()).toBe(true);
      expect(findEmptyState().exists()).toBe(false);
      expect(findViewAllLink().exists()).toBe(false);
    });

    it('keeps the loading state while the query is in flight', () => {
      createComponent({
        provide: { skillguardStatus: skillguardStatus({ enabled: false }) },
        handler: jest.fn().mockReturnValue(new Promise(() => {})),
      });

      expect(findEmptyState().exists()).toBe(false);
      expect(findEnableButton().exists()).toBe(false);
    });

    it.each`
      aiGovernanceGaLayout | tag
      ${false}             | ${'H3'}
      ${true}              | ${'H4'}
    `(
      'renders the title as $tag when aiGovernanceGaLayout is $aiGovernanceGaLayout',
      async ({ aiGovernanceGaLayout, tag }) => {
        createComponent({
          provide: { aiGovernanceGaLayout, skillguardStatus: skillguardStatus({ scanned: false }) },
        });
        await waitForPromises();

        expect(findEmptyTitle().element.tagName).toBe(tag);
      },
    );
  });

  // severity is nullable on VulnerabilityType, and an undefined severity would
  // render a severity-undefined icon name and CSS class.
  it('falls back to the unknown severity icon when a finding has no severity', async () => {
    createComponent({
      handler: jest.fn().mockResolvedValue(groupResponse([skillNode(1, null)])),
    });
    await waitForPromises();

    expect(wrapper.findComponentByTestId('skill-severity-icon').props('name')).toBe(
      'severity-unknown',
    );
  });

  // The icon is presentational, so severity would otherwise be invisible to a
  // screen reader. The label reuses the severity name the summary line shows.
  it('exposes the severity to assistive technology via an aria-label', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([withVerdict(skillNode(1, 'HIGH'), 'malicious')])),
    });
    await waitForPromises();

    expect(wrapper.findComponentByTestId('skill-severity-icon').attributes('aria-label')).toBe(
      'High',
    );
  });

  it('shows an error alert when the query fails', async () => {
    createComponent({ handler: jest.fn().mockRejectedValue(new Error('failed')) });
    await waitForPromises();

    expect(findAlert().exists()).toBe(true);
  });

  // Counts are per severity, so they never carry a verdict.
  it('names every count by its severity', async () => {
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValue(groupResponse([skillNode(1, 'MEDIUM')], { medium: 3, low: 1 })),
    });
    await waitForPromises();

    expect(findSeverityCounts().text()).toBe('3 Medium · 1 Low');
  });

  describe('tracking', () => {
    const { bindInternalEventDocument } = useMockInternalEventsTracking();

    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(groupResponse([skillNode(1, 'CRITICAL')])),
      });
      await waitForPromises();
    });

    it('marks the view-all link as a card link click on the skillguard card', () => {
      expect(findViewAllLink().attributes()).toMatchObject({
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'skillguard',
        'data-event-property': 'view_all',
      });
    });

    it('tracks a click on the view-all link', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="view-all-link"]');

      expect(trackEventSpy).toHaveBeenCalledWith('click_card_link_on_ai_governance_dashboard', {
        label: 'skillguard',
        property: 'view_all',
      });
    });

    it('marks each row as a card link click on the skillguard card', () => {
      expect(findRows().at(0).attributes()).toMatchObject({
        'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
        'data-event-label': 'skillguard',
        'data-event-property': 'row',
      });
    });

    it('tracks a row click', () => {
      const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

      triggerEvent('[data-testid="skillguard-row"]');

      expect(trackEventSpy).toHaveBeenCalledWith('click_card_link_on_ai_governance_dashboard', {
        label: 'skillguard',
        property: 'row',
      });
    });

    describe('when SkillGuard is off', () => {
      beforeEach(async () => {
        createComponent({
          provide: {
            skillguardStatus: skillguardStatus({
              configured: false,
              enabled: false,
              scanned: false,
            }),
          },
        });
        await waitForPromises();
      });

      it('marks the enable button as a card link click on the skillguard card', () => {
        expect(findEnableButton().attributes()).toMatchObject({
          'data-event-tracking': 'click_card_link_on_ai_governance_dashboard',
          'data-event-label': 'skillguard',
          'data-event-property': 'enable',
        });
      });

      it('tracks a click on the enable button', () => {
        const { triggerEvent, trackEventSpy } = bindInternalEventDocument(wrapper.element);

        triggerEvent('[data-testid="skillguard-enable-button"]');

        expect(trackEventSpy).toHaveBeenCalledWith('click_card_link_on_ai_governance_dashboard', {
          label: 'skillguard',
          property: 'enable',
        });
      });
    });
  });

  // Returns whether the card stopped the link, then stops it anyway, since jsdom cannot navigate.
  const clickRow = (init = {}) => {
    let preventedByCard;
    const stopNavigation = (event) => {
      preventedByCard = event.defaultPrevented;
      event.preventDefault();
    };

    wrapper.element.addEventListener('click', stopNavigation);
    findRows()
      .at(0)
      .element.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, ...init }));
    wrapper.element.removeEventListener('click', stopNavigation);

    return preventedByCard;
  };

  describe('with the side panel', () => {
    let openGovernancePanel;

    beforeEach(async () => {
      openGovernancePanel = jest.fn();
      createComponent({
        provide: { openGovernancePanel },
        handler: jest.fn().mockResolvedValue(groupResponse([skillNode(7, 'CRITICAL', '0x-swap')])),
      });
      await waitForPromises();
    });

    it('opens the skill in the panel instead of following the link', () => {
      expect(clickRow()).toBe(true);
      expect(openGovernancePanel).toHaveBeenCalledWith('skill', {
        vulnerabilityId: 'gid://gitlab/Vulnerability/7',
        title: '0x-swap',
        href: '/acme/data-pipeline/-/security/vulnerabilities/7',
      });
    });

    it.each(['ctrlKey', 'metaKey', 'shiftKey'])(
      'follows the link on a click with %s, to open the vulnerability elsewhere',
      (key) => {
        expect(clickRow({ [key]: true })).toBe(false);
        expect(openGovernancePanel).not.toHaveBeenCalled();
      },
    );
  });

  describe('without the side panel, as with the flag off', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(groupResponse([skillNode(7, 'CRITICAL', '0x-swap')])),
      });
      await waitForPromises();
    });

    it('follows the link', () => {
      expect(clickRow()).toBe(false);
    });
  });
});
