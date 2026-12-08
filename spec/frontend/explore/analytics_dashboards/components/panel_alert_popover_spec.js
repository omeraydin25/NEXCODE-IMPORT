import { GlButton, GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PanelAlertPopover from '~/explore/analytics_dashboards/components/panel_alert_popover.vue';

describe('PanelAlertPopover', () => {
  let wrapper;

  const findRetryButton = () => wrapper.findComponent(GlButton);
  const findAlertMessages = () => wrapper.findByTestId('alert-messages');
  const findLinks = () => wrapper.findAllComponents(GlLink);

  const createWrapper = (props = {}) => {
    wrapper = shallowMountExtended(PanelAlertPopover, {
      propsData: props,
      stubs: { GlSprintf },
    });
  };

  it('renders the description with its link', () => {
    createWrapper({
      description: 'Something went wrong. %{linkStart}Learn more%{linkEnd}.',
      descriptionLink: '/help/docs',
    });

    expect(wrapper.text()).toContain('Something went wrong. Learn more.');
    expect(findLinks().at(0).attributes('href')).toBe('/help/docs');
  });

  it('renders plain and linked messages in order', () => {
    createWrapper({
      messages: [
        'First error',
        { description: 'See %{linkStart}the docs%{linkEnd}', link: '/help/other' },
      ],
    });

    const items = findAlertMessages().findAll('li');

    expect(items).toHaveLength(2);
    expect(items.at(0).text()).toBe('First error');
    expect(items.at(1).text()).toBe('See the docs');
    expect(items.at(1).findComponent(GlLink).attributes('href')).toBe('/help/other');
  });

  it('does not render the message list when there are no messages', () => {
    createWrapper();

    expect(findAlertMessages().exists()).toBe(false);
  });

  it('does not render a retry button by default', () => {
    createWrapper();

    expect(findRetryButton().exists()).toBe(false);
  });

  it('emits retry when the retry button is clicked', () => {
    createWrapper({ canRetry: true });

    findRetryButton().vm.$emit('click');

    expect(findRetryButton().text()).toBe('Retry');
    expect(wrapper.emitted('retry')).toHaveLength(1);
  });
});
