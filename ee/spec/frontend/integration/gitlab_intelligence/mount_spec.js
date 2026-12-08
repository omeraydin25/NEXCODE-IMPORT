import {
  getText,
  registerBootstrappedApp,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import {
  mountGitlabIntelligence as mountApp,
  unmountGitlabIntelligence,
} from 'ee/explore/gitlab_intelligence';
import { findPageHeading, mountGitlabIntelligence } from './test_setup';

describe('GitLab Intelligence mount and unmount', () => {
  let el;

  const findMountElement = () => document.getElementById('js-explore-gitlab-intelligence');

  beforeEach(async () => {
    mountGitlabIntelligence('/dashboards/new');
    await waitForElement(findPageHeading);
    el = findMountElement();
  });

  it('renders inside its element', () => {
    expect(el.contains(findPageHeading())).toBe(true);
  });

  it('takes the app out of its element, which stays in the page', () => {
    unmountGitlabIntelligence(el);

    expect(findPageHeading()).toBeNull();
    expect(el.isConnected).toBe(true);
  });

  it('mounts again on the same element', async () => {
    unmountGitlabIntelligence(el);
    registerBootstrappedApp(mountApp(el));

    expect(getText(await waitForElement(findPageHeading))).toBe('New dashboard');
    expect(el.contains(findPageHeading())).toBe(true);
  });
});
