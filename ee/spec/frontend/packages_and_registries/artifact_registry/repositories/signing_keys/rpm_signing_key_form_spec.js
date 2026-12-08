import { GlFormGroup, GlFormRadioGroup } from '@gitlab/ui';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import ErrorsAlert from '~/vue_shared/components/errors_alert.vue';
import RpmSigningKeyForm from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/rpm_signing_key_form.vue';
import createRpmSigningKeyMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/create_rpm_signing_key.mutation.graphql';
import { mockCreateRpmSigningKeyResponse, mockRpmSigningKey } from '../../mock_data';

Vue.use(VueApollo);

const graphQLError = (extensions) => ({
  errors: [{ message: 'The Artifact Registry service is unavailable.', extensions }],
});

describe('ArtifactRegistryRpmSigningKeyForm', () => {
  let wrapper;
  let mutationHandler;
  const toast = { show: jest.fn() };

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(mockCreateRpmSigningKeyResponse()),
  } = {}) => {
    mutationHandler = handler;

    wrapper = mountExtended(RpmSigningKeyForm, {
      apolloProvider: createMockApollo([[createRpmSigningKeyMutation, mutationHandler]]),
      mocks: { $toast: toast },
      attachTo: document.body,
    });
  };

  const findNameInput = () => wrapper.findByTestId('rpm-signing-key-name');
  const findNameGroup = () => wrapper.findAllComponents(GlFormGroup).at(0);
  const findAlgorithm = () => wrapper.findComponent(GlFormRadioGroup);
  const findSubmit = () => wrapper.findComponentByTestId('rpm-signing-key-submit');
  const findCancel = () => wrapper.findComponentByTestId('rpm-signing-key-cancel');
  const findError = () => wrapper.findByTestId('rpm-signing-key-form-error');

  const submitName = async (name, { wait = true } = {}) => {
    await findNameInput().setValue(name);
    await wrapper.findByTestId('rpm-signing-key-form').trigger('submit');
    if (wait) await waitForPromises();
  };

  it('focuses the name input when it opens', () => {
    createComponent();

    expect(document.activeElement).toBe(findNameInput().element);
  });

  it('selects RSA 3072', () => {
    createComponent();

    expect(findAlgorithm().props('checked')).toBe('RSA3072');
  });

  it('emits cancel when Cancel is pressed', async () => {
    createComponent();

    await findCancel().trigger('click');

    expect(wrapper.emitted('cancel')).toEqual([[]]);
  });

  it('emits cancel on Escape, and keeps Escape from the panel', async () => {
    const outside = jest.fn();
    document.addEventListener('keydown', outside);
    createComponent();

    await findNameInput().trigger('keydown.esc');
    document.removeEventListener('keydown', outside);

    expect(wrapper.emitted('cancel')).toEqual([[]]);
    expect(outside).not.toHaveBeenCalled();
  });

  describe('name validation', () => {
    it.each`
      name              | message
      ${''}             | ${'Name is required.'}
      ${'Release'}      | ${'Use only lowercase letters, numbers, hyphens (-), and underscores (_).'}
      ${'a'.repeat(65)} | ${'Name cannot be longer than 64 characters.'}
    `('rejects "$name" without calling the mutation', async ({ name, message }) => {
      createComponent();

      await submitName(name);

      expect(findNameGroup().props('state')).toBe(false);
      expect(findNameGroup().text()).toContain(message);
      expect(document.activeElement).toBe(findNameInput().element);
      expect(mutationHandler).not.toHaveBeenCalled();
    });

    it.each(['release-key_2', 'a'.repeat(64)])('accepts "%s"', async (name) => {
      createComponent();

      await submitName(name);

      expect(findNameGroup().props('state')).toBe(null);
      expect(mutationHandler).toHaveBeenCalled();
    });
  });

  describe('when the key is created', () => {
    beforeEach(async () => {
      createComponent();
      await findAlgorithm().vm.$emit('input', 'RSA4096');
      await submitName('release-key');
    });

    it('calls the mutation with the name and algorithm', () => {
      expect(mutationHandler).toHaveBeenCalledWith({
        input: { name: 'release-key', algorithm: 'RSA4096' },
      });
    });

    it('emits created with the key', () => {
      expect(wrapper.emitted('created')).toEqual([[expect.objectContaining(mockRpmSigningKey())]]);
    });

    it('announces the new key', () => {
      expect(toast.show).toHaveBeenCalledWith('Signing key release-key added.');
    });
  });

  describe('while the key is created', () => {
    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockReturnValue(new Promise(() => {})) });
      await submitName('release-key', { wait: false });
    });

    it('shows the loading state', () => {
      expect(findSubmit().props('loading')).toBe(true);
      expect(findCancel().props('disabled')).toBe(true);
    });

    it('ignores Escape', async () => {
      await findNameInput().trigger('keydown.esc');

      expect(wrapper.emitted('cancel')).toBeUndefined();
    });

    it('ignores another submit', async () => {
      await waitForPromises();
      await wrapper.findByTestId('rpm-signing-key-form').trigger('submit');
      await waitForPromises();

      expect(mutationHandler).toHaveBeenCalledTimes(1);
    });
  });

  describe('when the key cannot be created', () => {
    it.each`
      case                                       | response                                                                                           | message
      ${'Artifact Registry refuses it'}          | ${mockCreateRpmSigningKeyResponse({ signingKey: null, errors: ['Name has already been taken.'] })} | ${'Name has already been taken.'}
      ${'the request carries retry_after'}       | ${graphQLError({ retry_after: 30 })}                                                               | ${'The signing key could not be added. Try again in 30 seconds.'}
      ${'retry_after is one second'}             | ${graphQLError({ retry_after: 1 })}                                                                | ${'The signing key could not be added. Try again in 1 second.'}
      ${'the request fails without retry_after'} | ${graphQLError({ request_id: 'abc' })}                                                             | ${'The signing key could not be added.'}
      ${'the result is null'}                    | ${{ data: { createSigningKey: null } }}                                                            | ${'The signing key could not be added.'}
      ${'the result has no key and no errors'}   | ${mockCreateRpmSigningKeyResponse({ signingKey: null })}                                           | ${'The signing key could not be added.'}
    `('shows an error and keeps the input when $case', async ({ response, message }) => {
      createComponent({ handler: jest.fn().mockResolvedValue(response) });

      await submitName('release-key');

      expect(findError().text()).toBe(message);
      expect(findNameInput().element.value).toBe('release-key');
      expect(findSubmit().props('loading')).toBe(false);
      expect(wrapper.emitted('created')).toBeUndefined();
      expect(toast.show).not.toHaveBeenCalled();
    });

    it('clears the error and focuses the name when the error is dismissed', async () => {
      createComponent({ handler: jest.fn().mockRejectedValue(new Error('Network error')) });
      await submitName('release-key');
      findSubmit().element.focus();

      expect(findError().exists()).toBe(true);

      await wrapper.findComponent(ErrorsAlert).vm.$emit('dismiss');

      expect(findError().exists()).toBe(false);
      expect(document.activeElement).toBe(findNameInput().element);
    });
  });
});
