import { GlBadge, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import MrWidget from '~/vue_merge_request_widget/components/widget/widget.vue';
import RiskAssessmentWidget from 'ee/vue_merge_request_widget/widgets/risk_assessment/index.vue';
import RiskNextSteps from 'ee/vue_merge_request_widget/widgets/risk_assessment/components/risk_next_steps.vue';
import SeverityMeter from 'ee/vue_shared/components/severity_meter/severity_meter.vue';
import { makeArea, makeRiskAssessment } from './mock_data';

describe('RiskAssessmentWidget', () => {
  let wrapper;

  const createComponent = ({ riskAssessment = makeRiskAssessment(), ...props } = {}) => {
    wrapper = shallowMountExtended(RiskAssessmentWidget, {
      propsData: { riskAssessment, ...props },
      stubs: { MrWidget, GlSprintf },
    });
  };

  const findWidget = () => wrapper.findComponent(MrWidget);
  const findMeter = () => wrapper.findComponent(SeverityMeter);
  const findRetry = () => wrapper.findComponentByTestId('risk-retry');
  const summaryText = () => wrapper.findByTestId('risk-summary').text().replace(/\s+/g, ' ');

  it('summarizes a full assessment with its level, coverage and next step', () => {
    createComponent();

    expect(summaryText()).toBe('Risk assessment: High');
    expect(findMeter().props()).toMatchObject({ severity: 'HIGH', label: 'Risk level: High' });
    expect(wrapper.text()).toContain('3 of 3 files assessed');
    expect(wrapper.findComponent(RiskNextSteps).props('steps')).toEqual([
      'Get a second reviewer for the High areas.',
    ]);
    expect(wrapper.findAllComponents(GlBadge)).toHaveLength(0);
    expect(findWidget().props('statusIconName')).toBe('success');
  });

  it('flags a partial assessment and skipped areas in the summary', () => {
    createComponent({
      riskAssessment: makeRiskAssessment({
        assessedFilesCount: 2,
        areaResults: [makeArea(), makeArea({ name: 'bad', status: 'SKIPPED' })],
      }),
    });

    expect(summaryText()).toBe('Risk assessment: High for the assessed files');
    expect(wrapper.findAllComponents(GlBadge).wrappers.map((badge) => badge.text())).toEqual([
      '1 file not assessed',
      '1 area skipped',
    ]);
  });

  it('shows the running state without details', () => {
    createComponent({ riskAssessment: makeRiskAssessment({ status: 'RUNNING', riskLevel: null }) });

    expect(summaryText()).toBe('Risk assessment: Assessing...');
    expect(wrapper.text()).toContain('GitLab Duo is assessing the latest commits.');
    expect(findMeter().props('loading')).toBe(true);
  });

  describe('when the assessment failed', () => {
    const failed = makeRiskAssessment({ status: 'FAILED', riskLevel: null });

    it('offers a retry that asks for a refresh when the user can run the flow', () => {
      createComponent({ riskAssessment: failed, canRefresh: true, isSubmitting: true });

      expect(summaryText()).toBe('Risk assessment: Unavailable');
      expect(findRetry().props('loading')).toBe(true);

      findRetry().vm.$emit('click');

      expect(wrapper.emitted('refresh')).toHaveLength(1);
    });

    it('offers no retry when the user cannot run the flow', () => {
      createComponent({ riskAssessment: failed });

      expect(findRetry().exists()).toBe(false);
    });
  });

  it('passes the load error to the widget framework', () => {
    createComponent({ riskAssessment: null, hasError: true });

    expect(findWidget().props()).toMatchObject({
      hasError: true,
      errorText: 'Failed to load the risk assessment',
    });
  });
});
