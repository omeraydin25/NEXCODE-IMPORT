import {
  scanTypeName,
  scanTypeSentenceCase,
  scanTypeHelpLink,
  isScanProfileTypeVisible,
  resolveTriggers,
  allowedTriggersFor,
  getDefaultProfile,
  filterProfilesBySearch,
  getTriagePresets,
  isDefaultProfile,
  postReviewThreadsFor,
  postsReviewThreads,
  classifyConfigurationVariables,
  buildEditableConfigurationRows,
  isTriggerConfigurable,
  managedByLabel,
  duplicateProfileName,
  textToStringList,
  displayConfigurationValue,
  isValidConfigurationValue,
  multiSelectToggleText,
  numberInvalidFeedback,
  isOffForGroup,
  triageCapabilityStatus,
  selectionLabel,
  buildTriageTriggers,
  effectiveTriageConfiguration,
  hasTriageSettingErrors,
  triageDefaultConfiguration,
  triageSettingErrors,
} from 'ee/security_configuration/components/scan_profiles/utils';
import {
  VALUE_TYPE_BOOLEAN,
  VALUE_TYPE_ENUM,
  VALUE_TYPE_MULTI_SELECT,
  VALUE_TYPE_INTEGER,
  VALUE_TYPE_STRING,
  VALUE_TYPE_STRING_LIST,
} from 'ee/security_configuration/components/scan_profiles/variable_definitions';
import {
  SCAN_PROFILE_TYPE_BUSINESS_LOGIC,
  SCAN_PROFILE_TYPE_SAST,
  SCAN_PROFILE_TYPE_SECRET_DETECTION,
  SCAN_PROFILE_TYPE_SKILLGUARD,
  SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION,
} from '~/security_configuration/constants';
import {
  mockDependencyScanningVariableDefinitions,
  mockSastVariableDefinitions,
  mockSecretDetectionVariableDefinitions,
} from './mock_data';

const MERGE_REQUEST = 'MERGE_REQUEST_PIPELINE';
const DEFAULT_BRANCH = 'DEFAULT_BRANCH_PIPELINE';
const GIT_PUSH = 'GIT_PUSH_EVENT';

const HISTORIC_SCAN = 'historicScan';
const EXCLUDED_PATHS = 'excludedPaths';

const buildConfiguration = (values) => ({
  __typename: 'SecretDetectionConfiguration',
  secureAnalyzersPrefix: null,
  imageSuffix: null,
  historicScan: null,
  logOptions: null,
  excludedPaths: null,
  rulesetGitReference: null,
  ...values,
});

const buildSetting = (triggerType, values) => ({
  triggerType,
  configuration: values ? buildConfiguration(values) : null,
});

const VARIABLE_DEFINITIONS = {
  [SCAN_PROFILE_TYPE_SECRET_DETECTION]: mockSecretDetectionVariableDefinitions,
  [SCAN_PROFILE_TYPE_SAST]: mockSastVariableDefinitions,
  DEPENDENCY_SCANNING: mockDependencyScanningVariableDefinitions,
};

const classify = ({ triggers, triggerSettings, scanType = SCAN_PROFILE_TYPE_SECRET_DETECTION }) =>
  classifyConfigurationVariables({
    scanType,
    triggers,
    triggerSettings,
    variableDefinitions: VARIABLE_DEFINITIONS[scanType],
  });

