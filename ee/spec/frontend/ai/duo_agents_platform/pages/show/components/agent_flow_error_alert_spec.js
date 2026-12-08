import { GlAlert, GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentFlowErrorAlert from 'ee/ai/duo_agents_platform/pages/show/components/agent_flow_error_alert.vue';

describe('AgentFlowErrorAlert', () => {
  let wrapper;

  const createComponent = ({ lastExecutorUrl = '', ...props } = {}) => {
    wrapper = shallowMountExtended(AgentFlowErrorAlert, {
      propsData: { hasMessages: false, ...props },
      provide: {
        lastExecutorLogUrl: () => lastExecutorUrl,
      },
      stubs: { GlSprintf },
    });
  };

  const findAlert = () => wrapper.findComponent(GlAlert);
  const findLink = () => wrapper.findComponent(GlLink);
  const findCause = () => wrapper.findByTestId('agent-flow-error-cause');
  const findSummary = () => wrapper.findByTestId('agent-flow-error-summary');

  beforeEach(() => {
    createComponent();
  });

  it('renders a dismissible danger alert', () => {
    expect(findAlert().props()).toMatchObject({ variant: 'danger', dismissible: true });
  });

  describe.each`
    hasMessages | expectedTitle                | expectedDescription
    ${false}    | ${'Session failed to start'} | ${'This session encountered an error before any messages were recorded.'}
    ${true}     | ${'Session failed'}          | ${'This session started but failed before completing.'}
  `('when hasMessages=$hasMessages', ({ hasMessages, expectedTitle, expectedDescription }) => {
    beforeEach(() => createComponent({ hasMessages }));

    it(`shows title "${expectedTitle}"`, () => {
      expect(findAlert().props('title')).toBe(expectedTitle);
    });

    it('shows the correct description', () => {
      expect(findAlert().text()).toContain(expectedDescription);
    });
  });

  describe('when there is a failure cause', () => {
    beforeEach(() => {
      createComponent({ hasMessages: true, failureCause: 'The model was unavailable' });
    });

    it('shows "Stopped." with the cause, ending in a period, instead of the default description', () => {
      expect(findCause().text()).toBe('Stopped. The model was unavailable.');
      expect(findAlert().text()).not.toContain('This session started but failed');
    });
  });

  describe('when the failure cause has an apostrophe', () => {
    it('renders it as typed', () => {
      createComponent({ hasMessages: true, failureCause: "The token couldn't be used" });

      expect(findCause().text()).toBe("Stopped. The token couldn't be used.");
    });
  });

  describe('when there is a failure cause and a summary', () => {
    beforeEach(() => {
      createComponent({
        hasMessages: true,
        failureCause: 'The model was unavailable',
        errorSummary: 'The session ran out of time',
      });
    });

    it('shows the cause followed by the summary, without the default description', () => {
      expect(findCause().text()).toBe('Stopped. The model was unavailable.');
      expect(findSummary().text()).toBe('The session ran out of time');
      expect(findAlert().text()).not.toContain('This session started but failed');
    });
  });

  describe('when there is a summary but no failure cause', () => {
    beforeEach(() => {
      createComponent({
        hasMessages: true,
        failureCause: '',
        errorSummary: 'The session ran out of time',
        lastExecutorUrl: 'https://gitlab.com/jobs/123',
      });
    });

    it('shows the summary instead of the default description', () => {
      expect(findAlert().text()).toBe('The session ran out of time');
      expect(findCause().exists()).toBe(false);
    });

    it('does not show the job link', () => {
      expect(findLink().exists()).toBe(false);
    });
  });

  describe('when there is neither a failure cause nor a summary', () => {
    beforeEach(() => {
      createComponent({
        hasMessages: true,
        failureCause: '',
        errorSummary: '',
        lastExecutorUrl: 'https://gitlab.com/jobs/123',
      });
    });

    it('shows the default description and the job link', () => {
      expect(findAlert().text()).toContain('This session started but failed');
      expect(findCause().exists()).toBe(false);
      expect(findLink().attributes('href')).toBe('https://gitlab.com/jobs/123');
    });
  });

  it('shows the job link when hasMessages and lastExecutorUrl are provided', () => {
    createComponent({ hasMessages: true, lastExecutorUrl: 'https://gitlab.com/jobs/123' });

    expect(findLink().attributes()).toMatchObject({
      href: 'https://gitlab.com/jobs/123',
      target: '_blank',
    });
  });

  it('does not show the job link when lastExecutorUrl is absent', () => {
    createComponent({ hasMessages: true });

    expect(findLink().exists()).toBe(false);
  });

  it('emits "dismiss" when the alert is dismissed', () => {
    findAlert().vm.$emit('dismiss');

    expect(wrapper.emitted('dismiss')).toHaveLength(1);
  });
});
