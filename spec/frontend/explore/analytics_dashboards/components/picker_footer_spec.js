import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PickerFooter from '~/explore/analytics_dashboards/components/picker_footer.vue';

describe('PickerFooter', () => {
  let wrapper;

  const createComponent = (slots = {}) => {
    wrapper = shallowMountExtended(PickerFooter, { slots });
  };

  const findDoneButton = () => wrapper.findComponent(GlButton);

  it('renders the text it is given beside the Done button', () => {
    createComponent({ default: '3 slots left' });

    expect(wrapper.text()).toContain('3 slots left');
    expect(findDoneButton().text()).toBe('Done');
  });

  it('renders the Done button without any text', () => {
    createComponent();

    expect(findDoneButton().exists()).toBe(true);
  });

  it('emits done when Done is clicked', () => {
    createComponent();
    findDoneButton().vm.$emit('click');

    expect(wrapper.emitted('done')).toHaveLength(1);
  });
});