describe('scan profile utils', () => {
  describe('scanTypeName', () => {
    it('names a known scan type', () => {
      expect(scanTypeName(SCAN_PROFILE_TYPE_SECRET_DETECTION)).toBe('Secret detection');
    });

    it('names the business logic scan type', () => {
      expect(scanTypeName(SCAN_PROFILE_TYPE_BUSINESS_LOGIC)).toBe('Business logic');
    });

    it('falls back to the raw value for an unknown scan type', () => {
      expect(scanTypeName('NOT_A_SCANNER')).toBe('NOT_A_SCANNER');
    });
  });

  describe('scanTypeSentenceCase', () => {
    it('lowercases the leading letter of a Title Case name', () => {
      expect(scanTypeSentenceCase(SCAN_PROFILE_TYPE_SECRET_DETECTION)).toBe('secret detection');
    });

    it('keeps an all-caps acronym as-is', () => {
      expect(scanTypeSentenceCase(SCAN_PROFILE_TYPE_SAST)).toBe('SAST');
    });
  });

  describe('scanTypeHelpLink', () => {
    it('links to the help page for a known scan type', () => {
      expect(scanTypeHelpLink(SCAN_PROFILE_TYPE_SAST)).toBe(
        '/help/user/application_security/sast/_index',
      );
    });

    it('links business logic to its docs page', () => {
      expect(scanTypeHelpLink(SCAN_PROFILE_TYPE_BUSINESS_LOGIC)).toBe(
        '/help/user/application_security/business_logic_scanning/_index',
      );
    });

    it('has no link for an unknown scan type', () => {
      expect(scanTypeHelpLink('NOT_A_SCANNER')).toBeUndefined();
    });
  });

  describe('isScanProfileTypeVisible', () => {
    it('shows a scan type with a category', () => {
      expect(isScanProfileTypeVisible('SAST')).toBe(true);
    });

    it('hides a scan type without a category', () => {
      expect(isScanProfileTypeVisible('NOT_A_SCANNER')).toBe(false);
    });

    it('shows triage with the feature flag enabled', () => {
      window.gon.features = { triageAndRemediationProfilesUi: true };

      expect(isScanProfileTypeVisible('TRIAGE_AND_REMEDIATION')).toBe(true);
    });

    it('hides triage with the feature flag disabled', () => {
      window.gon.features = { triageAndRemediationProfilesUi: false };

      expect(isScanProfileTypeVisible('TRIAGE_AND_REMEDIATION')).toBe(false);
    });
  });

  describe('managedByLabel', () => {
    it('returns GitLab for a recommended profile', () => {
      expect(managedByLabel({ gitlabRecommended: true }, 'Acme Corp')).toBe('GitLab');
    });

    it('returns the owning group name', () => {
      expect(managedByLabel({ gitlabRecommended: false }, 'Acme Corp')).toBe('Acme Corp');
    });

    it('returns Custom without a group name', () => {
      expect(managedByLabel({ gitlabRecommended: false }, '')).toBe('Custom');
    });
  });

  describe('duplicateProfileName', () => {
    it('suffixes the source name with (copy)', () => {
      expect(duplicateProfileName('My profile')).toBe('My profile (copy)');
    });

    it('ignores names already in use by other profiles', () => {
      expect(duplicateProfileName('My profile', ['Another profile'])).toBe('My profile (copy)');
    });

    it('numbers the copy when (copy) is taken', () => {
      expect(duplicateProfileName('My profile', ['My profile', 'My profile (copy)'])).toBe(
        'My profile (copy 2)',
      );
    });

    it('keeps counting until it finds a free name', () => {
      const taken = ['My profile (copy)', 'My profile (copy 2)', 'My profile (copy 3)'];

      expect(duplicateProfileName('My profile', taken)).toBe('My profile (copy 4)');
    });

    it('treats existing names as taken regardless of case', () => {
      expect(duplicateProfileName('My profile', ['MY PROFILE (COPY)'])).toBe('My profile (copy 2)');
    });
  });

  describe('resolveTriggers', () => {
    it('resolves each trigger type to its definition', () => {
      const triggers = resolveTriggers(
        [MERGE_REQUEST, GIT_PUSH],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );

      expect(triggers.map(({ anchor }) => anchor)).toEqual([
        'merge-request-pipeline',
        'secret-push-protection',
      ]);
    });

    it('includes the triggerType on each resolved definition', () => {
      const triggers = resolveTriggers(
        [MERGE_REQUEST, GIT_PUSH],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );

      expect(triggers.map(({ triggerType }) => triggerType)).toEqual([MERGE_REQUEST, GIT_PUSH]);
    });

    it('drops a trigger type the scan type does not allow', () => {
      const triggers = resolveTriggers(
        [MERGE_REQUEST, 'NOT_A_TRIGGER'],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );

      expect(triggers.map(({ anchor }) => anchor)).toEqual(['merge-request-pipeline']);
    });

    it.each([null, undefined, []])('returns an empty list for %p', (triggers) => {
      expect(resolveTriggers(triggers)).toEqual([]);
    });

    it('uses the scan type override for business logic merge request pipelines', () => {
      const [trigger] = resolveTriggers([MERGE_REQUEST], SCAN_PROFILE_TYPE_BUSINESS_LOGIC);

      expect(trigger.anchor).toBe('merge-request-pipeline');
      expect(trigger.infoDescription).toContain('files a merge request changes');
    });

    it('uses the scan type override for SkillGuard default branch pipelines', () => {
      const [trigger] = resolveTriggers([DEFAULT_BRANCH], SCAN_PROFILE_TYPE_SKILLGUARD);

      expect(trigger.anchor).toBe('default-branch-pipeline');
      expect(trigger.infoDescription).toContain('AI agent skill files on the default branch');
    });

    it('drops a merge request pipeline trigger saved on a SkillGuard profile', () => {
      const triggers = resolveTriggers(
        [MERGE_REQUEST, DEFAULT_BRANCH],
        SCAN_PROFILE_TYPE_SKILLGUARD,
      );

      expect(triggers.map(({ triggerType }) => triggerType)).toEqual([DEFAULT_BRANCH]);
    });

    it('keeps the generic text for other scan types', () => {
      const [trigger] = resolveTriggers([MERGE_REQUEST], SCAN_PROFILE_TYPE_SAST);

      expect(trigger.infoDescription).not.toContain('files a merge request changes');
    });

    it('orders triggers by the canonical order for the scan type, regardless of input order', () => {
      const triggers = resolveTriggers(
        [GIT_PUSH, DEFAULT_BRANCH, MERGE_REQUEST],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );

      expect(triggers.map(({ anchor }) => anchor)).toEqual([
        'merge-request-pipeline',
        'default-branch-pipeline',
        'secret-push-protection',
      ]);
    });

    it('keeps the same order after a trigger is disabled and re-enabled', () => {
      const reordered = resolveTriggers(
        [MERGE_REQUEST, DEFAULT_BRANCH, GIT_PUSH],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );
      const original = resolveTriggers(
        [GIT_PUSH, MERGE_REQUEST, DEFAULT_BRANCH],
        SCAN_PROFILE_TYPE_SECRET_DETECTION,
      );

      expect(reordered.map(({ anchor }) => anchor)).toEqual(original.map(({ anchor }) => anchor));
    });
  });

  describe('allowedTriggersFor', () => {
    it('lists all three secret detection triggers', () => {
      expect(allowedTriggersFor(SCAN_PROFILE_TYPE_SECRET_DETECTION)).toEqual([
        'MERGE_REQUEST_PIPELINE',
        'DEFAULT_BRANCH_PIPELINE',
        'GIT_PUSH_EVENT',
      ]);
    });

    it('lists only pipeline triggers for SAST (no push-time trigger)', () => {
      expect(allowedTriggersFor(SCAN_PROFILE_TYPE_SAST)).toEqual([
        'MERGE_REQUEST_PIPELINE',
        'DEFAULT_BRANCH_PIPELINE',
      ]);
    });

    it('returns pipeline triggers for dependency scanning', () => {
      expect(allowedTriggersFor('DEPENDENCY_SCANNING')).toEqual([
        'MERGE_REQUEST_PIPELINE',
        'DEFAULT_BRANCH_PIPELINE',
      ]);
    });

    it('lists only the merge request pipeline trigger for business logic', () => {
      expect(allowedTriggersFor(SCAN_PROFILE_TYPE_BUSINESS_LOGIC)).toEqual([
        'MERGE_REQUEST_PIPELINE',
      ]);
    });

    it('lists only the default branch pipeline trigger for SkillGuard', () => {
      expect(allowedTriggersFor(SCAN_PROFILE_TYPE_SKILLGUARD)).toEqual([DEFAULT_BRANCH]);
    });

    it('returns an empty list for an unknown scan type', () => {
      expect(allowedTriggersFor('NOT_A_SCANNER')).toEqual([]);
    });
  });

  describe('getDefaultProfile', () => {
    const custom = { id: 'custom', name: 'Custom', gitlabRecommended: false };
    const recommended = { id: 'recommended', name: 'SAST (default)', gitlabRecommended: true };
    const conservative = {
      id: 'conservative',
      name: 'Triage and Remediation (Conservative)',
      gitlabRecommended: true,
    };
    const standard = {
      id: 'standard',
      name: 'Triage and Remediation (Standard)',
      gitlabRecommended: true,
    };

    it('returns the standard preset for triage', () => {
      expect(
        getDefaultProfile(SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION, [
          custom,
          conservative,
          standard,
        ]),
      ).toBe(standard);
    });

    it('returns a recommended triage preset as fallback', () => {
      expect(
        getDefaultProfile(SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION, [custom, conservative]),
      ).toBe(conservative);
    });

    it('returns the default Business Logic preset over Security Review', () => {
      const securityReview = { id: 'review', name: 'Security Review', gitlabRecommended: true };
      const businessLogic = { id: 'bl', name: 'Business Logic (default)', gitlabRecommended: true };

      expect(
        getDefaultProfile(SCAN_PROFILE_TYPE_BUSINESS_LOGIC, [securityReview, businessLogic]),
      ).toBe(businessLogic);
    });

    it('returns the recommended profile for other types', () => {
      expect(getDefaultProfile(SCAN_PROFILE_TYPE_SAST, [custom, recommended])).toBe(recommended);
    });

    it('returns the first profile if none is recommended', () => {
      expect(getDefaultProfile(SCAN_PROFILE_TYPE_SAST, [custom])).toBe(custom);
    });
  });

  describe('filterProfilesBySearch', () => {
    const profiles = [
      { id: '1', name: 'Standard', description: 'Balanced defaults' },
      { id: '2', name: 'Conservative', description: null },
      { id: '3', description: 'Custom profile' },
    ];

    it('returns every profile for a blank term', () => {
      expect(filterProfilesBySearch(profiles, '   ')).toBe(profiles);
    });

    it('matches the name, ignoring case and surrounding whitespace', () => {
      expect(filterProfilesBySearch(profiles, '  CONSERV ')).toEqual([profiles[1]]);
    });

    it('matches the description', () => {
      expect(filterProfilesBySearch(profiles, 'balanced')).toEqual([profiles[0]]);
    });

    it('copes with a missing name or description', () => {
      expect(filterProfilesBySearch(profiles, 'custom')).toEqual([profiles[2]]);
    });

    it('returns nothing when no profile matches', () => {
      expect(filterProfilesBySearch(profiles, 'zzz')).toEqual([]);
    });
  });

  describe('getTriagePresets', () => {
    const sast = { id: 'sast', scanType: SCAN_PROFILE_TYPE_SAST };
    const triage = { id: 'triage', scanType: SCAN_PROFILE_TYPE_TRIAGE_AND_REMEDIATION };

    it('returns the triage and remediation profiles', () => {
      expect(getTriagePresets([sast, triage])).toEqual([triage]);
    });

    it('returns an empty list by default', () => {
      expect(getTriagePresets()).toEqual([]);
    });
  });

  describe('isDefaultProfile', () => {
    const businessLogic = {
      id: 'bl',
      name: 'Business Logic (default)',
      scanType: SCAN_PROFILE_TYPE_BUSINESS_LOGIC,
      gitlabRecommended: true,
    };
    const securityReview = { ...businessLogic, id: 'review', name: 'Security Review' };
    const profiles = [businessLogic, securityReview];

    it('is true for the scan type default', () => {
      expect(isDefaultProfile(businessLogic, profiles)).toBe(true);
    });

    it('is false for another GitLab-recommended profile', () => {
      expect(isDefaultProfile(securityReview, profiles)).toBe(false);
    });

    it('is false for a custom profile, even when it is the only one', () => {
      const custom = { ...businessLogic, id: 'custom', gitlabRecommended: false };

      expect(isDefaultProfile(custom, [custom])).toBe(false);
    });

    it('falls back to gitlabRecommended without a profile list', () => {
      expect(isDefaultProfile(securityReview)).toBe(true);
      expect(isDefaultProfile({ gitlabRecommended: false })).toBe(false);
    });
  });

  describe('postReviewThreadsFor', () => {
    const triggerSettings = [
      { triggerType: 'MERGE_REQUEST_PIPELINE', configuration: { postReviewThreads: false } },
      { triggerType: 'DEFAULT_BRANCH_PIPELINE', configuration: { historicScan: true } },
    ];

    it('returns the setting of the trigger', () => {
      expect(postReviewThreadsFor(triggerSettings, 'MERGE_REQUEST_PIPELINE')).toBe(false);
    });

    it('returns null for a trigger without the setting', () => {
      expect(postReviewThreadsFor(triggerSettings, 'DEFAULT_BRANCH_PIPELINE')).toBeNull();
      expect(postReviewThreadsFor(triggerSettings, 'GIT_PUSH_EVENT')).toBeNull();
      expect(postReviewThreadsFor(null, 'MERGE_REQUEST_PIPELINE')).toBeNull();
    });
  });

  describe('postsReviewThreads', () => {
    it.each([
      [[{ configuration: { postReviewThreads: true } }], true],
      [[{ configuration: { postReviewThreads: false } }], false],
      [[{ configuration: null }], false],
      [undefined, false],
    ])('for trigger settings %j returns %s', (triggerSettings, expected) => {
      expect(postsReviewThreads({ triggerSettings })).toBe(expected);
    });
  });

  describe('isTriggerConfigurable', () => {
    it.each`
      scanType                              | triggerType      | expected
      ${SCAN_PROFILE_TYPE_SECRET_DETECTION} | ${MERGE_REQUEST} | ${true}
      ${SCAN_PROFILE_TYPE_SECRET_DETECTION} | ${GIT_PUSH}      | ${false}
      ${SCAN_PROFILE_TYPE_SECRET_DETECTION} | ${'FUTURE_TYPE'} | ${true}
      ${'SAST'}                             | ${GIT_PUSH}      | ${true}
    `('is $expected for $scanType and $triggerType', ({ scanType, triggerType, expected }) => {
      expect(isTriggerConfigurable(scanType, triggerType)).toBe(expected);
    });
  });

  describe('classifyConfigurationVariables', () => {
    describe('hasConfigurableTriggers', () => {
      it.each`
        description                            | triggers                     | expected
        ${'a configurable trigger is enabled'} | ${[MERGE_REQUEST, GIT_PUSH]} | ${true}
        ${'only the unconfigurable one is'}    | ${[GIT_PUSH]}                | ${false}
        ${'no trigger is enabled'}             | ${[]}                        | ${false}
      `('is $expected when $description', ({ triggers, expected }) => {
        expect(classify({ triggers, triggerSettings: [] }).hasConfigurableTriggers).toBe(expected);
      });
    });

    describe('when every configurable trigger is enabled', () => {
      const triggers = [MERGE_REQUEST, DEFAULT_BRANCH, GIT_PUSH];

      it('returns a shared value with a row per trigger', () => {
        const { profileRows } = classify({
          triggers,
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: true }),
            buildSetting(DEFAULT_BRANCH, { historicScan: true }),
            buildSetting(GIT_PUSH, null),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: HISTORIC_SCAN,
            value: true,
            triggerValues: [
              { triggerType: MERGE_REQUEST, value: true },
              { triggerType: DEFAULT_BRANCH, value: true },
            ],
          },
        ]);
      });

      it('returns varies and a row per disagreeing trigger', () => {
        const { profileRows } = classify({
          triggers,
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: false }),
            buildSetting(DEFAULT_BRANCH, { historicScan: true }),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: HISTORIC_SCAN,
            varies: true,
            triggerValues: [
              { triggerType: MERGE_REQUEST, value: false },
              { triggerType: DEFAULT_BRANCH, value: true },
            ],
          },
        ]);
      });

      it('treats set on one and unset on the other as varying', () => {
        const { profileRows } = classify({
          triggers,
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: true }),
            buildSetting(DEFAULT_BRANCH, {}),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: HISTORIC_SCAN,
            varies: true,
            triggerValues: [{ triggerType: MERGE_REQUEST, value: true }],
          },
        ]);
      });
    });

    describe('when a configurable trigger is disabled', () => {
      it('ignores it and reports the enabled trigger value as the profile value', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, GIT_PUSH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: true }),
            buildSetting(GIT_PUSH, null),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: HISTORIC_SCAN,
            value: true,
            triggerValues: [{ triggerType: MERGE_REQUEST, value: true }],
          },
        ]);
      });

      it('returns trigger values for the enabled triggers', () => {
        const { profileRows } = classify({
          triggers: [DEFAULT_BRANCH, GIT_PUSH],
          triggerSettings: [
            buildSetting(DEFAULT_BRANCH, { historicScan: true }),
            buildSetting(GIT_PUSH, { historicScan: false }),
          ],
        });

        expect(profileRows[0].triggerValues).toEqual([
          { triggerType: DEFAULT_BRANCH, value: true },
        ]);
      });
    });

    describe('values it should leave out', () => {
      it('returns nothing when no field is set', () => {
        const { profileRows, hasConfigurableTriggers } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [buildSetting(MERGE_REQUEST, {}), buildSetting(DEFAULT_BRANCH, {})],
        });

        expect(profileRows).toEqual([]);
        expect(hasConfigurableTriggers).toBe(true);
      });

      it('ignores configuration on a trigger that cannot be configured', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH, GIT_PUSH],
          triggerSettings: [buildSetting(GIT_PUSH, { historicScan: true })],
        });

        expect(profileRows).toEqual([]);
      });

      it('returns nothing when the only enabled trigger cannot be configured', () => {
        const { profileRows, hasConfigurableTriggers } = classify({
          triggers: [GIT_PUSH],
          triggerSettings: [buildSetting(GIT_PUSH, null)],
        });

        expect(profileRows).toEqual([]);
        expect(hasConfigurableTriggers).toBe(false);
      });

      it('returns nothing when called with no arguments', () => {
        const { profileRows, hasConfigurableTriggers } = classifyConfigurationVariables();

        expect(profileRows).toEqual([]);
        expect(hasConfigurableTriggers).toBe(false);
      });
    });

    describe('what counts as unset', () => {
      it.each`
        description       | value
        ${'empty list'}   | ${[]}
        ${'empty string'} | ${''}
        ${'null'}         | ${null}
      `('ignores a field set to an $description', ({ value }) => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { logOptions: value }),
            buildSetting(DEFAULT_BRANCH, { logOptions: value }),
          ],
        });

        expect(profileRows).toEqual([]);
      });

      it('keeps a field set to false', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: false }),
            buildSetting(DEFAULT_BRANCH, { historicScan: false }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].setting).toBe(HISTORIC_SCAN);
        expect(profileRows[0].value).toBe(false);
      });

      it('keeps an enum field explicitly set to the empty-string Default option', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { imageSuffix: '' }),
            buildSetting(DEFAULT_BRANCH, { imageSuffix: '' }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].setting).toBe('imageSuffix');
        expect(profileRows[0].value).toBe('');
      });
    });

    describe('SAST configuration', () => {
      it('returns the settings a SAST profile shares across its triggers', () => {
        const sastSetting = (triggerType) => ({
          triggerType,
          configuration: {
            __typename: 'SastConfiguration',
            secureAnalyzersPrefix: null,
            imageSuffix: null,
            analyzerImageTag: null,
            excludedAnalyzers: ['bandit'],
            excludedPaths: null,
            advancedSastPartialScan: null,
            gitlabAdvSastIncrScan: null,
          },
        });

        const { profileRows } = classify({
          scanType: SCAN_PROFILE_TYPE_SAST,
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [sastSetting(MERGE_REQUEST), sastSetting(DEFAULT_BRANCH)],
        });

        expect(profileRows).toEqual([
          {
            setting: 'excludedAnalyzers',
            value: ['bandit'],
            triggerValues: [
              { triggerType: MERGE_REQUEST, value: ['bandit'] },
              { triggerType: DEFAULT_BRANCH, value: ['bandit'] },
            ],
          },
        ]);
      });
    });

    describe('dependency scanning configuration', () => {
      it('returns the settings shared across triggers', () => {
        const dependencyScanningSetting = (triggerType) => ({
          triggerType,
          configuration: {
            __typename: 'DependencyScanningConfiguration',
            secureAnalyzersPrefix: null,
            maxDepth: 3,
            excludedPaths: null,
          },
        });

        const { profileRows } = classify({
          scanType: 'DEPENDENCY_SCANNING',
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            dependencyScanningSetting(MERGE_REQUEST),
            dependencyScanningSetting(DEFAULT_BRANCH),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: 'maxDepth',
            value: 3,
            triggerValues: [
              { triggerType: MERGE_REQUEST, value: 3 },
              { triggerType: DEFAULT_BRANCH, value: 3 },
            ],
          },
        ]);
      });
    });

    describe('configuration of another type', () => {
      it('ignores a configuration that is not an analyzer configuration', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            {
              triggerType: MERGE_REQUEST,
              configuration: {
                __typename: 'AutoRemediationConfiguration',
                historicScan: true,
                excludedPaths: ['spec/'],
              },
            },
            buildSetting(DEFAULT_BRANCH, { historicScan: true }),
          ],
        });

        expect(profileRows).toEqual([
          {
            setting: HISTORIC_SCAN,
            varies: true,
            triggerValues: [{ triggerType: DEFAULT_BRANCH, value: true }],
          },
        ]);
      });
    });

    describe('rowsByTrigger', () => {
      it('returns every setting a trigger sets', () => {
        const { rowsByTrigger } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { historicScan: true, excludedPaths: ['spec/'] }),
            buildSetting(DEFAULT_BRANCH, { historicScan: true }),
          ],
        });

        expect(rowsByTrigger.get(MERGE_REQUEST)).toEqual([
          { setting: 'historicScan', value: true },
          { setting: 'excludedPaths', value: ['spec/'] },
        ]);
        expect(rowsByTrigger.get(DEFAULT_BRANCH)).toEqual([
          { setting: 'historicScan', value: true },
        ]);
      });
    });

    describe('comparing values', () => {
      it.each`
        first         | second
        ${['a, b']}   | ${['a', 'b']}
        ${['b', 'a']} | ${['a', 'b']}
        ${['a', 'b']} | ${['a', 'c']}
      `('treats $first and $second as varying', ({ first, second }) => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { excludedPaths: first }),
            buildSetting(DEFAULT_BRANCH, { excludedPaths: second }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].varies).toBe(true);
      });

      it('promotes an identical list to the profile value', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { excludedPaths: ['a', 'b'] }),
            buildSetting(DEFAULT_BRANCH, { excludedPaths: ['a', 'b'] }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].setting).toBe(EXCLUDED_PATHS);
        expect(profileRows[0].value).toEqual(['a', 'b']);
      });
    });

    describe('values', () => {
      it('passes secureAnalyzersPrefix through as stored', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { secureAnalyzersPrefix: 'my-registry' }),
            buildSetting(DEFAULT_BRANCH, { secureAnalyzersPrefix: 'my-registry' }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].value).toEqual('my-registry');
      });

      it('translates a GraphQL enum name (e.g. imageSuffix FIPS) to the backend value', () => {
        const { profileRows } = classify({
          triggers: [MERGE_REQUEST, DEFAULT_BRANCH],
          triggerSettings: [
            buildSetting(MERGE_REQUEST, { imageSuffix: 'FIPS' }),
            buildSetting(DEFAULT_BRANCH, { imageSuffix: 'FIPS' }),
          ],
        });

        expect(profileRows).toHaveLength(1);
        expect(profileRows[0].value).toEqual('-fips');
      });
    });
  });

  describe('buildEditableConfigurationRows', () => {
    const buildRows = ({ enabledTriggers, triggerConfigurations }) =>
      buildEditableConfigurationRows({
        scanType: SCAN_PROFILE_TYPE_SECRET_DETECTION,
        enabledTriggers,
        triggerConfigurations,
        variableDefinitions: mockSecretDetectionVariableDefinitions,
      });

    it('reports no configurable triggers when only the unconfigurable one is enabled', () => {
      const { configurableTriggers, rows } = buildRows({
        enabledTriggers: [GIT_PUSH],
        triggerConfigurations: {},
      });

      expect(configurableTriggers).toEqual([]);
      expect(rows).toEqual([]);
    });

    it('reports no configurable triggers when none are enabled', () => {
      const { configurableTriggers, rows } = buildRows({
        enabledTriggers: [],
        triggerConfigurations: {},
      });

      expect(configurableTriggers).toEqual([]);
      expect(rows).toEqual([]);
    });

    it('lists the configurable triggers, excluding the unconfigurable one', () => {
      const { configurableTriggers } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH, GIT_PUSH],
        triggerConfigurations: {},
      });

      expect(configurableTriggers).toEqual([MERGE_REQUEST, DEFAULT_BRANCH]);
    });

    it('returns no rows when nothing is configured yet', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {},
      });

      expect(rows).toEqual([]);
    });

    it('collapses a shared value across every enabled configurable trigger', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {
          [MERGE_REQUEST]: { [HISTORIC_SCAN]: true },
          [DEFAULT_BRANCH]: { [HISTORIC_SCAN]: true },
        },
      });

      expect(rows).toEqual([
        { setting: HISTORIC_SCAN, value: true, triggerValues: expect.any(Array) },
      ]);
    });

    it('marks a row as varying when triggers disagree', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {
          [MERGE_REQUEST]: { [HISTORIC_SCAN]: true },
          [DEFAULT_BRANCH]: { [HISTORIC_SCAN]: false },
        },
      });

      expect(rows[0].varies).toBe(true);
      expect(rows[0].triggerValues).toEqual([
        { triggerType: MERGE_REQUEST, value: true },
        { triggerType: DEFAULT_BRANCH, value: false },
      ]);
    });

    it('keeps an enum setting explicitly set to the empty-string Default option', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {
          [MERGE_REQUEST]: { imageSuffix: '' },
          [DEFAULT_BRANCH]: { imageSuffix: '' },
        },
      });

      expect(rows).toEqual([
        { setting: 'imageSuffix', value: '', triggerValues: expect.any(Array) },
      ]);
    });

    it('leaves out a setting once removed from every trigger', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {
          [MERGE_REQUEST]: {},
          [DEFAULT_BRANCH]: {},
        },
      });

      expect(rows).toEqual([]);
    });

    it('ignores configuration left on a trigger the user has since disabled', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST],
        triggerConfigurations: {
          [MERGE_REQUEST]: { [HISTORIC_SCAN]: true },
          [DEFAULT_BRANCH]: { [HISTORIC_SCAN]: true },
        },
      });

      expect(rows).toEqual([
        { setting: HISTORIC_SCAN, value: true, triggerValues: expect.any(Array) },
      ]);
      expect(rows[0].triggerValues).toEqual([{ triggerType: MERGE_REQUEST, value: true }]);
    });

    it('keeps a placeholder for a trigger whose value was removed, instead of dropping it from the row', () => {
      const { rows } = buildRows({
        enabledTriggers: [MERGE_REQUEST, DEFAULT_BRANCH],
        triggerConfigurations: {
          [MERGE_REQUEST]: { [HISTORIC_SCAN]: true },
          [DEFAULT_BRANCH]: {},
        },
      });

      expect(rows).toHaveLength(1);
      expect(rows[0].setting).toBe(HISTORIC_SCAN);
      expect(rows[0].varies).toBe(true);
      expect(rows[0].triggerValues).toEqual([
        { triggerType: MERGE_REQUEST, value: true },
        { triggerType: DEFAULT_BRANCH, value: null },
      ]);
    });
  });

  describe('textToStringList', () => {
    it('return each comma-separated item on one line', () => {
      expect(textToStringList('semgrep, test, this_is_broken!!')).toEqual([
        'semgrep',
        'test',
        'this_is_broken!!',
      ]);
    });

    it('return items separated by commas and newlines', () => {
      expect(textToStringList('semgrep, test\nspotbugs')).toEqual(['semgrep', 'test', 'spotbugs']);
    });

    it('remove stray spaces and empty items', () => {
      expect(textToStringList('  semgrep ,, \n\n test ,')).toEqual(['semgrep', 'test']);
    });
  });

  describe('displayConfigurationValue', () => {
    it('maps a boolean value to its Enabled/Disabled label', () => {
      const definition = { valueType: VALUE_TYPE_BOOLEAN };

      expect(displayConfigurationValue(definition, true)).toBe('Enabled');
      expect(displayConfigurationValue(definition, false)).toBe('Disabled');
    });

    it('maps an enum value to its option label, including the empty-string option', () => {
      const definition = {
        valueType: VALUE_TYPE_ENUM,
        options: [
          { value: '', text: 'Default' },
          { value: '-fips', text: 'FIPS' },
        ],
      };

      expect(displayConfigurationValue(definition, '')).toBe('Default');
      expect(displayConfigurationValue(definition, '-fips')).toBe('FIPS');
    });

    it('returns multi-select labels in option order', () => {
      const definition = {
        valueType: VALUE_TYPE_MULTI_SELECT,
        options: [
          { value: 'maven', text: 'Maven' },
          { value: 'python', text: 'Python' },
        ],
      };

      expect(displayConfigurationValue(definition, ['python', 'maven'])).toBe('Maven, Python');
    });

    it('returns unmatched multi-select values last', () => {
      const definition = {
        valueType: VALUE_TYPE_MULTI_SELECT,
        options: [{ value: 'maven', text: 'Maven' }],
      };

      expect(displayConfigurationValue(definition, ['sbt', 'maven'])).toBe('Maven, sbt');
    });

    it('returns a string list joined by commas', () => {
      const definition = { valueType: VALUE_TYPE_STRING_LIST };

      expect(displayConfigurationValue(definition, ['spec/', 'tmp/'])).toBe('spec/, tmp/');
    });

    it('falls back to the raw value for a value type with no label catalog', () => {
      const definition = { valueType: VALUE_TYPE_STRING };

      expect(displayConfigurationValue(definition, 'registry.example.com')).toBe(
        'registry.example.com',
      );
    });

    it('falls back to the raw value when no definition is found for the setting', () => {
      expect(displayConfigurationValue({}, 'spec/**')).toBe('spec/**');
    });
  });

  describe('isValidConfigurationValue', () => {
    const definition = { valueType: VALUE_TYPE_INTEGER, min: 5, max: 300 };

    it.each([
      ['30', true],
      [30, true],
      ['', true],
      [null, true],
      ['500', false],
      ['1.5', false],
      ['30.0', false],
      ['1e2', false],
      ['4', false],
    ])('returns whether %p is a valid apiTimeout', (value, expected) => {
      expect(isValidConfigurationValue(definition, value)).toBe(expected);
    });

    it('returns true for a value type other than number', () => {
      expect(isValidConfigurationValue({ valueType: VALUE_TYPE_STRING }, '1.5')).toBe(true);
    });

    it.each([
      ['-1', true],
      ['3', true],
      ['-2', false],
    ])('returns whether %p is a valid maxDepth, which has no max', (value, expected) => {
      expect(
        isValidConfigurationValue(mockDependencyScanningVariableDefinitions.maxDepth, value),
      ).toBe(expected);
    });
  });

  describe('numberInvalidFeedback', () => {
    it('returns the range given a max', () => {
      expect(numberInvalidFeedback('apiTimeout', { min: 5, max: 300 })).toBe(
        'apiTimeout must be a whole number from 5 to 300.',
      );
    });

    it('returns the lower bound given no max', () => {
      expect(numberInvalidFeedback('maxDepth', { min: -1 })).toBe(
        'maxDepth must be a whole number of -1 or more.',
      );
    });

    it('returns the lower bound given a null max', () => {
      expect(
        numberInvalidFeedback('maxDepth', mockDependencyScanningVariableDefinitions.maxDepth),
      ).toBe('maxDepth must be a whole number of -1 or more.');
    });
  });

  describe('multiSelectToggleText', () => {
    const definition = {
      options: [
        { value: 'maven', text: 'Maven' },
        { value: 'gradle', text: 'Gradle' },
        { value: 'python', text: 'Python' },
      ],
      placeholder: 'Select jobs to skip',
    };

    it('returns the selected labels in option order', () => {
      expect(multiSelectToggleText(definition, ['python', 'maven'])).toBe('Maven, Python');
    });

    it.each([[[]], [null]])('returns the placeholder for a %p selection', (value) => {
      expect(multiSelectToggleText(definition, value)).toBe('Select jobs to skip');
    });
  });
});

