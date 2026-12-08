import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { trimText } from 'helpers/text_helper';
import PipelineLabelsComponent from '~/ci/pipelines_page/components/pipeline_labels.vue';
import { SCHEDULE_ORIGIN, API_ORIGIN, AGENT_SESSION_ORIGIN } from '~/ci/pipelines_page/constants';

const defaultPipeline = {
  id: 'gid://gitlab/Ci::Pipeline/1',
  source: 'merge_request_event',
  project: { id: 'gid://gitlab/Project/1', fullPath: 'test/test', isForked: false },
};

describe('Pipeline label component', () => {
  let wrapper;

  const findScheduledTag = () => wrapper.findByTestId('pipeline-url-scheduled');
  const findTriggeredTag = () => wrapper.findByTestId('pipeline-url-triggered');
  const findLatestTag = () => wrapper.findByTestId('pipeline-url-latest');
  const findYamlTag = () => wrapper.findByTestId('pipeline-url-yaml');
  const findStuckTag = () => wrapper.findByTestId('pipeline-url-stuck');
  const findAutoDevopsTag = () => wrapper.findByTestId('pipeline-url-autodevops');
  const findAutoDevopsTagLink = () => wrapper.findByTestId('pipeline-url-autodevops-link');
  const findDetachedTag = () => wrapper.findByTestId('pipeline-url-detached');
  const findMergedResultsTag = () => wrapper.findByTestId('pipeline-url-merged-results');
  const findBranchTag = () => wrapper.findByTestId('pipeline-url-branch');
  const findTagTag = () => wrapper.findByTestId('pipeline-url-tag');
  const findFailureTag = () => wrapper.findByTestId('pipeline-url-failure');
  const findForkTag = () => wrapper.findByTestId('pipeline-url-fork');
  const findTrainTag = () => wrapper.findByTestId('pipeline-url-train');
  const findApiTag = () => wrapper.findByTestId('pipeline-api-badge');
  const findAgentSessionTag = () => wrapper.findByTestId('pipeline-agent-session-badge');

  const createComponent = (pipeline = {}) => {
    wrapper = shallowMountExtended(PipelineLabelsComponent, {
      propsData: { pipeline: { ...defaultPipeline, ...pipeline } },
      provide: {
        pipelineSchedulesPath: 'group/project/-/schedules',
      },
    });
  };

  it('should not render tags when flags are not set', () => {
    createComponent();

    expect(findStuckTag().exists()).toBe(false);
    expect(findLatestTag().exists()).toBe(false);
    expect(findYamlTag().exists()).toBe(false);
    expect(findAutoDevopsTag().exists()).toBe(false);
    expect(findFailureTag().exists()).toBe(false);
    expect(findScheduledTag().exists()).toBe(false);
    expect(findTriggeredTag().exists()).toBe(false);
    expect(findForkTag().exists()).toBe(false);
    expect(findTrainTag().exists()).toBe(false);
    expect(findMergedResultsTag().exists()).toBe(false);
    expect(findBranchTag().exists()).toBe(false);
    expect(findTagTag().exists()).toBe(false);
  });

  it('should render the stuck tag when the pipeline is stuck', () => {
    createComponent({ stuck: true });

    expect(findStuckTag().text()).toContain('stuck');
  });

  it('should render latest tag when the pipeline is the latest', () => {
    createComponent({ latest: true });

    expect(findLatestTag().text()).toContain('latest');
  });

  it('should render a yaml badge with a generic tooltip when the configuration is invalid', () => {
    createComponent({ yamlErrors: true });

    expect(findYamlTag().text()).toContain('yaml invalid');
    expect(findYamlTag().attributes('title')).toBe(
      'Pipeline could not be created due to CI/CD configuration problems. Validate the configuration on pipeline editor page for the full list of issues.',
    );
  });

  it('should render an autodevops badge when the config source is Auto DevOps', () => {
    createComponent({ configSource: 'AUTO_DEVOPS_SOURCE' });

    expect(trimText(findAutoDevopsTag().text())).toBe('Auto DevOps');

    expect(findAutoDevopsTagLink().attributes()).toMatchObject({
      href: '/help/topics/autodevops/_index.md',
      target: '_blank',
    });
  });

  it('should render a detached badge when the pipeline is a detached pipeline', () => {
    createComponent({ mergeRequestEventType: 'DETACHED' });

    expect(findDetachedTag().text()).toBe('merge request');
  });

  it('should render error badge when pipeline has a failure reason set', () => {
    createComponent({ failureReason: 'some reason' });

    expect(findFailureTag().text()).toContain('error');
    expect(findFailureTag().attributes('title')).toContain('some reason');
  });

  it('should render scheduled badge when pipeline was triggered by a schedule', () => {
    createComponent({ source: SCHEDULE_ORIGIN });

    expect(findScheduledTag().exists()).toBe(true);
    expect(findScheduledTag().text()).toContain('scheduled');
  });

  it('should render triggered badge when pipeline was triggered by a trigger', () => {
    createComponent({ source: 'trigger' });

    expect(findTriggeredTag().exists()).toBe(true);
    expect(findTriggeredTag().text()).toBe('trigger token');
  });

  describe('fork badge', () => {
    it('does not render the badge when the project is not a fork', () => {
      createComponent();

      expect(findForkTag().exists()).toBe(false);
    });

    it('renders the badge when the project is a fork', () => {
      createComponent({ project: { ...defaultPipeline.project, isForked: true } });

      expect(findForkTag().text()).toBe('fork');
    });
  });

  it('should render the merged results badge when the pipeline is a merged results pipeline', () => {
    createComponent({ mergeRequestEventType: 'MERGED_RESULT' });

    expect(findMergedResultsTag().text()).toBe('merged results');
  });

  it('should not render the merged results badge when the pipeline is not a merged results pipeline', () => {
    createComponent({ mergeRequestEventType: 'DETACHED' });

    expect(findMergedResultsTag().exists()).toBe(false);
  });

  it('should render the branch badge when the pipeline is a branch pipeline', () => {
    createComponent({ type: 'branch' });

    expect(findBranchTag().text()).toBe('branch');
  });

  it('should not render the branch badge when the pipeline is a tag pipeline', () => {
    createComponent({ type: 'tag' });

    expect(findBranchTag().exists()).toBe(false);
  });

  it('should render the tag badge when the pipeline is a tag pipeline', () => {
    createComponent({ type: 'tag' });

    expect(findTagTag().text()).toBe('tag');
  });

  it('should not render the tag badge when the pipeline is a branch pipeline', () => {
    createComponent({ type: 'branch' });

    expect(findTagTag().exists()).toBe(false);
  });

  describe('when the pipeline is a merge train pipeline', () => {
    beforeEach(() => {
      createComponent({ mergeRequestEventType: 'MERGE_TRAIN' });
    });

    it('should render the train badge', () => {
      expect(findTrainTag().text()).toBe('merge train');
    });

    it('should not render the merged results badge', () => {
      expect(findMergedResultsTag().exists()).toBe(false);
    });
  });

  it('should not render the train badge when the pipeline is not a merge train pipeline', () => {
    createComponent({ mergeRequestEventType: 'MERGED_RESULT' });

    expect(findTrainTag().exists()).toBe(false);
  });

  it.each`
    display  | source
    ${true}  | ${API_ORIGIN}
    ${false} | ${SCHEDULE_ORIGIN}
  `(
    'should display the api badge: $display, when the pipeline has a source of $source',
    ({ display, source }) => {
      createComponent({ source });

      if (display) {
        expect(findApiTag().text()).toBe(API_ORIGIN);
      } else {
        expect(findApiTag().exists()).toBe(false);
      }
    },
  );

  it('should render the agent session badge when the pipeline is run from agent', () => {
    createComponent({ source: AGENT_SESSION_ORIGIN });

    expect(findAgentSessionTag().text()).toBe('agent session');
  });
});
