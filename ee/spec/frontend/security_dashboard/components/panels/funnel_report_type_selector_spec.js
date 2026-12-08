import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import FunnelReportTypeSelector from 'ee/security_dashboard/components/panels/funnel_report_type_selector.vue';

describe('FunnelReportTypeSelector', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(FunnelReportTypeSelector, {
      propsData: {
        value: 'SAST',
        reportTypes: ['SAST', 'DEPENDENCY_SCANNING', 'SECRET_DETECTION'],
        ...props,
      },
    });
  };

  const findButtons = () => wrapper.findAllComponents(GlButton);
  const findSecretDetectionButton = () => wrapper.findComponentByTestId('SECRET_DETECTION-button');

  beforeEach(() => {
    createComponent();
  });

  it('renders a button for each report type with its label', () => {
    expect(findButtons().wrappers.map((button) => button.text())).toEqual([
      'SAST',
      'Dependency Scanning',
      'Secret Detection',
    ]);
  });

  it('renders small secondary buttons', () => {
    expect(findSecretDetectionButton().props()).toMatchObject({
      size: 'small',
      category: 'secondary',
    });
  });

  it('marks the button of the selected report type as selected', () => {
    createComponent({ value: 'SECRET_DETECTION' });

    expect(
      findButtons()
        .wrappers.filter((button) => button.props('selected'))
        .map((button) => button.text()),
    ).toEqual(['Secret Detection']);
  });

  it('emits the report type when a button is clicked', () => {
    findSecretDetectionButton().vm.$emit('click');

    expect(wrapper.emitted('input')).toEqual([['SECRET_DETECTION']]);
  });
});
