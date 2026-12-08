import { GlAlert, GlFormGroup, GlLoadingIcon } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import AnthropicComplianceKeyForm from 'ee/ai/integrations/components/anthropic_compliance_key_form.vue';

const CANCEL_PATH = '/groups/my-group/-/automate/integrations';

describe('AnthropicComplianceKeyForm', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(AnthropicComplianceKeyForm, {
      propsData: { submitText: 'Enable Compliance API', cancelPath: CANCEL_PATH, ...props },
    });
  };

  const findInput = () => wrapper.findByLabelText('API key');
  const findFormGroup = () => wrapper.findComponent(GlFormGroup);
  const findSubmitButton = () => wrapper.findByTestId('anthropic-compliance-key-submit');
  const findSavedKeyNote = () => wrapper.findByTestId('anthropic-compliance-key-saved');
  const submitForm = async () => {
    await wrapper.findByTestId('anthropic-compliance-key-form').trigger('submit');
  };

  describe('when the key is blank', () => {
    beforeEach(async () => {
      createComponent();
      await findInput().setValue('   ');
      await submitForm();
    });

    it('does not submit the key', () => {
      expect(wrapper.emitted('submit')).toBeUndefined();
    });

    it('marks the field as invalid', () => {
      expect(findFormGroup().text()).toContain('Enter a Compliance Access Key.');
      expect(findInput().attributes('aria-invalid')).toBe('true');
    });

    it('clears the error when the key changes', async () => {
      await findInput().setValue('sk-ant-key');

      expect(findInput().attributes('aria-invalid')).toBeUndefined();
    });
  });

  it('puts the field in a Compliance API key card that explains which key to create', () => {
    createComponent();

    expect(wrapper.find('h2').text()).toBe('Compliance API key');
    expect(wrapper.findByTestId('anthropic-compliance-key-description').text()).toContain(
      'Create a Compliance Access Key in Claude with the read:compliance_user_data scope.',
    );
    expect(findInput().attributes('placeholder')).toBe(
      'Paste your Compliance Access Key (sk-ant-...)',
    );
  });

  it('submits the trimmed key', async () => {
    createComponent();
    await findInput().setValue('  sk-ant-key  ');
    await submitForm();

    expect(wrapper.emitted('submit')).toEqual([['sk-ant-key']]);
  });

  it('renders the key as a password field that browsers do not fill with a saved password', () => {
    createComponent();

    expect(findInput().attributes()).toMatchObject({
      type: 'password',
      autocomplete: 'new-password',
    });
  });

  it('shows the error message', () => {
    createComponent({ errorMessage: 'The Compliance Access Key was rejected by Anthropic.' });

    expect(wrapper.findComponent(GlAlert).text()).toBe(
      'The Compliance Access Key was rejected by Anthropic.',
    );
  });

  it('makes the field read-only and shows a loading button while submitting', () => {
    createComponent({ isSubmitting: true });

    expect(findInput().element.readOnly).toBe(true);
    expect(findSubmitButton().findComponent(GlLoadingIcon).exists()).toBe(true);
  });

  it('links Cancel back to the integrations page', () => {
    createComponent();

    expect(wrapper.findByTestId('anthropic-compliance-key-cancel').attributes('href')).toBe(
      CANCEL_PATH,
    );
  });

  it('says the saved key stays until a new one is saved, when replacing a key', () => {
    createComponent({ isReplacing: true });

    expect(findSavedKeyNote().text()).toBe('GitLab keeps the saved key until you save a new one.');
  });

  it('does not mention a saved key when there is none', () => {
    createComponent();

    expect(findSavedKeyNote().exists()).toBe(false);
  });
});
