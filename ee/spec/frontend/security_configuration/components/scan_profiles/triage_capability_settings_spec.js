import { GlCollapsibleListbox, GlToken } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import TriageDependencySettings from 'ee/security_configuration/components/scan_profiles/triage_dependency_settings.vue';
import TriageCapabilitySettings from 'ee/security_configuration/components/scan_profiles/triage_capability_settings.vue';

describe('TriageCapabilitySettings', () => {
  let wrapper;

  const createComponent = ({
    triggerType = 'SAST_VULNERABILITY_RESOLUTION',
    configuration = { severityLevel: 'MEDIUM', runMode: 'AUTO', cweClasses: [] },
    disabled = false,
  } = {}) => {
    wrapper = shallowMountExtended(TriageCapabilitySettings, {
      propsData: { triggerType, configuration, disabled },
      stubs: {
        GlFormGroup: { template: '<fieldset><slot /></fieldset>' },
      },
    });
  };

  const findSeverityChips = () => wrapper.findAllByTestId('severity-chip');
  const activeSeverities = () =>
    findSeverityChips()
      .wrappers.filter((chip) => chip.attributes('aria-pressed') === 'true')
      .map((chip) => chip.text());
  const findRunMode = () => wrapper.findComponentByTestId('run-mode-radios');
  const findCweListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findCweTokens = () => wrapper.findAllComponents(GlToken);
  const findFalsePositive = () => wrapper.findComponentByTestId('false-positive-radios');
  const lastChange = () => wrapper.emitted('change').at(-1)[0];

  describe('severity', () => {
    it('turns on the floor and everything above it', () => {
      createComponent();

      expect(activeSeverities()).toEqual(['Critical', 'High', 'Medium']);
    });

    it('shows every severity, turned off below the floor', () => {
      createComponent();

      expect(findSeverityChips().wrappers.map((chip) => chip.text())).toEqual([
        'Critical',
        'High',
        'Medium',
        'Low',
        'Unknown',
        'Info',
      ]);
    });

    it('moves the floor to a level below it', async () => {
      createComponent();
      await findSeverityChips().at(3).trigger('click');

      expect(lastChange()).toEqual({ key: 'severityLevel', value: 'LOW' });
    });

    it('moves the floor to a level above it', async () => {
      createComponent();
      await findSeverityChips().at(1).trigger('click');

      expect(lastChange()).toEqual({ key: 'severityLevel', value: 'HIGH' });
    });

    it('raises the floor one level when its level is turned off', async () => {
      createComponent();
      await findSeverityChips().at(2).trigger('click');

      expect(lastChange()).toEqual({ key: 'severityLevel', value: 'HIGH' });
    });

    it('keeps Critical on when it is the floor', async () => {
      createComponent({ configuration: { severityLevel: 'CRITICAL', runMode: 'AUTO' } });
      await findSeverityChips().at(0).trigger('click');

      expect(lastChange()).toEqual({ key: 'severityLevel', value: 'CRITICAL' });
    });
  });

  describe('run mode', () => {
    it('selects the current run mode', () => {
      createComponent({ configuration: { severityLevel: 'HIGH', runMode: 'MANUAL' } });

      expect(findRunMode().props('checked')).toBe('MANUAL');
    });

    it('emits the new run mode', () => {
      createComponent();
      findRunMode().vm.$emit('change', 'MANUAL');

      expect(lastChange()).toEqual({ key: 'runMode', value: 'MANUAL' });
    });
  });

  describe('for vulnerability context', () => {
    beforeEach(() => {
      createComponent({
        triggerType: 'VULNERABILITY_ENRICHMENT',
        configuration: { severityLevel: 'HIGH', runMode: 'AUTO' },
      });
    });

    it('offers the severity', () => {
      expect(activeSeverities()).toEqual(['Critical', 'High']);
    });

    it('offers no run mode', () => {
      expect(findRunMode().exists()).toBe(false);
    });
  });

  describe('when disabled', () => {
    beforeEach(() => {
      createComponent({
        configuration: {
          severityLevel: 'HIGH',
          runMode: 'MANUAL',
          cweClasses: ['CWE-79'],
          falsePositiveConfidence: 'LIKELY_FALSE_POSITIVE',
        },
        disabled: true,
      });
    });

    it('explains in a tooltip how to change the settings', () => {
      expect(wrapper.findByTestId('capability-settings').attributes('title')).toBe(
        'Turn on this capability to change these settings.',
      );
    });

    it('still shows the stored values', () => {
      expect(activeSeverities()).toEqual(['Critical', 'High']);
      expect(findRunMode().props('checked')).toBe('MANUAL');
      expect(findCweTokens()).toHaveLength(1);
      expect(findFalsePositive().props('checked')).toBe('LIKELY_FALSE_POSITIVE');
    });

    it('disables every control', () => {
      expect(findSeverityChips().wrappers.every((chip) => chip.attributes('disabled'))).toBe(true);
      expect(findRunMode().props('disabled')).toBe(true);
      expect(findCweListbox().props('disabled')).toBe(true);
      expect(findFalsePositive().props('disabled')).toBe(true);
    });

    it('shows the not-allowed cursor on the severity chips', () => {
      expect(findSeverityChips().at(0).classes()).toContain('!gl-cursor-not-allowed');
    });

    it('does not let a class be removed', () => {
      expect(findCweTokens().at(0).props('viewOnly')).toBe(true);
    });
  });

  it('shows no tooltip when enabled', () => {
    createComponent();

    expect(wrapper.findByTestId('capability-settings').attributes('title')).toBe('');
  });

  describe('for dependency scanning', () => {
    const configuration = {
      severityLevel: 'HIGH',
      upgradePolicy: 'MINOR',
      openMergeRequestsLimit: 30,
      cooldown: 7,
      runnerTags: [],
      batchUpdates: false,
      maxUpdatesPerBatch: 10,
    };
    const findDependency = () => wrapper.findComponent(TriageDependencySettings);

    it('offers no level below Low', () => {
      createComponent({ triggerType: 'SBOM_INGESTED', configuration });

      expect(findSeverityChips().wrappers.map((chip) => chip.text())).toEqual([
        'Critical',
        'High',
        'Medium',
        'Low',
      ]);
      expect(activeSeverities()).toEqual(['Critical', 'High']);
    });

    it('shows a stored level below Low as Low', () => {
      createComponent({
        triggerType: 'SBOM_INGESTED',
        configuration: { ...configuration, severityLevel: 'INFO' },
      });

      expect(activeSeverities()).toEqual(['Critical', 'High', 'Medium', 'Low']);
    });

    it('raises the floor one level when Low is turned off', async () => {
      createComponent({
        triggerType: 'SBOM_INGESTED',
        configuration: { ...configuration, severityLevel: 'INFO' },
      });
      await findSeverityChips().at(3).trigger('click');

      expect(lastChange()).toEqual({ key: 'severityLevel', value: 'MEDIUM' });
    });

    it('shows the dependency settings, and no run mode, CWE classes or assessment', () => {
      createComponent({ triggerType: 'SBOM_INGESTED', configuration });

      expect(findDependency().exists()).toBe(true);
      expect(findRunMode().exists()).toBe(false);
      expect(findCweListbox().exists()).toBe(false);
      expect(findFalsePositive().exists()).toBe(false);
    });

    it('passes the stored settings, with the defaults for missing ones', () => {
      createComponent({
        triggerType: 'SBOM_INGESTED',
        configuration: { upgradePolicy: 'PATCH', cooldown: null, runnerTags: null },
      });

      expect(findDependency().props('settings')).toMatchObject({
        severityLevel: 'HIGH',
        upgradePolicy: 'PATCH',
        cooldown: 7,
        runnerTags: [],
        batchUpdates: false,
      });
    });

    it('passes the validation errors', () => {
      createComponent({
        triggerType: 'SBOM_INGESTED',
        configuration: { ...configuration, cooldown: 101 },
      });

      expect(findDependency().props('errors')).toEqual({
        cooldown: 'Enter a whole number of days from 0 to 100.',
      });
    });

    it('passes the disabled state', () => {
      createComponent({ triggerType: 'SBOM_INGESTED', configuration, disabled: true });

      expect(findDependency().props('disabled')).toBe(true);
    });

    it('relays a change', () => {
      createComponent({ triggerType: 'SBOM_INGESTED', configuration });
      findDependency().vm.$emit('change', { key: 'cooldown', value: 3 });

      expect(lastChange()).toEqual({ key: 'cooldown', value: 3 });
    });

    it('shows no dependency settings for the other capabilities', () => {
      createComponent();

      expect(findDependency().exists()).toBe(false);
    });
  });

  describe('without stored settings', () => {
    beforeEach(() => {
      createComponent({ configuration: null });
    });

    it('shows the defaults', () => {
      expect(activeSeverities()).toEqual(['Critical', 'High', 'Medium']);
      expect(findRunMode().props('checked')).toBe('AUTO');
    });
  });

  describe('CWE class targeting', () => {
    it('lists the classes and shows none selected', () => {
      createComponent();

      expect(findCweListbox().props('selected')).toEqual([]);
      expect(findCweListbox().props('toggleText')).toBe('All CWE classes');
      expect(findCweTokens()).toHaveLength(0);
    });

    it('offers a name next to each class', () => {
      createComponent();

      expect(findCweListbox().props('items')[0]).toEqual({
        value: 'CWE-79',
        text: 'CWE-79 · Cross-site scripting (XSS)',
      });
    });

    it('shows the selected classes as tokens and counts them', () => {
      createComponent({
        configuration: {
          severityLevel: 'MEDIUM',
          runMode: 'AUTO',
          cweClasses: ['CWE-79', 'CWE-89'],
        },
      });

      expect(findCweListbox().props('toggleText')).toBe('2 CWE classes selected');
      expect(findCweTokens().wrappers.map((token) => token.text())).toEqual([
        'CWE-79 · Cross-site scripting (XSS)',
        'CWE-89 · SQL injection',
      ]);
    });

    it('counts a single class in the singular', () => {
      createComponent({
        configuration: { severityLevel: 'MEDIUM', runMode: 'AUTO', cweClasses: ['CWE-79'] },
      });

      expect(findCweListbox().props('toggleText')).toBe('1 CWE class selected');
    });

    it('keeps a stored class that is not in the list, so it can be removed', () => {
      createComponent({
        configuration: { severityLevel: 'MEDIUM', runMode: 'AUTO', cweClasses: ['CWE-120'] },
      });

      expect(findCweListbox().props('items')).toContainEqual({
        value: 'CWE-120',
        text: 'CWE-120',
      });
      expect(findCweTokens().at(0).text()).toBe('CWE-120');
    });

    it('emits the selected classes', () => {
      createComponent();
      findCweListbox().vm.$emit('select', ['CWE-22']);

      expect(lastChange()).toEqual({ key: 'cweClasses', value: ['CWE-22'] });
    });

    it('removes a class from its token', () => {
      createComponent({
        configuration: {
          severityLevel: 'MEDIUM',
          runMode: 'AUTO',
          cweClasses: ['CWE-79', 'CWE-89'],
        },
      });
      findCweTokens().at(0).vm.$emit('close');

      expect(lastChange()).toEqual({ key: 'cweClasses', value: ['CWE-89'] });
    });

    it('is also offered for SAST false positive detection', () => {
      createComponent({ triggerType: 'SAST_FALSE_POSITIVE' });

      expect(findCweListbox().exists()).toBe(true);
    });

    it('is not offered for secret detection', () => {
      createComponent({ triggerType: 'SECRET_DETECTION_FALSE_POSITIVE' });

      expect(findCweListbox().exists()).toBe(false);
    });
  });

  describe('false-positive assessment', () => {
    it('offers no restriction and both assessments', () => {
      createComponent();

      expect(
        findFalsePositive()
          .props('options')
          .map(({ value }) => value),
      ).toEqual(['', 'LIKELY_NOT_FALSE_POSITIVE', 'LIKELY_FALSE_POSITIVE']);
    });

    it('selects no restriction when unset', () => {
      createComponent();

      expect(findFalsePositive().props('checked')).toBe('');
    });

    it('selects the stored assessment', () => {
      createComponent({
        configuration: {
          severityLevel: 'MEDIUM',
          runMode: 'AUTO',
          falsePositiveConfidence: 'LIKELY_FALSE_POSITIVE',
        },
      });

      expect(findFalsePositive().props('checked')).toBe('LIKELY_FALSE_POSITIVE');
    });

    it('emits the chosen assessment', () => {
      createComponent();
      findFalsePositive().vm.$emit('change', 'LIKELY_NOT_FALSE_POSITIVE');

      expect(lastChange()).toEqual({
        key: 'falsePositiveConfidence',
        value: 'LIKELY_NOT_FALSE_POSITIVE',
      });
    });

    it('emits null when no restriction is chosen', () => {
      createComponent();
      findFalsePositive().vm.$emit('change', '');

      expect(lastChange()).toEqual({ key: 'falsePositiveConfidence', value: null });
    });

    it.each(['SAST_FALSE_POSITIVE', 'SECRET_DETECTION_FALSE_POSITIVE'])(
      'is not offered for %s',
      (triggerType) => {
        createComponent({ triggerType });

        expect(findFalsePositive().exists()).toBe(false);
      },
    );
  });
});
