import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlCard, GlIcon, GlLink, GlLoadingIcon, GlSprintf, GlTruncateText } from '@gitlab/ui';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import AiCatalogSkillDetails from 'ee/ai/catalog/components/ai_catalog_skill_details.vue';
import aiCatalogSkillContentQuery from 'ee/ai/catalog/graphql/queries/ai_catalog_skill_content.query.graphql';
import { VERSION_LATEST } from 'ee/ai/catalog/constants';

jest.mock('~/sentry/sentry_browser_wrapper');

Vue.use(VueApollo);

const COMMIT_SHA = 'de3c0b3b94a9760fcc65bbce592a200893d7a786';

const mockItem = {
  id: 'gid://gitlab/Ai::Catalog::Item/176',
  itemType: 'SKILL',
  directory: 'skills/security-review',
  project: {
    id: 'gid://gitlab/Project/1',
    fullPath: 'gitlab-duo/test',
    webPath: '/gitlab-duo/test',
  },
  latestVersion: {
    id: 'gid://gitlab/Ai::Catalog::ItemVersion/1',
    path: 'skills/security-review/SKILL.md',
    gitRef: 'main',
    commitSha: COMMIT_SHA,
    authorName: 'Administrator',
  },
};

const mockSkillContentResponse = {
  data: {
    project: {
      id: 'gid://gitlab/Project/1',
      repository: {
        blobs: {
          nodes: [
            {
              id: 'gid://gitlab/Blob/1',
              rawTextBlob: '---\nname: security-review\n---\n# Security review\n',
              webPath: '/gitlab-duo/test/-/blob/de3c0b3b/skills/security-review/SKILL.md',
            },
          ],
        },
        commit: {
          id: 'gid://gitlab/CommitPresenter/de3c0b3b',
          title: 'Add security-review skill',
          authoredDate: '2026-11-05T10:00:00Z',
          webPath: '/gitlab-duo/test/-/commit/de3c0b3b',
        },
        paginatedTree: {
          nodes: [
            {
              blobs: {
                nodes: [
                  {
                    id: 'gid://gitlab/Blob/2',
                    name: 'checklist.md',
                    path: 'skills/security-review/references/checklist.md',
                    webPath:
                      '/gitlab-duo/test/-/blob/de3c0b3b/skills/security-review/references/checklist.md',
                  },
                  {
                    id: 'gid://gitlab/Blob/1',
                    name: 'SKILL.md',
                    path: 'skills/security-review/SKILL.md',
                    webPath: '/gitlab-duo/test/-/blob/de3c0b3b/skills/security-review/SKILL.md',
                  },
                ],
              },
            },
          ],
        },
      },
    },
  },
};

const mockChecklistResponse = {
  data: {
    project: {
      ...mockSkillContentResponse.data.project,
      repository: {
        ...mockSkillContentResponse.data.project.repository,
        blobs: {
          nodes: [
            {
              id: 'gid://gitlab/Blob/2',
              rawTextBlob: '# Checklist\n',
              webPath:
                '/gitlab-duo/test/-/blob/de3c0b3b/skills/security-review/references/checklist.md',
            },
          ],
        },
      },
    },
  },
};