describe('triageCapabilityStatus', () => {
  it.each`
    coverage                                                          | label
    ${{ enabled: true, runMode: 'AUTO', flowStatus: 'AVAILABLE' }}    | ${'Automatic'}
    ${{ enabled: true, runMode: 'MANUAL', flowStatus: 'AVAILABLE' }}  | ${'On demand'}
    ${{ enabled: true, runMode: null, flowStatus: 'AVAILABLE' }}      | ${'Automatic'}
    ${{ enabled: true, runMode: 'UNKNOWN', flowStatus: 'AVAILABLE' }} | ${'Active'}
    ${{ enabled: false, flowStatus: 'AVAILABLE' }}                    | ${'Off'}
    ${{ enabled: false, flowStatus: 'FLOW_NOT_ENABLED' }}             | ${'Off for group'}
    ${{ enabled: false, flowStatus: 'FOUNDATIONAL_FLOWS_DISABLED' }}  | ${'Off for group'}
    ${{ enabled: false, flowStatus: 'FLOW_UNAVAILABLE' }}             | ${'Unavailable'}
    ${undefined}                                                      | ${'Off'}
  `('returns $label for $coverage', ({ coverage, label }) => {
    expect(triageCapabilityStatus(coverage, coverage?.runMode).label).toBe(label);
  });
});

