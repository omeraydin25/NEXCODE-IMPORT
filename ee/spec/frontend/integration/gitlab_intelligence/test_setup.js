import setWindowLocation from 'helpers/set_window_location_helper';
import { registerBootstrappedApp, screen } from 'ee_jest/integration/helpers/test_helpers';
import { initGitlabIntelligence, unmountGitlabIntelligence } from 'ee/explore/gitlab_intelligence';

const BASE_PATH = '/explore/gitlab-intelligence';

export const mountGitlabIntelligence = (path = '/') => {
  setWindowLocation(`${BASE_PATH}${path}`);

  // The app mounts inside this element, so the harness leaves it, and the previous test's
  // router listeners, behind.
  const previousEl = document.getElementById('js-explore-gitlab-intelligence');
  if (previousEl) {
    unmountGitlabIntelligence(previousEl);
    previousEl.remove();
  }
  const el = document.createElement('div');
  el.id = 'js-explore-gitlab-intelligence';
  el.dataset.basePath = BASE_PATH;
  document.body.appendChild(el);

  return registerBootstrappedApp(initGitlabIntelligence());
};

export const findPageHeading = () => screen.queryByTestId('page-heading');
