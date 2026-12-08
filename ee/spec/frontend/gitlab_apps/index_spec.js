import { nextTick } from 'vue';
import { resetHTMLFixture, setHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import { initGitLabApps } from 'ee/gitlab_apps';

describe('initGitLabApps', () => {
  let observer;

  const app = {
    id: 'gitlab_app_planner',
    title: 'GitLab Planner',
    icon: 'planning',
    link: 'https://planner.example.com/?gl_pipeline_id=1',
  };
  const appsByMountPoint = { pipeline: [app] };

  const mountPoint = (name) =>
    `<div class="js-gitlab-app-mountpoint" data-mount-point="${name}"></div>`;
  const findMountPoint = (name) => document.querySelector(`[data-mount-point="${name}"]`);
  const findLinks = (name) =>
    document.querySelectorAll(`[data-mount-point="${name}"] a[href="${app.link}"]`);

  afterEach(() => {
    observer?.disconnect();
    observer = null;
    resetHTMLFixture();
  });

  describe('when a mount point with apps is present on load', () => {
    beforeEach(() => {
      setHTMLFixture(mountPoint('pipeline'));
      observer = initGitLabApps(appsByMountPoint);
    });

    it('mounts its apps', () => {
      expect(findLinks('pipeline')).toHaveLength(1);
    });
  });

  describe('when a mount point without apps is present on load', () => {
    beforeEach(() => {
      setHTMLFixture(mountPoint('sidebar'));
      observer = initGitLabApps(appsByMountPoint);
    });

    it('leaves it empty', () => {
      expect(findMountPoint('sidebar').children).toHaveLength(0);
    });
  });

  describe('when the observer sees the same mount point twice', () => {
    beforeEach(async () => {
      observer = initGitLabApps(appsByMountPoint);

      const wrapper = document.createElement('div');
      wrapper.innerHTML = mountPoint('pipeline');
      document.body.appendChild(wrapper);
      await waitForPromises();

      // Re-adding the same node makes the observer see the mount point a second time
      document.body.appendChild(wrapper);
      await nextTick();
      await waitForPromises();
    });

    it('mounts only once into a mount point that appears after load', () => {
      expect(findLinks('pipeline')).toHaveLength(1);
    });
  });
});