describe('isOffForGroup', () => {
  it.each`
    flowStatus                       | expected
    ${'FLOW_NOT_ENABLED'}            | ${true}
    ${'FOUNDATIONAL_FLOWS_DISABLED'} | ${true}
    ${'FLOW_UNAVAILABLE'}            | ${false}
    ${'AVAILABLE'}                   | ${false}
    ${'NOT_APPLICABLE'}              | ${false}
  `('returns $expected for $flowStatus', ({ flowStatus, expected }) => {
    expect(isOffForGroup({ flowStatus })).toBe(expected);
  });

  it('returns false without coverage', () => {
    expect(isOffForGroup(undefined)).toBe(false);
  });
});

describe('selectionLabel', () => {
  it.each`
    projects | subgroups | label
    ${1}     | ${0}      | ${'1 project'}
    ${3}     | ${0}      | ${'3 projects'}
    ${0}     | ${1}      | ${'1 subgroup'}
    ${0}     | ${2}      | ${'2 subgroups'}
    ${2}     | ${1}      | ${'1 subgroup and 2 projects'}
    ${1}     | ${3}      | ${'3 subgroups and 1 project'}
  `(
    'returns "$label" for $projects projects and $subgroups subgroups',
    ({ projects, subgroups, label }) => {
      expect(selectionLabel(projects, subgroups)).toBe(label);
    },
  );
});

