import { GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SoftwareFactoryStage from 'ee/work_items/components/software_factory/software_factory_stage.vue';
import SoftwareFactoryWorkPlan from 'ee/work_items/components/software_factory/software_factory_work_plan.vue';
import {
  STAGE_DEFINITIONS,
  STAGE_STATUS_DONE,
} from 'ee/work_items/components/software_factory/constants';
import { buildStages } from 'ee/work_items/components/software_factory/utils';
import { buildSession } from 'ee_jest/ai/mocks';

const PLACEHOLDER_STAGES = buildStages(STAGE_DEFINITIONS, 'Planning breakdown');

describe('SoftwareFactoryWorkPlan', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(SoftwareFactoryWorkPlan, {
      propsData: { stages: PLACEHOLDER_STAGES, ...props },
      stubs: { GlSprintf },
    });
  };

  const findStages = () => wrapper.findAllComponents(SoftwareFactoryStage);
  const findStage = (key) => findStages().wrappers.find((s) => s.props('stage').key === key);
  const findSummary = () => wrapper.findByTestId('work-plan-summary');
  const findChildItems = () => wrapper.findByTestId('work-plan-child-items');

  it('renders the Progress heading', () => {
    createComponent();

    expect(wrapper.find('h3').text()).toBe('Progress');
  });

  it('renders every stage in order', () => {
    createComponent();

    expect(findStages().wrappers.map((stage) => stage.props('stage'))).toEqual(PLACEHOLDER_STAGES);
  });

  it('hands each stage its own sessions', () => {
    const buildSessions = [buildSession()];
    createComponent({ sessionsByStage: { build: buildSessions } });

    expect(findStage('build').props('sessions')).toEqual(buildSessions);
    expect(findStage('plan').props('sessions')).toEqual([]);
  });

  it('summarizes the progress of the active stage', () => {
    createComponent();

    expect(findSummary().text()).toBe('Plan · 0 of 1 step done');
  });

  it('counts the steps of the active stage that are done', () => {
    createComponent({
      stages: PLACEHOLDER_STAGES.map((stage) =>
        stage.key === 'plan'
          ? { ...stage, steps: stage.steps.map((step, i) => ({ ...step, done: i === 0 })) }
          : stage,
      ),
    });

    expect(findSummary().text()).toBe('Plan · 1 of 1 step done');
  });

  describe('when the active stage has several steps', () => {
    beforeEach(() => {
      createComponent({
        stages: PLACEHOLDER_STAGES.map((stage) =>
          stage.key === 'plan'
            ? { ...stage, steps: [{ ...stage.steps[0], done: true }, { ...stage.steps[0] }] }
            : stage,
        ),
      });
    });

    it('pluralizes the summary', () => {
      expect(findSummary().text()).toBe('Plan · 1 of 2 steps done');
    });
  });

  describe('when no stage is active', () => {
    beforeEach(() => {
      createComponent({
        stages: PLACEHOLDER_STAGES.map((stage) => ({ ...stage, status: STAGE_STATUS_DONE })),
      });
    });

    it('shows no summary', () => {
      expect(findSummary().exists()).toBe(false);
    });
  });

  it('does not point to child items', () => {
    createComponent();

    expect(findChildItems().exists()).toBe(false);
  });

  describe('when the work item has child items', () => {
    beforeEach(() => {
      createComponent({ hasChildItems: true });
    });

    it('renders only the Triage and Plan stages', () => {
      expect(findStages().wrappers.map((stage) => stage.props('stage').key)).toEqual([
        'triage',
        'plan',
      ]);
    });

    it('points to the child items for the rest of the progress', () => {
      expect(findChildItems().text()).toMatchInterpolatedText(
        "Split into tasks · Follow each task's progress in Child items.",
      );
      expect(findChildItems().findComponent(GlLink).attributes('href')).toBe('#childitems');
      expect(findChildItems().findComponent(GlLink).props('variant')).toBe('inline');
    });

    it('still summarizes the progress of the Plan stage', () => {
      expect(findSummary().text()).toBe('Plan · 0 of 1 step done');
    });
  });

  describe('when the work item has child items and is past the Plan stage', () => {
    beforeEach(() => {
      createComponent({
        stages: buildStages(STAGE_DEFINITIONS, 'In dev'),
        hasChildItems: true,
      });
    });

    it('shows no summary', () => {
      expect(findSummary().exists()).toBe(false);
    });
  });
});
