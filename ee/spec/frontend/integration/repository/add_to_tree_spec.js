import * as urlUtility from '~/lib/utils/url_utility';
import { waitAndClick, waitForElement } from 'ee_jest/integration/helpers/test_helpers';
import {
  mountHeaderArea,
  findAddToTreeToggle,
  findAddToTreeItem,
  PROJECT_FULL_PATH,
  DEFAULT_BRANCH,
} from './test_setup';

const NEW_BLOB_PATH = `/${PROJECT_FULL_PATH}/-/new/${DEFAULT_BRANCH}`;
const FORK_PATH = `/${PROJECT_FULL_PATH}/-/forks`;

// The new file page and the fork it creates are server-rendered, so their
// content stays covered by Capybara (user_creates_files_spec.rb).
describe('Add to tree "New file" item', () => {
  describe('when the user can edit the tree', () => {
    let visitUrlSpy;

    setupBeforeEach(async () => {
      // jsdom can't navigate, so stop at the URL the page would load.
      visitUrlSpy = jest.spyOn(urlUtility, 'visitUrl').mockImplementation(() => {});
      await mountHeaderArea();
      await waitAndClick(findAddToTreeToggle);
    });

    it('opens the new file page', async () => {
      await waitAndClick(() => findAddToTreeItem('New file'));

      expect(visitUrlSpy).toHaveBeenCalledWith(NEW_BLOB_PATH);
    });
  });

  describe('when the user cannot edit the tree but can fork', () => {
    setupBeforeEach(async () => {
      await mountHeaderArea({
        provide: {
          canEditTree: false,
          forkNewBlobPath: `${FORK_PATH}?continue%5Bto%5D=placeholder`,
        },
      });
      await waitAndClick(findAddToTreeToggle);
    });

    it('forks before opening the new file page', async () => {
      const item = await waitForElement(() => findAddToTreeItem('New file'));

      const href = new URL(item.getAttribute('href'), window.location.origin);

      expect(href.pathname).toBe(FORK_PATH);
      expect(href.searchParams.get('continue[to]')).toBe(NEW_BLOB_PATH);
      expect(item.dataset.method).toBe('post');
    });
  });
});
