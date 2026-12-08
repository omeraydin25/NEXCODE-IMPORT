import { GlBadge } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentStatusBadge from 'ee/ai/shared/widgets/agent_status_badge.vue';

describe('AgentStatusBadge', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(AgentStatusBadge, {
      propsData: {
        status: 'RUNNING',
        humanStatus: 'Running',
        ...props,
      },
    });
  };

  const findBadge = () => wrapper.findComponent(GlBadge);
  const findText = () => wrapper.findByTestId('status-badge-text');
  const findDescription = () => wrapper.findByTestId('status-badge-description');

  describe('when rendered with a human-readable status', () => {
    beforeEach(() => {
      createComponent({ status: 'FINISHED', humanStatus: 'Finished' });
    });

    it('renders it as the badge text', () => {
      expect(findText().text()).toBe('Finished');
    });

    it('hides the badge text from screen readers, since the description replaces it', () => {
      expect(findText().attributes('aria-hidden')).toBe('true');
    });

    it('gives screen readers the status description', () => {
      expect(findDescription().text()).toBe('Finished. The session completed its work.');
      expect(findDescription().classes()).toContain('gl-sr-only');
    });

    it('renders a small icon', () => {
      expect(findBadge().props('iconSize')).toBe('sm');
    });
  });

  describe.each`
    status                           | expectedIcon          | expectedVariant
    ${'CREATED'}                     | ${'status-waiting'}   | ${'neutral'}
    ${'RUNNING'}                     | ${'status-running'}   | ${'info'}
    ${'FINISHED'}                    | ${'status-success'}   | ${'success'}
    ${'PAUSED'}                      | ${'status-paused'}    | ${'neutral'}
    ${'STOPPED'}                     | ${'status-cancelled'} | ${'neutral'}
    ${'INPUT_REQUIRED'}              | ${'status-alert'}     | ${'warning'}
    ${'PLAN_APPROVAL_REQUIRED'}      | ${'status-alert'}     | ${'warning'}
    ${'TOOL_CALL_APPROVAL_REQUIRED'} | ${'status-alert'}     | ${'warning'}
    ${'FAILED'}                      | ${'error'}            | ${'danger'}
  `('when status is $status', ({ status, expectedIcon, expectedVariant }) => {
    beforeEach(() => {
      createComponent({ status });
    });

    it(`renders the ${expectedIcon} icon`, () => {
      expect(findBadge().props('icon')).toBe(expectedIcon);
    });

    it(`renders the ${expectedVariant} variant`, () => {
      expect(findBadge().props('variant')).toBe(expectedVariant);
    });
  });

  describe('when status is unknown', () => {
    beforeEach(() => {
      createComponent({ status: 'SOMETHING_NEW' });
    });

    it('falls back to the unknown icon', () => {
      expect(findBadge().props('icon')).toBe('status-neutral');
    });

    it('falls back to the neutral variant', () => {
      expect(findBadge().props('variant')).toBe('neutral');
    });
  });
});