describe('buildTriageTriggers', () => {
  it('nests each configuration under its trigger member', () => {
    const triggers = ['SAST_FALSE_POSITIVE', 'SECRET_DETECTION_FALSE_POSITIVE'];
    const triggerSettings = [
      {
        triggerType: 'SAST_FALSE_POSITIVE',
        configuration: {
          __typename: 'SastFalsePositiveConfiguration',
          severityLevel: 'HIGH',
          runMode: 'AUTO',
          cweClasses: ['CWE-79'],
        },
      },
      {
        triggerType: 'SECRET_DETECTION_FALSE_POSITIVE',
        configuration: {
          __typename: 'SecretDetectionFalsePositiveConfiguration',
          severityLevel: 'LOW',
          runMode: 'MANUAL',
        },
      },
    ];

    expect(buildTriageTriggers(triggers, triggerSettings)).toEqual([
      {
        triggerType: 'SAST_FALSE_POSITIVE',
        configuration: {
          triageAndRemediation: {
            sastFalsePositive: { severityLevel: 'HIGH', runMode: 'AUTO', cweClasses: ['CWE-79'] },
          },
        },
      },
      {
        triggerType: 'SECRET_DETECTION_FALSE_POSITIVE',
        configuration: {
          triageAndRemediation: {
            secretDetectionFalsePositive: { severityLevel: 'LOW', runMode: 'MANUAL' },
          },
        },
      },
    ]);
  });

  it('wraps the dependency configuration in autoRemediation', () => {
    const configuration = {
      __typename: 'AutoRemediationConfiguration',
      enabled: true,
      severityLevel: 'CRITICAL',
      upgradePolicy: 'MINOR',
      openMergeRequestsLimit: 5,
      cooldown: 3,
    };

    expect(
      buildTriageTriggers(['SBOM_INGESTED'], [{ triggerType: 'SBOM_INGESTED', configuration }]),
    ).toEqual([
      {
        triggerType: 'SBOM_INGESTED',
        configuration: {
          triageAndRemediation: {
            sbomIngested: {
              autoRemediation: {
                enabled: true,
                severityLevel: 'CRITICAL',
                upgradePolicy: 'MINOR',
                openMergeRequestsLimit: 5,
                cooldown: 3,
              },
            },
          },
        },
      },
    ]);
  });

  it('omits null settings but keeps a null merge request limit on SAST resolution', () => {
    const sastResolution = {
      __typename: 'SastVulnerabilityResolutionConfiguration',
      severityLevel: 'MEDIUM',
      runMode: 'AUTO',
      cweClasses: null,
      openMergeRequestsLimit: null,
      falsePositiveConfidence: null,
    };
    const autoRemediation = {
      __typename: 'AutoRemediationConfiguration',
      severityLevel: 'HIGH',
      openMergeRequestsLimit: null,
      cooldown: null,
    };

    expect(
      buildTriageTriggers(
        ['SAST_VULNERABILITY_RESOLUTION', 'SBOM_INGESTED'],
        [
          { triggerType: 'SAST_VULNERABILITY_RESOLUTION', configuration: sastResolution },
          { triggerType: 'SBOM_INGESTED', configuration: autoRemediation },
        ],
      ),
    ).toEqual([
      {
        triggerType: 'SAST_VULNERABILITY_RESOLUTION',
        configuration: {
          triageAndRemediation: {
            sastVulnerabilityResolution: {
              severityLevel: 'MEDIUM',
              runMode: 'AUTO',
              openMergeRequestsLimit: null,
            },
          },
        },
      },
      {
        triggerType: 'SBOM_INGESTED',
        configuration: {
          triageAndRemediation: {
            sbomIngested: { autoRemediation: { severityLevel: 'HIGH' } },
          },
        },
      },
    ]);
  });

  it('sends a bare trigger when it has no setting or no known configuration', () => {
    expect(
      buildTriageTriggers(
        ['SAST_VULNERABILITY_RESOLUTION', 'GIT_PUSH_EVENT'],
        [{ triggerType: 'GIT_PUSH_EVENT', configuration: { foo: 'bar' } }],
      ),
    ).toEqual([
      { triggerType: 'SAST_VULNERABILITY_RESOLUTION' },
      { triggerType: 'GIT_PUSH_EVENT' },
    ]);
  });

  it('keeps the settings of the vulnerability enrichment trigger', () => {
    expect(
      buildTriageTriggers(
        ['VULNERABILITY_ENRICHMENT'],
        [
          {
            triggerType: 'VULNERABILITY_ENRICHMENT',
            configuration: {
              __typename: 'VulnerabilityEnrichmentConfiguration',
              severityLevel: 'HIGH',
              runMode: 'MANUAL',
            },
          },
        ],
      ),
    ).toEqual([
      {
        triggerType: 'VULNERABILITY_ENRICHMENT',
        configuration: {
          triageAndRemediation: {
            vulnerabilityEnrichment: { severityLevel: 'HIGH', runMode: 'MANUAL' },
          },
        },
      },
    ]);
  });
});

