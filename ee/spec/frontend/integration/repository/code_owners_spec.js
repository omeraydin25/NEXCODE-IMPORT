import maintainerPage from 'test_fixtures/repository/integration/blob_page_maintainer.html';
import developerPage from 'test_fixtures/repository/integration/blob_page_developer.html';
import { capturedRequests, snapshotRequests } from 'ee_jest/integration/core/operation_helpers';
import {
  getText,
  recordedDataset,
  screen,
  waitAndClick,
  waitForAssertion,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { mountRepositoryApp, useAllVisibleIntersectionObserver } from './test_setup';

const findTreeLink = (name) => {
  const table = screen.queryByTestId('file-tree-table');
  return table ? within(table).queryByRole('link', { name }) : null;
};

const findBreadcrumbLink = (name) => {
  const breadcrumbs = screen.queryByTestId('repository-breadcrumbs');
  return breadcrumbs ? within(breadcrumbs).queryByRole('link', { name }) : null;
};

const findCodeOwnersList = () => screen.queryByTestId('code-owners-list');
const findNoCodeOwnersText = () => screen.queryByTestId('no-codeowners-text');
const findCodeOwnersDocsLink = () => screen.queryByTestId('codeowners-docs-link');
const findCollapseToggle = () => screen.queryByTestId('collapse-toggle');
const findBranchRulesLink = () => screen.queryByTestId('branch-rules-link');

const codeOwnersPathsSince = (baseline) =>
  (capturedRequests.getCodeOwnersInfo ?? [])
    .slice(baseline.getCodeOwnersInfo ?? 0)
    .map(({ variables }) => variables.filePath);

const expectCodeOwners = async (names) => {
  await waitForAssertion(() => {
    expect(getText(findCodeOwnersList())).toBe(names);
  });
};

const mountBlob = async (page) => {
  const { canViewBranchRules, branchRulesPath } = recordedDataset(page, '#js-repository-app');

  await mountRepositoryApp({
    route: '/-/blob/master/files/ruby/popen.rb',
    dataset: { codeOwnersAvailable: 'true', canViewBranchRules, branchRulesPath },
  });

  await expectCodeOwners('Lock Owner');
};

describe('Code owners in the single repository app', () => {
  useAllVisibleIntersectionObserver();

  describe('when the user cannot view branch rules', () => {
    setupBeforeEach(async () => {
      await mountBlob(developerPage);
    });

    it('does not link to the branch rules', () => {
      expect(findBranchRulesLink()).toBeNull();
    });
  });

  describe('when the user can view branch rules', () => {
    setupBeforeEach(async () => {
      await mountBlob(maintainerPage);
    });

    it('shows the code owners of the file', () => {
      expect(getText(findCodeOwnersList())).toBe('Lock Owner');
    });

    it('shows the toggle to show all code owners', () => {
      expect(getText(findCollapseToggle())).toBe('Show all');
    });

    it('links to the branch rules', () => {
      expect(getText(findBranchRulesLink())).toBe('Manage branch rules');
      expect(findBranchRulesLink().getAttribute('href')).toMatch(
        /\/-\/settings\/repository#branch-rules$/,
      );
    });

    describe('when going to the directory of the file', () => {
      let baseline;

      beforeEach(async () => {
        baseline = snapshotRequests();

        await waitAndClick(() => findBreadcrumbLink('ruby'));
        await waitForElement(() => findTreeLink('regex.rb'));
      });

      it('shows that the directory has no code owners', async () => {
        await waitForElement(findNoCodeOwnersText);

        expect(findCodeOwnersList()).toBeNull();
        expect(getText(findNoCodeOwnersText())).toBe(
          'Assign users and groups as approvers for specific file changes.',
        );
      });

      it('links to the code owners docs', async () => {
        await waitForElement(findCodeOwnersDocsLink);

        expect(getText(findCodeOwnersDocsLink())).toBe('Learn more.');
      });

      it('requests code owners only for the directory', async () => {
        await waitForAssertion(() => {
          expect(codeOwnersPathsSince(baseline)).toEqual(['files/ruby']);
        });
      });

      describe('and opening another file', () => {
        beforeEach(async () => {
          await waitAndClick(() => findTreeLink('regex.rb'));
        });

        it('shows the code owners of the new file', async () => {
          await expectCodeOwners('Dev Viewer');
        });

        it('requests code owners only for the new file', async () => {
          await waitForAssertion(() => {
            expect(codeOwnersPathsSince(baseline)).toEqual(['files/ruby', 'files/ruby/regex.rb']);
          });
        });
      });
    });
  });
});
