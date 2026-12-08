import { GlIcon, GlSprintf } from '@gitlab/ui';
import { omit } from 'lodash-es';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SourceBlock from 'ee/packages_and_registries/artifact_registry/repositories/versions/source_block.vue';
import UserAvatarImage from '~/vue_shared/components/user_avatar/user_avatar_image.vue';
import {
  MOCK_COMMIT_SHA,
  MOCK_JOB_ID,
  mockCiPublisherWithAvatar,
  mockJob,
  mockMergeRequestJob,
  mockPublishingProject,
} from '../../mock_data';

const publisher = mockCiPublisherWithAvatar;

const fullRecord = {
  createdBy: publisher,
  project: mockPublishingProject,
  gitCommitSha: MOCK_COMMIT_SHA,
  job: mockJob(),
};

const unattributed = {
  createdBy: null,
  project: null,
  gitCommitSha: null,
  job: null,
};

describe('ArtifactRegistrySourceBlock', () => {
  let wrapper;

  const createComponent = ({ record = fullRecord, showAvatar = false } = {}) => {
    wrapper = shallowMountExtended(SourceBlock, {
      propsData: { record, showAvatar },
      stubs: { GlSprintf },
    });
  };

  const findCommitLine = () => wrapper.findByTestId('source-commit-line');
  const findRef = () => wrapper.findByTestId('source-ref');
  const findCommit = () => wrapper.findByTestId('source-commit');
  const findProjectLine = () => wrapper.findByTestId('source-project-line');
  const findProject = () => wrapper.findByTestId('source-project');
  const findJob = () => wrapper.findByTestId('source-job');
  const findPublisher = () => wrapper.findByTestId('source-publisher');
  const findAvatar = () => wrapper.findComponent(UserAvatarImage);

  describe('with full build data', () => {
    beforeEach(() => createComponent());

    it('marks the ref, the commit and the job with their icons', () => {
      expect(wrapper.findAllComponents(GlIcon).wrappers.map((icon) => icon.props('name'))).toEqual([
        'merge-request',
        'commit',
        'job',
      ]);
    });

    it('links the ref to its ref path', () => {
      expect(findRef().text()).toBe('main');
      expect(findRef().attributes('href')).toBe('/gitlab-org/payments-svc/-/commits/main');
    });

    it('links the short sha to the commit', () => {
      expect(findCommit().text()).toBe('f19ac02a');
      expect(findCommit().attributes('href')).toBe(
        `/${mockPublishingProject.fullPath}/-/commit/${MOCK_COMMIT_SHA}`,
      );
    });

    it('links the project to itself', () => {
      expect(findProject().text()).toBe(mockPublishingProject.name);
      expect(findProject().attributes('href')).toBe(mockPublishingProject.webPath);
    });

    it('links the job ID to the job', () => {
      expect(findJob().text()).toBe(`#${MOCK_JOB_ID}`);
      expect(findJob().attributes('href')).toBe(`/gitlab-org/payments-svc/-/jobs/${MOCK_JOB_ID}`);
      expect(findJob().attributes('aria-label')).toBe(`Job #${MOCK_JOB_ID}`);
    });

    it('names the publisher', () => {
      expect(findPublisher().text()).toMatchInterpolatedText(`Created by ${publisher.name}`);
    });

    it('does not show the avatar by default', () => {
      expect(findAvatar().exists()).toBe(false);
    });
  });

  it('shows the publisher avatar when asked to', () => {
    createComponent({ showAvatar: true });

    expect(findAvatar().props()).toMatchObject({
      imgSrc: publisher.avatarUrl,
      imgAlt: '',
      size: 16,
    });
  });

  it('hides a merge request ref and keeps the commit and the job', () => {
    createComponent({ record: { ...fullRecord, job: mockMergeRequestJob } });

    expect(findRef().exists()).toBe(false);
    expect(findCommit().text()).toBe('f19ac02a');
    expect(findJob().text()).toBe('#4522');
  });

  it('renders no ref and no job without a job', () => {
    createComponent({ record: { ...fullRecord, job: null } });

    expect(findRef().exists()).toBe(false);
    expect(findJob().exists()).toBe(false);
    expect(findCommit().text()).toBe('f19ac02a');
    expect(findProject().text()).toBe(mockPublishingProject.name);
    expect(findPublisher().text()).toMatchInterpolatedText(`Created by ${publisher.name}`);
  });

  it('shows the short sha unlinked when the project does not resolve', () => {
    createComponent({ record: { ...fullRecord, project: null } });

    expect(findCommit().text()).toBe('f19ac02a');
    expect(findCommit().attributes('href')).toBeUndefined();
  });

  it('shows the ref unlinked without a ref path', () => {
    createComponent({ record: { ...fullRecord, job: mockJob({ refPath: null }) } });

    expect(findRef().text()).toBe('main');
    expect(findRef().attributes('href')).toBeUndefined();
  });

  it('shows the ref unlinked without a commit', () => {
    createComponent({ record: { ...fullRecord, gitCommitSha: null } });

    expect(findRef().text()).toBe('main');
    expect(findRef().attributes('href')).toBeUndefined();
  });

  it('drops the commit line without read access to the code', () => {
    createComponent({ record: { ...fullRecord, gitCommitSha: null, job: null } });

    expect(findCommitLine().exists()).toBe(false);
    expect(findProjectLine().exists()).toBe(true);
    expect(findPublisher().text()).toMatchInterpolatedText(`Created by ${publisher.name}`);
  });

  it('names the publisher alone when nothing else is visible', () => {
    createComponent({ record: { ...unattributed, createdBy: publisher } });

    expect(findCommitLine().exists()).toBe(false);
    expect(findProjectLine().exists()).toBe(false);
    expect(findPublisher().text()).toMatchInterpolatedText(`Created by ${publisher.name}`);
  });

  it('drops the publisher line when no publisher resolves', () => {
    createComponent({ record: { ...fullRecord, createdBy: null } });

    expect(findPublisher().exists()).toBe(false);
    expect(findCommit().exists()).toBe(true);
  });

  describe('the record validator', () => {
    const { validator } = SourceBlock.props.record;

    it('accepts a record carrying every attribution key, even when the values are null', () => {
      expect(validator(fullRecord)).toBe(true);
      expect(validator(unattributed)).toBe(true);
    });

    it.each(['createdBy', 'project', 'gitCommitSha', 'job'])(
      'rejects a record missing %s',
      (key) => {
        expect(validator(omit(fullRecord, key))).toBe(false);
      },
    );
  });

  it('renders nothing when nothing resolves', () => {
    createComponent({ record: unattributed });

    expect(wrapper.element.nodeType).toBe(Node.COMMENT_NODE);
  });
});
