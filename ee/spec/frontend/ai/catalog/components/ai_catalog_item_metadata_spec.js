import { GlBadge, GlIcon, GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import { createMockDirective, getBinding } from 'helpers/vue_mock_directive';
import AiCatalogItemMetadata from 'ee/ai/catalog/components/ai_catalog_item_metadata.vue';
import AiCatalogItemAuthor from 'ee/ai/catalog/components/ai_catalog_item_author.vue';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import {
  VERSION_LATEST,
  VERSION_PINNED,
  AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
  VISIBILITY_LEVEL_PRIVATE,
  VISIBILITY_LEVEL_PUBLIC,
  VISIBILITY_LEVEL_RESTRICTED,
} from 'ee/ai/catalog/constants';
import {
  mockAgent,
  mockAgentPinnedVersion,
  mockFlow,
  mockModifiedByUser,
  mockThirdPartyFlow,
} from '../mock_data';

describe('AiCatalogItemMetadata', () => {
  let wrapper;

  const GlIconStub = stubComponent(GlIcon);

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(AiCatalogItemMetadata, {
      propsData: {
        item: mockAgent,
        versionKey: VERSION_LATEST,
        ...props,
      },
      directives: {
        GlTooltip: createMockDirective('gl-tooltip'),
      },
      stubs: {
        GlIcon: GlIconStub,
      },
    });
  };

  const findGitLabMaintainedItem = () => wrapper.findByTestId('metadata-gitlab-maintained');
  const findTypeItem = () => wrapper.findByTestId('metadata-type');
  const findVersionItem = () => wrapper.findByTestId('metadata-version');
  const findVisibilityItem = () => wrapper.findByTestId('metadata-visibility');
  const findManagedByItem = () => wrapper.findByTestId('metadata-managed-by');
  const findSection = (key) => wrapper.findByTestId(`metadata-section-${key}`);

  describe('visibility field', () => {
    it('shows the visibility level as a badge with its icon and a description tooltip', () => {
      createComponent();

      const visibility = findVisibilityItem();
      const badge = visibility.findComponent(GlBadge);
      expect(visibility.text()).toBe('Public');
      expect(badge.props('icon')).toBe('earth');
      expect(getBinding(visibility.element, 'gl-tooltip').value).toBe(
        'Anyone can view and use the agent.',
      );
    });

    it.each`
      visibility                     | expectedLabel   | expectedIcon      | expectedVariant
      ${VISIBILITY_LEVEL_PUBLIC}     | ${'Public'}     | ${'earth'}        | ${'success'}
      ${VISIBILITY_LEVEL_RESTRICTED} | ${'Restricted'} | ${'organization'} | ${'info'}
      ${VISIBILITY_LEVEL_PRIVATE}    | ${'Private'}    | ${'lock'}         | ${'warning'}
    `(
      'renders a $expectedVariant badge when visibility is $visibility',
      ({ visibility, expectedLabel, expectedIcon, expectedVariant }) => {
        createComponent({ item: { ...mockAgent, visibility } });

        const badge = findVisibilityItem().findComponent(GlBadge);
        expect(badge.text()).toBe(expectedLabel);
        expect(badge.props('icon')).toBe(expectedIcon);
        expect(badge.props('variant')).toBe(expectedVariant);
      },
    );

    it('is keyboard focusable so the tooltip can be reached', () => {
      createComponent();

      expect(findVisibilityItem().attributes('tabindex')).toBe('0');
    });

    it('is not focusable when there is no description to show', () => {
      createComponent({ item: { ...mockAgent, visibility: 'UNKNOWN' } });

      expect(findVisibilityItem().attributes('tabindex')).toBeUndefined();
    });

    it('uses the flow description for a flow', () => {
      createComponent({ item: { ...mockFlow, visibility: VISIBILITY_LEVEL_PRIVATE } });

      const visibility = findVisibilityItem();
      expect(visibility.text()).toBe('Private');
      expect(getBinding(visibility.element, 'gl-tooltip').value).toContain('This flow');
    });

    it('uses the agent description for a third-party flow, which is shown as an external agent', () => {
      createComponent({ item: { ...mockThirdPartyFlow, visibility: VISIBILITY_LEVEL_PRIVATE } });

      const visibility = findVisibilityItem();
      expect(visibility.text()).toBe('Private');
      expect(getBinding(visibility.element, 'gl-tooltip').value).toContain('This agent');
    });

    it('uses the skill description for a skill', () => {
      createComponent({
        item: { ...mockAgent, itemType: 'SKILL', visibility: VISIBILITY_LEVEL_PRIVATE },
      });

      expect(getBinding(findVisibilityItem().element, 'gl-tooltip').value).toContain('This skill');
    });
  });

  describe('sections', () => {
    it('groups metadata under About, Version, and Source headings', () => {
      createComponent();

      expect(wrapper.findAllByRole('heading', { level: 2 }).wrappers.map((h) => h.text())).toEqual([
        'About',
        'Version',
        'Source',
      ]);
      expect(findSection('about').findByTestId('metadata-type').exists()).toBe(true);
      expect(findSection('source').findByTestId('metadata-managed-by').exists()).toBe(true);
    });

    it('hides Version when the item has no version name', () => {
      createComponent({
        item: {
          ...mockAgent,
          latestVersion: { ...mockAgent.latestVersion, humanVersionName: null },
        },
      });

      expect(findSection('version').exists()).toBe(false);
    });

    it('keeps Source without "Managed by" when the item has no manager', () => {
      createComponent({ item: { ...mockAgent, project: null } });

      expect(findSection('source').exists()).toBe(true);
      expect(findManagedByItem().exists()).toBe(false);
    });
  });

  describe('managed by field', () => {
    it('links to the managing project', () => {
      createComponent();

      const link = findManagedByItem().findComponent(GlLink);
      expect(link.attributes('href')).toBe(mockAgent.project.webPath);
      expect(link.text()).toBe(mockAgent.project.nameWithNamespace);
    });

    it('is not shown for a GitLab-maintained item', () => {
      createComponent({ item: { ...mockAgent, verificationLevel: 'GITLAB_MAINTAINED' } });

      expect(findManagedByItem().exists()).toBe(false);
    });
  });

  describe('user attribution', () => {
    const findAuthorIn = (testId) =>
      wrapper.findByTestId(testId).findComponent(AiCatalogItemAuthor);

    describe('on the first version', () => {
      beforeEach(() => {
        createComponent();
      });

      it('shows the version author as "Created by" in the Source section', () => {
        const author = findSection('source')
          .findByTestId('metadata-created-by')
          .findComponent(AiCatalogItemAuthor);
        expect(author.props()).toEqual({ item: mockAgent, version: mockAgent.latestVersion });
      });

      it('does not show "Updated" or "Updated by"', () => {
        expect(wrapper.findByTestId('metadata-updated-at').exists()).toBe(false);
        expect(wrapper.findByTestId('metadata-updated-by').exists()).toBe(false);
      });
    });

    it('treats a version saved a moment after the item as the first version', () => {
      createComponent({
        item: {
          ...mockAgent,
          createdAt: '2024-01-15T10:30:00Z',
          latestVersion: { ...mockAgent.latestVersion, createdAt: '2024-01-15T10:30:01Z' },
        },
      });

      expect(findAuthorIn('metadata-created-by').exists()).toBe(true);
      expect(wrapper.findByTestId('metadata-updated-at').exists()).toBe(false);
    });

    it('treats a missing version as the first version', () => {
      createComponent({ item: { ...mockAgent, latestVersion: null } });

      expect(wrapper.findByTestId('metadata-updated-at').exists()).toBe(false);
      expect(findAuthorIn('metadata-created-by').props('version')).toBe(null);
    });

    describe('on a later version', () => {
      const updatedAgent = {
        ...mockAgent,
        latestVersion: {
          ...mockAgent.latestVersion,
          createdAt: '2025-09-01T10:00:00Z',
          createdBy: mockModifiedByUser,
        },
      };

      beforeEach(() => {
        createComponent({ item: updatedAgent });
      });

      it('shows when the version was published as "Updated"', () => {
        const updatedAt = findSection('version').findByTestId('metadata-updated-at');
        expect(updatedAt.findComponent(TimeAgoTooltip).props('time')).toBe('2025-09-01T10:00:00Z');
      });

      it('shows the version author as "Updated by"', () => {
        const author = findSection('version')
          .findByTestId('metadata-updated-by')
          .findComponent(AiCatalogItemAuthor);
        expect(author.props('version')).toBe(updatedAgent.latestVersion);
      });

      it('does not show the version author as the creator in the Source section', () => {
        expect(wrapper.findByTestId('metadata-created-by').exists()).toBe(false);
      });
    });

    describe('on a pinned version', () => {
      const withPinnedVersion = (pinnedItemVersion) => ({
        ...mockAgent,
        configurationForProject: { pinnedItemVersion },
      });

      it('describes the pinned version rather than the latest one', () => {
        createComponent({
          item: withPinnedVersion(mockAgentPinnedVersion),
          versionKey: VERSION_PINNED,
        });

        expect(findVersionItem().text()).toBe(mockAgentPinnedVersion.humanVersionName);
        expect(
          wrapper.findByTestId('metadata-updated-at').findComponent(TimeAgoTooltip).props('time'),
        ).toBe(mockAgentPinnedVersion.createdAt);
        expect(findAuthorIn('metadata-updated-by').props('version')).toBe(mockAgentPinnedVersion);
      });

      it('shows "Created by" when the pinned version is the first version', () => {
        const firstVersion = { ...mockAgentPinnedVersion, createdAt: mockAgent.createdAt };
        createComponent({ item: withPinnedVersion(firstVersion), versionKey: VERSION_PINNED });

        expect(findAuthorIn('metadata-created-by').props('version')).toBe(firstVersion);
        expect(wrapper.findByTestId('metadata-updated-at').exists()).toBe(false);
      });
    });
  });

  describe('gitlab-maintained field', () => {
    describe('when item is a GitLab-maintained agent', () => {
      beforeEach(() => {
        createComponent({
          item: {
            ...mockAgent,
            verificationLevel: 'GITLAB_MAINTAINED',
          },
        });
      });

      it('shows GitLab as the manager', () => {
        const gitLabMaintained = findGitLabMaintainedItem();
        expect(gitLabMaintained.text()).toBe('GitLab');
        expect(gitLabMaintained.findComponent(GlIcon).props('name')).toBe('tanuki-verified');
      });
    });

    describe('when item is a GitLab-maintained flow', () => {
      beforeEach(() => {
        createComponent({
          item: {
            ...mockFlow,
            verificationLevel: 'GITLAB_MAINTAINED',
          },
        });
      });

      it('shows GitLab as the manager', () => {
        const gitLabMaintained = findGitLabMaintainedItem();
        expect(gitLabMaintained.text()).toBe('GitLab');
        expect(gitLabMaintained.findComponent(GlIcon).props('name')).toBe('tanuki-verified');
      });
    });

    describe('when item is a GitLab-maintained third-party flow', () => {
      beforeEach(() => {
        createComponent({
          item: {
            ...mockThirdPartyFlow,
            verificationLevel: 'GITLAB_MAINTAINED',
          },
        });
      });

      it('shows GitLab as the manager', () => {
        const gitLabMaintained = findGitLabMaintainedItem();
        expect(gitLabMaintained.text()).toBe('GitLab');
        expect(gitLabMaintained.findComponent(GlIcon).props('name')).toBe('tanuki-verified');
      });
    });

    it('does not display gitlab-maintained metadata when item is not GitLab-maintained', () => {
      createComponent({
        item: {
          ...mockAgent,
          verificationLevel: 'UNVERIFIED',
        },
      });

      expect(findGitLabMaintainedItem().exists()).toBe(false);
    });

    it('keys off verificationLevel, not foundational, when the two disagree', () => {
      createComponent({
        item: {
          ...mockAgent,
          foundational: true,
          verificationLevel: 'UNVERIFIED',
        },
      });

      expect(findGitLabMaintainedItem().exists()).toBe(false);
    });
  });

  describe('type field', () => {
    it.each`
      description             | item                                    | expectedText      | expectedIcon
      ${'custom agent'}       | ${mockAgent}                            | ${'Custom'}       | ${'agent-ai'}
      ${'custom flow'}        | ${mockFlow}                             | ${'Custom'}       | ${'pencil-square'}
      ${'foundational agent'} | ${{ ...mockAgent, foundational: true }} | ${'Foundational'} | ${'tanuki-verified'}
      ${'foundational flow'}  | ${{ ...mockFlow, foundational: true }}  | ${'Foundational'} | ${'tanuki-verified'}
      ${'external agent'}     | ${mockThirdPartyFlow}                   | ${'External'}     | ${'connected'}
    `('shows "$expectedText" for a $description', ({ item, expectedText, expectedIcon }) => {
      createComponent({ item });

      expect(findTypeItem().text()).toBe(expectedText);
      expect(findTypeItem().findComponent(GlIcon).props('name')).toBe(expectedIcon);
    });

    it('shows "External" for an external agent even when it is foundational', () => {
      createComponent({ item: { ...mockThirdPartyFlow, foundational: true } });

      expect(findTypeItem().text()).toBe('External');
    });

    it('explains External in a tooltip', () => {
      createComponent({ item: mockThirdPartyFlow });

      expect(getBinding(findTypeItem().element, 'gl-tooltip').value).toBe(
        'Connects to an AI model provider outside GitLab.',
      );
    });
  });

  describe('version field', () => {
    beforeEach(() => {
      createComponent();
    });

    it('shows the human-readable version in the Version section', () => {
      expect(findSection('version').findByTestId('metadata-version').text()).toBe('v1.0.0-draft');
    });

    it('should show the version tag for a foundational agent', () => {
      createComponent({
        item: {
          ...mockAgent,
          itemType: AI_CATALOG_TYPE_FOUNDATIONAL_AGENT,
          foundational: true,
          latestVersion: {
            ...mockAgent.latestVersion,
            humanVersionName: '^1.0.0',
            versionName: '^1.0.0',
          },
        },
      });

      const version = findVersionItem();
      expect(version.exists()).toBe(true);
      expect(version.text()).toContain('^1.0.0');
    });
  });

  describe('usage count field', () => {
    const findUsageCountItem = () => wrapper.findByTestId('metadata-usage-count');

    describe('when last30DayUsageCount is defined', () => {
      beforeEach(() => {
        createComponent({
          item: {
            ...mockAgent,
            last30DayUsageCount: 42,
          },
        });
      });

      it('describes the count in words', () => {
        expect(findUsageCountItem().text()).toBe('42 projects in the last 30 days');
      });
    });

    describe('when the item is a skill', () => {
      it('does not render the usage count metadata item', () => {
        createComponent({ item: { ...mockAgent, itemType: 'SKILL', last30DayUsageCount: 42 } });

        expect(findUsageCountItem().exists()).toBe(false);
      });
    });

    describe('when last30DayUsageCount is 0', () => {
      beforeEach(() => {
        createComponent();
      });

      it('renders the usage count metadata item displaying 0', () => {
        expect(findUsageCountItem().text()).toBe('0 projects in the last 30 days');
      });
    });

    describe('when last30DayUsageCount is undefined', () => {
      beforeEach(() => {
        createComponent({
          item: {
            ...mockAgent,
            last30DayUsageCount: undefined,
          },
        });
      });

      it('does not render the usage count metadata item', () => {
        expect(findUsageCountItem().exists()).toBe(false);
      });
    });
  });
});