describe('triage settings', () => {
  const sbom = 'SBOM_INGESTED';
  const validDependency = {
    severityLevel: 'HIGH',
    upgradePolicy: 'MINOR',
    openMergeRequestsLimit: 30,
    cooldown: 7,
    runnerTags: ['docker', 'linux'],
    batchUpdates: true,
    maxUpdatesPerBatch: 10,
  };

  describe('triageDefaultConfiguration', () => {
    it('returns the dependency defaults for dependency scanning', () => {
      expect(triageDefaultConfiguration(sbom)).toMatchObject({
        upgradePolicy: 'MINOR',
        openMergeRequestsLimit: 30,
        batchUpdates: false,
        maxUpdatesPerBatch: 10,
      });
    });

    it('returns medium and automatic for the others', () => {
      expect(triageDefaultConfiguration('SAST_FALSE_POSITIVE')).toEqual({
        severityLevel: 'MEDIUM',
        runMode: 'AUTO',
      });
    });
  });

  describe('effectiveTriageConfiguration', () => {
    it('lets stored values win over the defaults', () => {
      expect(effectiveTriageConfiguration('SAST_FALSE_POSITIVE', { severityLevel: 'LOW' })).toEqual(
        { severityLevel: 'LOW', runMode: 'AUTO' },
      );
    });

    it('falls back to the default for a null value', () => {
      expect(
        effectiveTriageConfiguration('SAST_FALSE_POSITIVE', {
          severityLevel: null,
          runMode: 'MANUAL',
        }),
      ).toEqual({ severityLevel: 'MEDIUM', runMode: 'MANUAL' });
    });

    it('uses the defaults without stored settings', () => {
      expect(effectiveTriageConfiguration('SAST_FALSE_POSITIVE', null)).toEqual({
        severityLevel: 'MEDIUM',
        runMode: 'AUTO',
      });
    });
  });

  describe('triageSettingErrors', () => {
    it('finds no errors in valid dependency settings', () => {
      expect(triageSettingErrors(sbom, validDependency)).toEqual({});
    });

    it('finds no errors without stored settings', () => {
      expect(triageSettingErrors(sbom, null)).toEqual({});
    });

    it('finds no errors for the other capabilities', () => {
      expect(triageSettingErrors('SAST_FALSE_POSITIVE', { severityLevel: 'LOW' })).toEqual({});
    });

    it.each`
      key                         | value  | message
      ${'openMergeRequestsLimit'} | ${''}  | ${'Enter a whole number from 0 to 30.'}
      ${'openMergeRequestsLimit'} | ${31}  | ${'Enter a whole number from 0 to 30.'}
      ${'openMergeRequestsLimit'} | ${-1}  | ${'Enter a whole number from 0 to 30.'}
      ${'openMergeRequestsLimit'} | ${2.5} | ${'Enter a whole number from 0 to 30.'}
      ${'cooldown'}               | ${''}  | ${'Enter a whole number of days from 0 to 100.'}
      ${'cooldown'}               | ${101} | ${'Enter a whole number of days from 0 to 100.'}
    `('rejects $value for $key', ({ key, value, message }) => {
      expect(triageSettingErrors(sbom, { ...validDependency, [key]: value })).toEqual({
        [key]: message,
      });
    });

    it.each([0, 1, 30])('accepts %s as the open merge requests limit', (limit) => {
      expect(
        triageSettingErrors(sbom, { ...validDependency, openMergeRequestsLimit: limit }),
      ).toEqual({});
    });

    it('accepts 0 as the cooldown', () => {
      expect(triageSettingErrors(sbom, { ...validDependency, cooldown: 0 })).toEqual({});
    });

    describe('runner tags', () => {
      const withTags = (runnerTags) =>
        triageSettingErrors(sbom, { ...validDependency, runnerTags });

      it('accepts no tags', () => {
        expect(withTags([])).toEqual({});
      });

      it('accepts 20 tags', () => {
        expect(withTags(Array.from({ length: 20 }, (_, index) => `tag-${index}`))).toEqual({});
      });

      it('rejects more than 20 tags', () => {
        expect(withTags(Array.from({ length: 21 }, (_, index) => `tag-${index}`))).toEqual({
          runnerTags: 'Enter up to 20 tags.',
        });
      });

      it('rejects duplicate tags', () => {
        expect(withTags(['docker', 'docker'])).toEqual({
          runnerTags: 'Remove the duplicate tags.',
        });
      });

      it('rejects a tag longer than 255 characters', () => {
        expect(withTags(['a'.repeat(256)])).toEqual({
          runnerTags: "A tag can't be longer than 255 characters.",
        });
      });
    });
  });

  describe('hasTriageSettingErrors', () => {
    const settings = (configuration) => [{ triggerType: sbom, configuration }];

    it('is false when every setting is valid', () => {
      expect(hasTriageSettingErrors([sbom], settings(validDependency))).toBe(false);
    });

    it('is true when a setting of an enabled capability is invalid', () => {
      expect(hasTriageSettingErrors([sbom], settings({ ...validDependency, cooldown: 101 }))).toBe(
        true,
      );
    });

    it('ignores the settings of a capability that is off', () => {
      expect(
        hasTriageSettingErrors(
          ['SAST_FALSE_POSITIVE'],
          settings({ ...validDependency, cooldown: 101 }),
        ),
      ).toBe(false);
    });
  });
});
