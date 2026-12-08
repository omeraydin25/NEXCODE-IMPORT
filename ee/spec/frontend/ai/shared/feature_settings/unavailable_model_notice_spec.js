import { GlPopover, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import UnavailableModelNotice from 'ee/ai/shared/feature_settings/unavailable_model_notice.vue';

describe('UnavailableModelNotice', () => {
  let wrapper;

  const findIcon = () => wrapper.findComponentByTestId('unavailable-model-notice-icon');
  const findPopover = () => wrapper.findComponent(GlPopover);
  const findMessage = () => wrapper.findByTestId('unavailable-model-notice');

  beforeEach(() => {
    wrapper = shallowMountExtended(UnavailableModelNotice, {
      propsData: { modelName: 'Claude Sonnet 3.5' },
      stubs: { GlSprintf },
    });
  });

  it('renders a warning icon with an accessible label', () => {
    expect(findIcon().props()).toMatchObject({
      name: 'warning',
      variant: 'warning',
      ariaLabel: 'Selected model no longer available',
    });
  });

  it('makes the icon focusable, so keyboard users can open the popover', () => {
    expect(findIcon().attributes('tabindex')).toBe('0');
  });

  it('attaches the popover to the icon', () => {
    expect(findPopover().props('target')).toBe(findIcon().attributes('id'));
  });

  it('keeps the popover inside the viewport, so it does not cover the icon in small tables', () => {
    expect(findPopover().attributes('boundary')).toBe('viewport');
  });

  it('renders the popover title', () => {
    expect(findPopover().props('title')).toBe('Selected model no longer available');
  });

  it('renders the message with the model name in the popover', () => {
    expect(findMessage().text()).toBe(
      'The model that you had selected for this feature, Claude Sonnet 3.5, is no longer available for this feature. The feature uses the GitLab default model until you select another model.',
    );
  });
});