describe('AiCatalogSkillDetails', () => {
  let wrapper;
  let skillContentQueryHandler;

  const createComponent = ({
    item = mockItem,
    handler = jest
      .fn()
      .mockImplementation(({ path }) =>
        Promise.resolve(
          path === mockItem.latestVersion.path ? mockSkillContentResponse : mockChecklistResponse,
        ),
      ),
  } = {}) => {
    skillContentQueryHandler = handler;

    wrapper = shallowMountExtended(AiCatalogSkillDetails, {
      apolloProvider: createMockApollo([[aiCatalogSkillContentQuery, skillContentQueryHandler]]),
      propsData: { item, versionKey: VERSION_LATEST },
      stubs: { GlCard, GlSprintf },
    });
  };

  const findPathField = () => wrapper.findByTestId('skill-path-field');
  const findCommitField = () => wrapper.findByTestId('skill-commit-field');
  const findFolders = () => wrapper.findAllByTestId('skill-folder');
  const findFiles = () => wrapper.findAllByTestId('skill-file');
  const findSkillContent = () => wrapper.findByTestId('skill-content');
  const findError = () => wrapper.findByTestId('skill-files-error');

  describe('when the source loads', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('queries the skill source at the published commit', () => {
      expect(skillContentQueryHandler).toHaveBeenCalledWith({
        projectPath: 'gitlab-duo/test',
        path: 'skills/security-review/SKILL.md',
        directory: 'skills/security-review',
        ref: COMMIT_SHA,
      });
    });

    it('links the file path to the blob', () => {
      const link = findPathField().findComponent(GlLink);

      expect(link.text()).toBe('skills/security-review/SKILL.md');
      expect(link.attributes('href')).toBe(
        '/gitlab-duo/test/-/blob/de3c0b3b/skills/security-review/SKILL.md',
      );
    });

    it('shows the last commit title, SHA, branch, and author', () => {
      expect(findCommitField().text()).toContain('Add security-review skill');
      expect(findCommitField().text().replace(/\s+/g, ' ')).toContain(
        'de3c0b3b on main by Administrator,',
      );
      const links = findCommitField().findAllComponents(GlLink);
      expect(links.at(0).attributes('href')).toBe('/gitlab-duo/test/-/commit/de3c0b3b');
      expect(links.at(1).attributes('href')).toBe('/gitlab-duo/test/-/tree/main');
      expect(findCommitField().findComponent(TimeAgoTooltip).props('time')).toBe(
        '2026-11-05T10:00:00Z',
      );
    });

    it('groups files by folder, with root files last', () => {
      expect(findFolders().wrappers.map((folder) => folder.text())).toEqual(['references']);
      expect(findFiles().wrappers.map((file) => file.text())).toEqual(['checklist.md', 'SKILL.md']);
    });

    it('collapses and expands a folder', async () => {
      const folder = findFolders().at(0);

      expect(folder.attributes('aria-expanded')).toBe('true');
      expect(folder.findComponent(GlIcon).props('name')).toBe('folder-open');

      await folder.trigger('click');

      expect(folder.attributes('aria-expanded')).toBe('false');
      expect(folder.findComponent(GlIcon).props('name')).toBe('folder');
      expect(findFiles().wrappers.map((file) => file.text())).toEqual(['SKILL.md']);

      await folder.trigger('click');

      expect(findFiles()).toHaveLength(2);
    });

    it('marks SKILL.md as the current file', () => {
      expect(findFiles().at(1).attributes('aria-current')).toBe('true');
      expect(findFiles().at(0).attributes('aria-current')).toBe('false');
    });

    it('shows a file when it is selected', async () => {
      await findFiles().at(0).trigger('click');
      await waitForPromises();

      expect(skillContentQueryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ path: 'skills/security-review/references/checklist.md' }),
      );
      expect(findFiles().at(0).attributes('aria-current')).toBe('true');
      expect(findSkillContent().findComponent(GlTruncateText).text()).toBe('# Checklist');
    });

    it('renders the card headers', () => {
      expect(wrapper.findByTestId('skill-source-card').text()).toContain('Source');
      expect(wrapper.findByTestId('skill-files-card').text()).toContain('Skill files');
    });

    it('shows the raw SKILL.md content as preformatted text', () => {
      expect(findSkillContent().find('pre').exists()).toBe(true);
      expect(findSkillContent().findComponent(GlTruncateText).text()).toBe(
        '---\nname: security-review\n---\n# Security review',
      );
    });
  });

  it('shows a loading icon while the source loads', () => {
    createComponent();

    expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
  });

  it('does not query the source when the version has no commit', async () => {
    createComponent({
      item: { ...mockItem, latestVersion: { ...mockItem.latestVersion, commitSha: null } },
    });
    await waitForPromises();

    expect(skillContentQueryHandler).not.toHaveBeenCalled();
    expect(findPathField().findComponent(GlLink).exists()).toBe(false);
    expect(findFiles()).toHaveLength(0);
    expect(findPathField().text()).toBe('skills/security-review/SKILL.md');
  });

  describe('when the source query fails', () => {
    const error = new Error('GraphQL error');

    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockRejectedValue(error) });
      await waitForPromises();
    });

    it('shows an error message in the content pane', () => {
      expect(findSkillContent().find('[data-testid="skill-files-error"]').text()).toBe(
        'Could not load the skill files.',
      );
      expect(findSkillContent().find('pre').exists()).toBe(false);
    });

    it('reports the error to Sentry', () => {
      expect(Sentry.captureException).toHaveBeenCalledWith(error);
    });
  });

  describe('when a selected file fails to load', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest
          .fn()
          .mockImplementation(({ path }) =>
            path === mockItem.latestVersion.path
              ? Promise.resolve(mockSkillContentResponse)
              : Promise.reject(new Error('GraphQL error')),
          ),
      });
      await waitForPromises();
      await findFiles().at(0).trigger('click');
      await waitForPromises();
    });

    it('keeps the file list and shows the error in the content pane', () => {
      expect(findFiles()).toHaveLength(2);
      expect(findError().exists()).toBe(true);
    });

    it('refetches the failed file when it is selected again', async () => {
      skillContentQueryHandler.mockResolvedValueOnce(mockChecklistResponse);

      await findFiles().at(0).trigger('click');
      await waitForPromises();

      expect(findError().exists()).toBe(false);
      expect(findSkillContent().findComponent(GlTruncateText).text()).toBe('# Checklist');
    });

    it('clears the error when another file is selected', async () => {
      await findFiles().at(1).trigger('click');
      await waitForPromises();

      expect(findError().exists()).toBe(false);
      expect(findSkillContent().findComponent(GlTruncateText).text()).toBe(
        '---\nname: security-review\n---\n# Security review',
      );
    });
  });
});
