import { GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ImproveScanCoverageButton from 'ee/security_configuration/components/improve_scan_coverage_button.vue';
import { SECURITY_ANALYST_AGENT } from 'ee/security_configuration/constants';
import { sendDuoChatCommand, setAgenticMode } from 'ee/ai/utils';

jest.mock('ee/ai/utils');

describe('ImproveScanCoverageButton', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(ImproveScanCoverageButton, {
      propsData: { fullPath: 'my-group/my-subgroup', ...props },
      stubs: { GlButton },
    });
  };

  const findButton = () => wrapper.findComponent(GlButton);

  it('renders the button', () => {
    createComponent();

    expect(findButton().text()).toBe('Improve my coverage');
    expect(findButton().props('icon')).toBe('tanuki-ai');
  });

  it('starts a Security Analyst chat with the coverage prompt for the group when clicked', () => {
    const prompt = 'Improve security scan coverage for the group "my-group/my-subgroup".';
    createComponent();

    findButton().vm.$emit('click');

    expect(setAgenticMode).toHaveBeenCalled();
    expect(sendDuoChatCommand).toHaveBeenCalledWith({
      question: prompt,
      agenticPrompt: prompt,
      resourceId: 'my-group/my-subgroup',
      agent: SECURITY_ANALYST_AGENT,
    });
  });

  it('starts a Security Analyst chat with the coverage prompt for the project when clicked', () => {
    const prompt = 'Improve security scan coverage for the project "my-group/my-project".';
    createComponent({ fullPath: 'my-group/my-project', isProject: true });

    findButton().vm.$emit('click');

    expect(sendDuoChatCommand).toHaveBeenCalledWith({
      question: prompt,
      agenticPrompt: prompt,
      resourceId: 'my-group/my-project',
      agent: SECURITY_ANALYST_AGENT,
    });
  });

  it('switches to agentic mode before sending the command', () => {
    createComponent();

    findButton().vm.$emit('click');

    expect(setAgenticMode.mock.invocationCallOrder[0]).toBeLessThan(
      sendDuoChatCommand.mock.invocationCallOrder[0],
    );
  });
});
