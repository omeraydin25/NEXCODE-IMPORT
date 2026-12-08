import { useConfigurePathHelpers } from 'helpers/configure_path_helpers';
import { mockTracking, unmockTracking } from 'helpers/tracking_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PipelineUrlComponent from '~/ci/pipelines_page/components/pipeline_url.vue';
import UserAvatarLink from '~/vue_shared/components/user_avatar/user_avatar_link.vue';
import CommitPopover from '~/vue_shared/components/commit_popover.vue';
import { TRACKING_CATEGORIES } from '~/ci/constants';
import { mockBranchPipeline } from '../mock_data';

const mergeRequestPipeline = {
  ...mockBranchPipeline,
  mergeRequest: {
    id: 'gid://gitlab/MergeRequest/1',
    iid: '1',
    webPath: '/test/test/-/merge_requests/1',
  },
};

describe('Pipeline Url Component', () => {
  let wrapper;
  let trackingSpy;

  const findTableCell = () => wrapper.findByTestId('pipeline-url-table-cell');
  const findPipelineUrlLink = () => wrapper.findComponentByTestId('pipeline-url-link');
  const findPipelineIdentifierLink = () =>
    wrapper.findComponentByTestId('pipeline-identifier-link');
  const findPipelineIdentifierMissingMessage = () =>
    wrapper.findByTestId('pipeline-identifier-missing-message');
  const findRefName = () => wrapper.findComponentByTestId('merge-request-ref');
  const findCommitShortSha = () => wrapper.findComponentByTestId('commit-short-sha');
  const findCommitIcon = () => wrapper.findByTestId('commit-icon');
  const findCommitIconType = () => wrapper.findByTestId('commit-icon-type');
  const findCommitRefName = () => wrapper.findComponentByTestId('commit-ref-name');
  const findCommitPopover = () => wrapper.findComponent(CommitPopover);
  const findUserAvatarLink = () => wrapper.findComponent(UserAvatarLink);

  const createComponent = (pipeline = {}) => {
    wrapper = shallowMountExtended(PipelineUrlComponent, {
      propsData: { pipeline: { ...mockBranchPipeline, ...pipeline } },
    });
  };

  it('should render pipeline url table cell', () => {
    createComponent();

    expect(findTableCell().exists()).toBe(true);
  });

  it('should render a link the provided path and id', () => {
    createComponent();

    expect(findPipelineUrlLink().attributes('href')).toBe('/root/ci-project/-/pipelines/972');
    expect(findPipelineUrlLink().text()).toBe('#972 Ruby 3.0 master branch pipeline');
  });

  it.each`
    case                         | name
    ${'with a pipeline name'}    | ${'Scheduled Pipeline'}
    ${'without a pipeline name'} | ${null}
  `('should render the pipeline schedule identifier $case', ({ name }) => {
    createComponent({
      name,
      pipelineSchedule: {
        id: 'gid://gitlab/Ci::PipelineSchedule/8',
        description: 'Schedule',
        editPath: 'schedule/path',
      },
    });

    expect(findCommitShortSha().exists()).toBe(true);
    expect(findPipelineIdentifierLink().text()).toBe('Schedule');
    expect(findPipelineIdentifierLink().attributes('href')).toBe('schedule/path');
    expect(findPipelineIdentifierMissingMessage().exists()).toBe(false);
  });

  it('should render the commit title when pipeline has no schedule', () => {
    createComponent();

    expect(findCommitShortSha().exists()).toBe(true);
    expect(findPipelineIdentifierLink().text()).toBe('Edit .gitlab-ci.yml');
    expect(findPipelineIdentifierLink().attributes('href')).toBe(
      '/root/ci-project/-/commit/de80f1042526e0374ba1cfdca7c1d6595406e949',
    );
  });

  it('should render a missing ref when pipeline has no identifier or commit', () => {
    createComponent({ commit: null });

    expect(findCommitShortSha().exists()).toBe(true);
    expect(findPipelineIdentifierLink().exists()).toBe(false);
    expect(findPipelineIdentifierMissingMessage().classes('gl-text-subtle')).toBe(true);
    expect(findPipelineIdentifierMissingMessage().text()).toBe(
      "Can't find HEAD commit for this branch",
    );
  });

  describe('when the commit is not readable', () => {
    const commitPath = '/test/test/-/commit/aabbccddeeff00112233445566778899aabbccdd';
    const commitTitle = 'Fix the build';
    const commitAuthorName = 'Jane Author';
    const commitAuthorGravatar = 'https://www.gravatar.com/avatar/jane';

    beforeEach(() => {
      createComponent({
        commit: null,
        commitPath,
        commitTitle,
        commitAuthorName,
        commitAuthorGravatar,
      });
    });

    it('links the commit title from the pipeline summary fields', () => {
      expect(findPipelineIdentifierLink().text()).toBe(commitTitle);
      expect(findPipelineIdentifierLink().attributes('href')).toBe(commitPath);
      expect(findPipelineIdentifierMissingMessage().exists()).toBe(false);
      expect(findCommitPopover().exists()).toBe(false);
    });

    it('renders the author gravatar without a link', () => {
      expect(findUserAvatarLink().props()).toMatchObject({
        imgSrc: commitAuthorGravatar,
        imgAlt: commitAuthorName,
        tooltipText: commitAuthorName,
        linkHref: '',
      });
    });
  });

  describe('commit user avatar', () => {
    it('renders when commit author exists', () => {
      createComponent();

      const { avatarUrl, name, webPath } = mockBranchPipeline.commit.author;

      expect(findUserAvatarLink().props()).toMatchObject({
        imgSize: 16,
        imgSrc: avatarUrl,
        imgAlt: name,
        linkHref: webPath,
        tooltipText: name,
      });
    });

    it('does not render when the commit author has no avatar', () => {
      createComponent({
        commit: {
          ...mockBranchPipeline.commit,
          author: { ...mockBranchPipeline.commit.author, avatarUrl: null },
        },
      });

      expect(findUserAvatarLink().exists()).toBe(false);
    });

    it('renders the commit author fields when the author is not a GitLab user', () => {
      createComponent({
        commit: { ...mockBranchPipeline.commit, author: null },
        commitAuthorName: 'External Author',
        commitAuthorGravatar: 'https://www.gravatar.com/avatar/external',
      });

      expect(findUserAvatarLink().props()).toMatchObject({
        imgSrc: 'https://www.gravatar.com/avatar/external',
        imgAlt: 'External Author',
        tooltipText: 'External Author',
        linkHref: '',
      });
    });

    it('does not render when there is no commit author', () => {
      createComponent({ commit: { ...mockBranchPipeline.commit, author: null } });

      expect(findUserAvatarLink().exists()).toBe(false);
    });
  });

  describe('commit popover', () => {
    beforeEach(() => createComponent());

    it('renders CommitPopover when pipeline has a commit', () => {
      expect(findCommitPopover().exists()).toBe(true);
    });

    it('passes pipeline.commit to CommitPopover', () => {
      expect(findCommitPopover().props('commit')).toEqual(mockBranchPipeline.commit);
    });

    it('passes popoverTargetId matching the commit SHA link id', () => {
      const popoverId = findCommitPopover().props('popoverTargetId');
      expect(findCommitShortSha().attributes('id')).toBe(popoverId);
      expect(popoverId).toBe(`pipeline-commit-popover-${mockBranchPipeline.commit.shortId}`);
    });
  });

  it('should render commit icon tooltip', () => {
    createComponent();

    expect(findCommitIcon().attributes('title')).toBe('Commit');
  });

  it.each`
    pipeline                | expectedTitle
    ${{ type: 'tag' }}      | ${'Tag'}
    ${{}}                   | ${'Branch'}
    ${mergeRequestPipeline} | ${'Merge Request'}
  `('should render tooltip $expectedTitle for commit icon type', ({ pipeline, expectedTitle }) => {
    createComponent(pipeline);

    expect(findCommitIconType().attributes('title')).toBe(expectedTitle);
  });

  it('should render the merge request ref for a merge request pipeline', () => {
    createComponent(mergeRequestPipeline);

    expect(findRefName().text()).toBe('1');
    expect(findRefName().attributes('href')).toBe('/test/test/-/merge_requests/1');
    expect(findCommitRefName().exists()).toBe(false);
  });

  describe('tracking', () => {
    beforeEach(() => {
      trackingSpy = mockTracking(undefined, wrapper.element, jest.spyOn);
    });

    afterEach(() => {
      unmockTracking();
    });

    it('tracks pipeline id click', () => {
      createComponent();

      findPipelineUrlLink().vm.$emit('click');

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_pipeline_id', {
        label: TRACKING_CATEGORIES.table,
      });
    });

    it('tracks merge request ref click', () => {
      createComponent(mergeRequestPipeline);

      findRefName().vm.$emit('click');

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_mr_ref', {
        label: TRACKING_CATEGORIES.table,
      });
    });

    it('tracks commit ref name click', () => {
      createComponent();

      findCommitRefName().vm.$emit('click');

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_commit_name', {
        label: TRACKING_CATEGORIES.table,
      });
    });

    it('tracks commit title click', () => {
      createComponent({ name: null });

      findPipelineIdentifierLink().vm.$emit('click');

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_commit_title', {
        label: TRACKING_CATEGORIES.table,
      });
    });

    it('tracks commit short sha click', () => {
      createComponent();

      findCommitShortSha().vm.$emit('click');

      expect(trackingSpy).toHaveBeenCalledWith(undefined, 'click_commit_sha', {
        label: TRACKING_CATEGORIES.table,
      });
    });
  });

  describe('commit links', () => {
    it.each(['/root/ci-project/-/pipelines', '/root/ci-project/-/commit/de80f104/pipelines'])(
      'links to branch commits from %s',
      (pagePath) => {
        createComponent();

        const href = findCommitRefName().attributes('href');
        const url = new URL(href, `https://gitlab.example.com${pagePath}`);

        expect(url.pathname).toBe('/root/ci-project/-/commits/main');
        expect(findCommitRefName().text()).toBe('main');
      },
    );

    it('keeps the relative fallback when the pipeline has no project', () => {
      createComponent({ project: null });

      expect(findCommitRefName().attributes('href')).toBe('commits/main');
    });

    describe('when GitLab is installed in a subdirectory', () => {
      useConfigurePathHelpers('/gitlab');

      it('uses the pipeline project and encodes the tag name', () => {
        createComponent({
          ref: 'release/v1#preview',
          type: 'tag',
          project: { fullPath: 'group/team/fork' },
        });

        expect(findCommitRefName().attributes('href')).toBe(
          '/gitlab/group/team/fork/-/commits/release/v1%23preview',
        );
      });
    });

    it('renders commit SHA link with webPath', () => {
      createComponent();

      expect(findCommitShortSha().attributes('href')).toBe(
        '/root/ci-project/-/commit/de80f1042526e0374ba1cfdca7c1d6595406e949',
      );
    });
  });
});
