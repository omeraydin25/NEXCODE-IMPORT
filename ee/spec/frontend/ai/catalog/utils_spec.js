import {
  getByVersionKey,
  resolveVersion,
  getCancelRoute,
  getSubmitButtonText,
  isKnownPermissionError,
  isGitLabMaintainedItem,
  isFirstItemVersion,
  normalizeCustomOrFoundationalItem,
  transformFoundationalAgentToItem,
} from 'ee/ai/catalog/utils';
import {
  VERSION_LATEST,
  VERSION_PINNED,
  VERSION_PINNED_GROUP,
  VERSION_EFFECTIVE,
  VERIFICATION_LEVEL_GITLAB_MAINTAINED,
  AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
  VISIBILITY_LEVEL_PUBLIC,
} from 'ee/ai/catalog/constants';

describe('AI Catalog Utils', () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  /**
    Versioning utilities
   */

  const LATEST_VERSION = { id: '1', name: 'Latest' };
  const PINNED_PROJECT_VERSION = { id: '2', name: 'Project pinned' };
  const PINNED_GROUP_VERSION = { id: '3', name: 'Group pinned' };

  describe('getByVersionKey', () => {
    describe('handles dot notation correctly', () => {
      it.each`
        description                    | obj                                                                           | keys                                           | expected
        ${'single-level key'}          | ${{ latestVersion: LATEST_VERSION }}                                          | ${'latestVersion'}                             | ${LATEST_VERSION}
        ${'nested key (dot notation)'} | ${{ configurationForProject: { pinnedItemVersion: PINNED_PROJECT_VERSION } }} | ${'configurationForProject.pinnedItemVersion'} | ${PINNED_PROJECT_VERSION}
        ${'arbitrarily deep keys'}     | ${{ level1: { level2: { level3: { value: 'deep value' } } } }}                | ${'level1.level2.level3.value'}                | ${'deep value'}
      `('returns the value at $description', ({ obj, keys, expected }) => {
        expect(getByVersionKey(obj, keys)).toEqual(expected);
      });
    });

    describe('handles falsy key values correctly', () => {
      it.each`
        description                         | obj                                                                | keys
        ${'key does not exist'}             | ${{ latestVersion: { id: '1' } }}                                  | ${'nonexistent'}
        ${'nested key path does not exist'} | ${{ configurationForProject: { pinnedItemVersion: { id: '2' } } }} | ${'configurationForProject.nonexistent.value'}
        ${'intermediate key is null'}       | ${{ configurationForProject: null }}                               | ${'configurationForProject.pinnedItemVersion'}
        ${'key is empty string'}            | ${{ latestVersion: { id: '1' } }}                                  | ${''}
        ${'key is null'}                    | ${{ latestVersion: { id: '1' } }}                                  | ${null}
        ${'key is undefined'}               | ${{ latestVersion: { id: '1' } }}                                  | ${undefined}
      `('returns undefined when $description', ({ obj, keys }) => {
        const result = getByVersionKey(obj, keys);
        expect(result).toBeUndefined();
      });
    });

    describe('returns correct version based on configuration presence', () => {
      const obj = {
        latestVersion: LATEST_VERSION,
        configurationForProject: {
          pinnedItemVersion: PINNED_PROJECT_VERSION,
        },
        configurationForGroup: {
          pinnedItemVersion: PINNED_GROUP_VERSION,
        },
      };

      it.each`
        versionKey              | expectedResult
        ${VERSION_PINNED}       | ${PINNED_PROJECT_VERSION}
        ${VERSION_PINNED_GROUP} | ${PINNED_GROUP_VERSION}
        ${VERSION_LATEST}       | ${LATEST_VERSION}
      `(
        'returns the correct value for $versionKey constant key',
        ({ versionKey, expectedResult }) => {
          const result = getByVersionKey(obj, versionKey);

          expect(result).toEqual(expectedResult);
        },
      );
    });
  });

  describe('getCancelRoute', () => {
    const SHOW_ROUTE = 'show-route';
    const INDEX_ROUTE = 'index-route';

    it('returns show route with id when routeParams.id is present', () => {
      expect(getCancelRoute({ id: '42' }, SHOW_ROUTE, INDEX_ROUTE)).toEqual({
        name: SHOW_ROUTE,
        params: { id: '42' },
      });
    });

    it('returns index route when routeParams.id is absent', () => {
      expect(getCancelRoute({}, SHOW_ROUTE, INDEX_ROUTE)).toEqual({ name: INDEX_ROUTE });
    });
  });

  describe('getSubmitButtonText', () => {
    it('returns "Save changes" in edit mode', () => {
      expect(getSubmitButtonText(true, 'Create thing')).toBe('Save changes');
    });

    it('returns the createLabel in create mode', () => {
      expect(getSubmitButtonText(false, 'Create thing')).toBe('Create thing');
    });
  });

  describe('isKnownPermissionError', () => {
    it('returns false for null/undefined', () => {
      expect(isKnownPermissionError(null)).toBe(false);
      expect(isKnownPermissionError(undefined)).toBe(false);
    });

    it('returns false for a generic error', () => {
      expect(isKnownPermissionError(new Error('something went wrong'))).toBe(false);
    });

    it('returns true when the error message matches a known permission error string', () => {
      expect(
        isKnownPermissionError(new Error("You don't have permission to access this workflow.")),
      ).toBe(true);
    });

    it('returns true when the error message contains a known permission error string', () => {
      expect(
        isKnownPermissionError(
          new Error(
            "The resource that you are attempting to access does not exist or you don't have permission to perform this action",
          ),
        ),
      ).toBe(true);
    });

    it('returns true when graphQLErrors contains a NO_RESOURCE_PERMISSIONS code', () => {
      const apolloError = Object.assign(new Error('GraphQL error'), {
        graphQLErrors: [{ extensions: { code: 'NO_RESOURCE_PERMISSIONS' } }],
      });

      expect(isKnownPermissionError(apolloError)).toBe(true);
    });

    it('returns false when graphQLErrors contains an unrelated code', () => {
      const apolloError = Object.assign(new Error('GraphQL error'), {
        graphQLErrors: [{ extensions: { code: 'SOME_OTHER_CODE' } }],
      });

      expect(isKnownPermissionError(apolloError)).toBe(false);
    });
  });

  describe('resolveVersion', () => {
    describe('handles when isGlobalNamespace is true correctly', () => {
      it('returns the latestVersion', () => {
        const mockItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: { pinnedItemVersion: PINNED_PROJECT_VERSION },
          configurationForGroup: { pinnedItemVersion: PINNED_GROUP_VERSION },
        };
        const result = resolveVersion(mockItem, { isGlobalNamespace: true });
        expect(result).toEqual({ ...LATEST_VERSION, key: VERSION_LATEST });
      });
    });

    describe('when isGroupNamespace is true (group namespace)', () => {
      const PINNED_PROJECT_CONFIG = { pinnedItemVersion: PINNED_PROJECT_VERSION };
      const PINNED_GROUP_CONFIG = { pinnedItemVersion: PINNED_GROUP_VERSION };

      // Note that here we assert against the actual runtime constants, since these are what are returned by the resolveVersion function
      it('uses pinned project version when both project and group are pinned', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: PINNED_PROJECT_CONFIG,
          configurationForGroup: PINNED_GROUP_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: true,
        });
        expect(result).toEqual({ ...PINNED_PROJECT_VERSION, key: VERSION_PINNED });
      });

      it('uses pinned project version when only project is pinned', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: PINNED_PROJECT_CONFIG,
          configurationForGroup: undefined,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: true,
        });
        expect(result).toEqual({ ...PINNED_PROJECT_VERSION, key: VERSION_PINNED });
      });

      it('uses pinned group version when only group is pinned', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: undefined,
          configurationForGroup: PINNED_GROUP_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: true,
        });
        expect(result).toEqual({ ...PINNED_GROUP_VERSION, key: VERSION_PINNED_GROUP });
      });

      it('falls back to latest version when neither is pinned', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: undefined,
          configurationForGroup: undefined,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: true,
        });
        expect(result).toEqual({ ...LATEST_VERSION, key: VERSION_LATEST });
      });
    });

    describe('when isGroupNamespace is false (project namespace)', () => {
      const PINNED_PROJECT_CONFIG = { pinnedItemVersion: PINNED_PROJECT_VERSION };
      const PINNED_GROUP_CONFIG = { pinnedItemVersion: PINNED_GROUP_VERSION };

      it('returns VERSION_PINNED when the project config is present', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: PINNED_PROJECT_CONFIG,
          configurationForGroup: PINNED_GROUP_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: false,
        });
        expect(result).toEqual({ ...PINNED_PROJECT_VERSION, key: VERSION_PINNED });
      });

      it('returns VERSION_LATEST and ignores the group anchor when disabled', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: undefined,
          configurationForGroup: PINNED_GROUP_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: false,
        });
        expect(result).toEqual({ ...LATEST_VERSION, key: VERSION_LATEST });
      });

      it('returns VERSION_LATEST when no configs are present', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          configurationForProject: undefined,
          configurationForGroup: undefined,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: false,
        });
        expect(result).toEqual({ ...LATEST_VERSION, key: VERSION_LATEST });
      });

      it('returns VERSION_EFFECTIVE when there is no project config and an effective version', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          effectiveVersion: PINNED_GROUP_VERSION,
          configurationForProject: undefined,
          configurationForGroup: PINNED_GROUP_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: false,
        });
        expect(result).toEqual({ ...PINNED_GROUP_VERSION, key: VERSION_EFFECTIVE });
      });

      it('returns VERSION_PINNED over the effective version when the project config is present', () => {
        const testItem = {
          latestVersion: LATEST_VERSION,
          effectiveVersion: PINNED_GROUP_VERSION,
          configurationForProject: PINNED_PROJECT_CONFIG,
        };
        const result = resolveVersion(testItem, {
          isGlobalNamespace: false,
          isGroupNamespace: false,
        });
        expect(result).toEqual({ ...PINNED_PROJECT_VERSION, key: VERSION_PINNED });
      });
    });

    it.each`
      scope                | options
      ${'global'}          | ${{ isGlobalNamespace: true }}
      ${'group namespace'} | ${{ isGlobalNamespace: false, isGroupNamespace: true }}
    `('ignores the effective version in the $scope', ({ options }) => {
      const testItem = { latestVersion: LATEST_VERSION, effectiveVersion: PINNED_GROUP_VERSION };

      expect(resolveVersion(testItem, options)).toEqual({ ...LATEST_VERSION, key: VERSION_LATEST });
    });
  });

  describe('isGitLabMaintainedItem', () => {
    it('returns true when verificationLevel is GitLab-maintained', () => {
      expect(
        isGitLabMaintainedItem({
          verificationLevel: VERIFICATION_LEVEL_GITLAB_MAINTAINED,
        }),
      ).toBe(true);
    });

    it('returns false when verificationLevel is unverified', () => {
      expect(isGitLabMaintainedItem({ verificationLevel: 'UNVERIFIED' })).toBe(false);
    });

    it('returns false when item is null or undefined', () => {
      expect(isGitLabMaintainedItem(null)).toBe(false);
      expect(isGitLabMaintainedItem(undefined)).toBe(false);
    });
  });

  describe('isFirstItemVersion', () => {
    const item = { createdAt: '2026-04-01T12:00:00Z' };

    it.each`
      description                                  | version                                  | expected
      ${'is created with the item'}                | ${{ createdAt: '2026-04-01T12:00:00Z' }} | ${true}
      ${'is saved in the next second'}             | ${{ createdAt: '2026-04-01T12:00:01Z' }} | ${true}
      ${'is created later'}                        | ${{ createdAt: '2026-04-04T12:00:00Z' }} | ${false}
      ${'is missing'}                              | ${undefined}                             | ${true}
      ${'has no timestamp while the item has one'} | ${{ createdAt: undefined }}              | ${false}
    `('returns $expected when the version $description', ({ version, expected }) => {
      expect(isFirstItemVersion(item, version)).toBe(expected);
    });

    it('returns true when neither has a timestamp', () => {
      expect(isFirstItemVersion({}, {})).toBe(true);
    });
  });

  describe('normalizeCustomOrFoundationalItem', () => {
    it('returns the node unchanged when it is not a foundational chat agent', () => {
      const node = {
        __typename: 'AiCatalogItem',
        itemType: 'AGENT',
        id: 'gid://gitlab/Ai::Catalog::Item/1',
      };

      expect(normalizeCustomOrFoundationalItem(node)).toBe(node);
    });

    it('normalizes a foundational chat agent node into a list item shape', () => {
      const node = {
        __typename: 'AiFoundationalChatAgent',
        itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
        id: 'gid://gitlab/Ai::FoundationalChatAgent/security_analyst_agent-v1',
        reference: 'security_analyst_agent',
        name: 'Security Analyst',
        description: 'Automate security workflows',
      };

      expect(normalizeCustomOrFoundationalItem(node)).toMatchObject({
        ...node,
        itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
        foundational: true,
        visibility: VISIBILITY_LEVEL_PUBLIC,
        verificationLevel: VERIFICATION_LEVEL_GITLAB_MAINTAINED,
        starCount: 0,
        starred: false,
        last30DayUsageCount: 0,
      });
    });
  });

  describe('transformFoundationalAgentToItem', () => {
    const foundationalAgent = {
      id: 'gid://gitlab/Ai::FoundationalChatAgent/security_analyst_agent-v1',
      reference: 'security_analyst_agent',
      name: 'Security Analyst',
      description: 'Automate security workflows',
      version: 'v1',
      systemPrompt: 'You are the GitLab Security Analyst Agent',
      tools: [{ id: 'tool-1', name: 'search', title: 'Search' }],
      flowConfig: { flowVersion: '^1.0.0' },
    };

    it('maps the base item fields onto a catalog-item shape', () => {
      expect(transformFoundationalAgentToItem(foundationalAgent)).toMatchObject({
        ...foundationalAgent,
        itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
        foundational: true,
        visibility: VISIBILITY_LEVEL_PUBLIC,
        verificationLevel: VERIFICATION_LEVEL_GITLAB_MAINTAINED,
        foundationalAgentReference: foundationalAgent.reference,
      });
    });

    it('derives the version from flowConfig.flowVersion', () => {
      const { latestVersion } = transformFoundationalAgentToItem(foundationalAgent);

      expect(latestVersion).toMatchObject({
        humanVersionName: '^1.0.0',
        versionName: '^1.0.0',
        systemPrompt: foundationalAgent.systemPrompt,
        tools: { nodes: foundationalAgent.tools },
        mcpServers: { nodes: [] },
      });
    });

    it('leaves the version undefined when flowConfig is absent', () => {
      const { latestVersion } = transformFoundationalAgentToItem({
        ...foundationalAgent,
        flowConfig: null,
      });

      expect(latestVersion.humanVersionName).toBeUndefined();
      expect(latestVersion.versionName).toBeUndefined();
    });
  });
});
