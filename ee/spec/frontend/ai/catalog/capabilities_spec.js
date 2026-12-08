import {
  getAiCatalogItemOwningProjectId,
  getAiCatalogItemOwningProjectName,
  isAiCatalogItemEnabledInGroup,
  isAiCatalogItemInheritedInGroup,
  isAiCatalogItemEnabledInProject,
  isAiCatalogItemEnabledInManagedByProject,
  isAiCatalogItemEnabled,
  isAiCatalogItemOutsideOwningProject,
  showEnableFromGlobalAction,
} from 'ee/ai/catalog/capabilities';
import {
  AI_CATALOG_TYPE_AGENT,
  AI_CATALOG_TYPE_FLOW,
  AI_CATALOG_TYPE_THIRD_PARTY_FLOW,
  VISIBILITY_LEVEL_PRIVATE,
  VISIBILITY_LEVEL_RESTRICTED,
  VISIBILITY_LEVEL_PUBLIC,
} from 'ee/ai/catalog/constants';

describe('AI Catalog Capabilities', () => {
  describe('isAiCatalogItemInheritedInGroup', () => {
    it.each`
      consumer                           | expected
      ${{ consumerKind: 'INHERITANCE' }} | ${true}
      ${{ consumerKind: 'DIRECT' }}      | ${false}
      ${{}}                              | ${false}
      ${null}                            | ${false}
    `('returns $expected for $consumer', ({ consumer, expected }) => {
      expect(isAiCatalogItemInheritedInGroup(consumer)).toBe(expected);
    });
  });

  describe('isAiCatalogItemEnabledInGroup', () => {
    it('returns true when configurationForGroup.enabled is true', () => {
      expect(isAiCatalogItemEnabledInGroup({ configurationForGroup: { enabled: true } })).toBe(
        true,
      );
    });

    it('returns false when configurationForGroup.enabled is false', () => {
      expect(isAiCatalogItemEnabledInGroup({ configurationForGroup: { enabled: false } })).toBe(
        false,
      );
    });

    it('returns false when configurationForGroup is missing', () => {
      expect(isAiCatalogItemEnabledInGroup({})).toBe(false);
    });

    it('returns false when item is null or undefined', () => {
      expect(isAiCatalogItemEnabledInGroup(null)).toBe(false);
      expect(isAiCatalogItemEnabledInGroup(undefined)).toBe(false);
    });
  });

  describe('isAiCatalogItemEnabledInProject', () => {
    it('returns true when configurationForProject.enabled is true', () => {
      expect(isAiCatalogItemEnabledInProject({ configurationForProject: { enabled: true } })).toBe(
        true,
      );
    });

    it('returns false when configurationForProject.enabled is false', () => {
      expect(isAiCatalogItemEnabledInProject({ configurationForProject: { enabled: false } })).toBe(
        false,
      );
    });

    it('returns false when configurationForProject is missing', () => {
      expect(isAiCatalogItemEnabledInProject({})).toBe(false);
    });

    it('returns false when item is null or undefined', () => {
      expect(isAiCatalogItemEnabledInProject(null)).toBe(false);
      expect(isAiCatalogItemEnabledInProject(undefined)).toBe(false);
    });
  });

  describe('isAiCatalogItemEnabledInManagedByProject', () => {
    it('returns true when isEnabledInManagedByProject is true', () => {
      expect(isAiCatalogItemEnabledInManagedByProject({ isEnabledInManagedByProject: true })).toBe(
        true,
      );
    });

    it('returns false when isEnabledInManagedByProject is false', () => {
      expect(isAiCatalogItemEnabledInManagedByProject({ isEnabledInManagedByProject: false })).toBe(
        false,
      );
    });

    it('returns false when isEnabledInManagedByProject is missing', () => {
      expect(isAiCatalogItemEnabledInManagedByProject({})).toBe(false);
    });

    it('returns false when item is null or undefined', () => {
      expect(isAiCatalogItemEnabledInManagedByProject(null)).toBe(false);
      expect(isAiCatalogItemEnabledInManagedByProject(undefined)).toBe(false);
    });
  });

  describe('isAiCatalogItemEnabled', () => {
    const publicItem = {
      visibility: VISIBILITY_LEVEL_PUBLIC,
      configurationForProject: { enabled: true },
      configurationForGroup: { enabled: false },
    };

    describe('for a public item', () => {
      it('reads configurationForProject when isProjectNamespace is true', () => {
        expect(isAiCatalogItemEnabled(publicItem, { isProjectNamespace: true })).toBe(true);
      });

      it('reads configurationForGroup when isProjectNamespace is false', () => {
        expect(isAiCatalogItemEnabled(publicItem, { isProjectNamespace: false })).toBe(false);
      });

      it('defaults to group namespace when isProjectNamespace is not provided', () => {
        expect(isAiCatalogItemEnabled(publicItem)).toBe(false);
      });
    });

    describe('for a private item', () => {
      // Outside a project namespace (Explore, group) a private item counts as
      // enabled only when it is enabled in its managing project (#599660).
      // Inside a project namespace see the group below (#624376).
      it.each`
        isEnabledInManagedByProject | isProjectNamespace | expected
        ${true}                     | ${false}           | ${true}
        ${false}                    | ${false}           | ${false}
        ${undefined}                | ${false}           | ${false}
      `(
        'returns $expected when isEnabledInManagedByProject=$isEnabledInManagedByProject and isProjectNamespace=$isProjectNamespace',
        ({ isEnabledInManagedByProject, isProjectNamespace, expected }) => {
          const item = {
            visibility: VISIBILITY_LEVEL_PRIVATE,
            isEnabledInManagedByProject,
            // legacy fields should be ignored for private items
            configurationForProject: { enabled: false },
            configurationForGroup: { enabled: false },
          };

          expect(isAiCatalogItemEnabled(item, { isProjectNamespace })).toBe(expected);
        },
      );

      it('ignores configurationForProject for private items', () => {
        // Outside a project namespace, private items are always evaluated
        // against the owning project via isEnabledInManagedByProject.
        const item = {
          visibility: VISIBILITY_LEVEL_PRIVATE,
          isEnabledInManagedByProject: false,
          configurationForProject: { enabled: true },
        };

        expect(isAiCatalogItemEnabled(item, { isProjectNamespace: false })).toBe(false);
      });

      // In a project namespace, configurationForProject is queried for the
      // project being viewed, so it alone answers "enabled here". The managing
      // project's state must not leak into another project's page.
      describe('in a project namespace', () => {
        it.each`
          isEnabledInManagedByProject | configurationForProject | expected
          ${true}                     | ${{ enabled: false }}   | ${false}
          ${true}                     | ${null}                 | ${false}
          ${true}                     | ${{ enabled: true }}    | ${true}
          ${false}                    | ${{ enabled: true }}    | ${true}
          ${false}                    | ${{ enabled: false }}   | ${false}
        `(
          'returns $expected when configurationForProject=$configurationForProject and isEnabledInManagedByProject=$isEnabledInManagedByProject',
          ({ isEnabledInManagedByProject, configurationForProject, expected }) => {
            const item = {
              visibility: VISIBILITY_LEVEL_PRIVATE,
              isEnabledInManagedByProject,
              configurationForProject,
              configurationForGroup: { enabled: true },
            };

            expect(isAiCatalogItemEnabled(item, { isProjectNamespace: true })).toBe(expected);
          },
        );

        it('does not report the managing project state when viewed from another project', () => {
          const item = {
            visibility: VISIBILITY_LEVEL_PRIVATE,
            isEnabledInManagedByProject: true,
            configurationForProject: null,
          };

          expect(isAiCatalogItemEnabled(item, { isProjectNamespace: true })).toBe(false);
        });
      });
    });

    describe('for a restricted item', () => {
      const restrictedItem = {
        visibility: VISIBILITY_LEVEL_RESTRICTED,
        isEnabledInManagedByProject: true,
        configurationForProject: { enabled: false },
        configurationForGroup: { enabled: true },
      };

      it('reads configurationForProject (not isEnabledInManagedByProject) when in project namespace', () => {
        expect(isAiCatalogItemEnabled(restrictedItem, { isProjectNamespace: true })).toBe(false);
      });

      it('reads configurationForGroup when not in project namespace', () => {
        expect(isAiCatalogItemEnabled(restrictedItem, { isProjectNamespace: false })).toBe(true);
      });
    });

    it('returns false when item is null or undefined', () => {
      expect(isAiCatalogItemEnabled(null)).toBe(false);
      expect(isAiCatalogItemEnabled(undefined)).toBe(false);
    });

    it('returns false when configuration is missing on a public item', () => {
      expect(
        isAiCatalogItemEnabled(
          { visibility: VISIBILITY_LEVEL_PUBLIC },
          { isProjectNamespace: true },
        ),
      ).toBe(false);
      expect(
        isAiCatalogItemEnabled(
          { visibility: VISIBILITY_LEVEL_PUBLIC },
          { isProjectNamespace: false },
        ),
      ).toBe(false);
    });
  });

  describe('showEnableFromGlobalAction', () => {
    it('returns true when isGlobalNamespace and item is not foundational', () => {
      expect(
        showEnableFromGlobalAction(
          { foundational: false, itemType: AI_CATALOG_TYPE_AGENT },
          { isGlobalNamespace: true },
        ),
      ).toBe(true);
    });

    it('returns false when not in global namespace', () => {
      expect(
        showEnableFromGlobalAction(
          { foundational: false, itemType: AI_CATALOG_TYPE_AGENT },
          { isGlobalNamespace: false },
        ),
      ).toBe(false);
    });

    it('returns false when item is foundational and not a third-party flow', () => {
      expect(
        showEnableFromGlobalAction(
          { foundational: true, itemType: AI_CATALOG_TYPE_FLOW },
          { isGlobalNamespace: true },
        ),
      ).toBe(false);
    });

    it('returns true when item is foundational but is a third-party flow', () => {
      expect(
        showEnableFromGlobalAction(
          { foundational: true, itemType: AI_CATALOG_TYPE_THIRD_PARTY_FLOW },
          { isGlobalNamespace: true },
        ),
      ).toBe(true);
    });
  });

  describe('getAiCatalogItemOwningProjectId', () => {
    it('extracts the numeric project id from a GraphQL global id', () => {
      expect(getAiCatalogItemOwningProjectId({ project: { id: 'gid://gitlab/Project/42' } })).toBe(
        42,
      );
    });

    it('returns null when the item has no project', () => {
      expect(getAiCatalogItemOwningProjectId({})).toBeNull();
      expect(getAiCatalogItemOwningProjectId(null)).toBeNull();
    });

    it('returns null when the project has no id', () => {
      expect(getAiCatalogItemOwningProjectId({ project: { id: null } })).toBeNull();
    });
  });

  describe('getAiCatalogItemOwningProjectName', () => {
    it('returns the project nameWithNamespace', () => {
      expect(
        getAiCatalogItemOwningProjectName({
          project: { nameWithNamespace: 'Group 1 / Project 1' },
        }),
      ).toBe('Group 1 / Project 1');
    });

    it('returns null when the field is missing', () => {
      expect(getAiCatalogItemOwningProjectName({})).toBeNull();
      expect(getAiCatalogItemOwningProjectName(null)).toBeNull();
    });
  });

  describe('isAiCatalogItemOutsideOwningProject', () => {
    const privateItem = {
      visibility: VISIBILITY_LEVEL_PRIVATE,
      project: { id: 'gid://gitlab/Project/42', nameWithNamespace: 'Group 1 / Project 1' },
    };

    it('returns false for public items regardless of namespace', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(
          { ...privateItem, visibility: VISIBILITY_LEVEL_PUBLIC },
          { isProjectNamespace: true, projectId: '99' },
        ),
      ).toBe(false);
    });

    it('returns false when the item has no owning project id (fail open)', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(
          { visibility: VISIBILITY_LEVEL_PRIVATE, project: { id: null } },
          { isProjectNamespace: true, projectId: '99' },
        ),
      ).toBe(false);
    });

    it('returns false for a private item viewed from Explore (not a project namespace)', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(privateItem, {
          isProjectNamespace: false,
          projectId: null,
        }),
      ).toBe(false);
    });

    it('returns false for a private item viewed from a group namespace', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(privateItem, {
          isProjectNamespace: false,
          projectId: null,
        }),
      ).toBe(false);
    });

    it('returns true for a private item viewed from a different project', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(privateItem, {
          isProjectNamespace: true,
          projectId: '99',
        }),
      ).toBe(true);
    });

    it('returns false for a private item viewed from its owning project', () => {
      expect(
        isAiCatalogItemOutsideOwningProject(privateItem, {
          isProjectNamespace: true,
          projectId: '42',
        }),
      ).toBe(false);
    });

    describe('for a restricted item', () => {
      const restrictedItem = {
        visibility: VISIBILITY_LEVEL_RESTRICTED,
        project: { id: 'gid://gitlab/Project/42', nameWithNamespace: 'Group 1 / Project 1' },
      };

      it('returns false even when viewed from a different project', () => {
        expect(
          isAiCatalogItemOutsideOwningProject(restrictedItem, {
            isProjectNamespace: true,
            projectId: '99',
          }),
        ).toBe(false);
      });

      it('returns false when viewed from the owning project', () => {
        expect(
          isAiCatalogItemOutsideOwningProject(restrictedItem, {
            isProjectNamespace: true,
            projectId: '42',
          }),
        ).toBe(false);
      });
    });
  });
});
