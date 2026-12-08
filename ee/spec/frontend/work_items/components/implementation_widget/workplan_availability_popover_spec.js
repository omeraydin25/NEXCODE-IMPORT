import { GlLink, GlPopover } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import WorkplanAvailabilityPopover from 'ee/work_items/components/implementation_widget/workplan_availability_popover.vue';

describe('WorkplanAvailabilityPopover', () => {
  let wrapper;
  let target;
  const reason = "Workplan generation isn't turned on for this project.";

  const createComponent = (props = {}) => {
    wrapper = mountExtended(WorkplanAvailabilityPopover, {
      propsData: { target: () => target, reason, ...props },
      stubs: { GlLink, GlPopover: true },
      attachTo: document.body,
    });
  };

  beforeEach(() => {
    target = document.createElement('button');
    document.body.appendChild(target);
  });

  afterEach(() => {
    target.remove();
  });

  it('opens below its trigger by default', () => {
    createComponent();

    expect(wrapper.findComponent(GlPopover).attributes('placement')).toBe('bottom');
  });

  it('opens in the given placement', () => {
    createComponent({ placement: 'left' });

    expect(wrapper.findComponent(GlPopover).attributes('placement')).toBe('left');
  });

  describe('with the default props', () => {
    beforeEach(() => {
      createComponent();
    });

    it('explains the restriction and links to the workplan documentation', () => {
      const link = wrapper.findComponent(GlLink);

      expect(wrapper.text()).toMatchInterpolatedText(`${reason} Learn more.`);
      expect(link.attributes('href')).toBe(
        '/help/user/work_items/workplan#set-up-workplan-generation',
      );
      expect(link.props('variant')).toBe('inline');
    });

    it('positions the popover against the viewport, so a menu does not confine it', () => {
      expect(wrapper.findComponent(GlPopover).attributes('boundary')).toBe('viewport');
    });

    it('keeps the popover next to its trigger in the document tab order', () => {
      expect(wrapper.findComponent(GlPopover).attributes('container')).toBe(
        wrapper.attributes('id'),
      );
    });
  });
});
