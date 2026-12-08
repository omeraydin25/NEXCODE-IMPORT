import { merge, pickBy, isUndefined } from 'lodash-es';
import AxiosMockAdapter from 'axios-mock-adapter';
import { GlLoadingIcon, GlModal } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';

import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { createAlert } from '~/alert';
import ScimToken from 'ee/saml_providers/scim_token/components/scim_token.vue';
import InputCopyToggleVisibility from '~/vue_shared/components/input_copy_toggle_visibility/input_copy_toggle_visibility.vue';

jest.mock('~/alert');

let wrapper;
let axiosMock;

const defaultProvide = {
  initialEndpointUrl: undefined,
  generateTokenPath: '/groups/saml-test/-/scim_oauth',
  samlProviderEnabled: true,
};

const mockApiResponse = {
  scim_api_url: 'https://foo.bar/api/scim/v2/groups/saml-test',
  scim_token: 'quL51_RR49CcHpjxJN_S', // gitleaks:allow
};

const createComponent = (options = {}) => {
  wrapper = mountExtended(
    ScimToken,
    merge(
      {},
      {
        provide: defaultProvide,
      },
      options,
      {
        stubs: {
          InputCopyToggleVisibility: true,
        },
      },
    ),
  );
};

const findGenerateTokenButton = () =>
  wrapper.findByRole('button', { name: 'Generate a SCIM token' });
const findResetItButton = () => wrapper.findByRole('button', { name: 'reset it' });
const resetAndConfirm = async () => {
  await findResetItButton().trigger('click');
  wrapper.findComponent(GlModal).vm.$emit('primary');
};

const expectLoadingIconExists = () => {
  expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(true);
  expect(wrapper.findByTestId('content-container').classes()).toContain('gl-invisible');
};
const expectInputRenderedWithProps = (input, props) => {
  const {
    formInputGroupProps,
    value,
    copyButtonTitle,
    showToggleVisibilityButton,
    showCopyButton,
    readonly,
    label,
    labelFor,
  } = props;

  expect(input.props()).toMatchObject(
    pickBy(
      {
        formInputGroupProps,
        value,
        copyButtonTitle,
        showToggleVisibilityButton,
        showCopyButton,
        readonly,
      },
      !isUndefined,
    ),
  );

  expect(input.attributes()).toMatchObject({
    label,
    'label-for': labelFor,
  });
};

const itShowsLoadingIconThenDisplaysInputs = () => {
  it('shows loading icon then displays token in hidden state and SCIM API endpoint URL', async () => {
    // FIXME(vitallium): Resolve after migrating to Jest modern fake timers implementation
    // expectLoadingIconExists();

    await waitForPromises();

    const [tokenInput, apiEndpointInput] =
      wrapper.findAllComponents(InputCopyToggleVisibility).wrappers;

    expectInputRenderedWithProps(tokenInput, {
      formInputGroupProps: { id: ScimToken.tokenInputId, class: 'gl-form-input-xl' },
      value: mockApiResponse.scim_token,
      copyButtonTitle: 'Copy SCIM token',
      showToggleVisibilityButton: true,
      showCopyButton: true,
      readonly: true,
      label: 'Your SCIM token',
      labelFor: ScimToken.tokenInputId,
    });

    expect(
      wrapper
        .findByText("Make sure you save this token — you won't be able to access it again.")
        .exists(),
    ).toBe(true);

    expectInputRenderedWithProps(apiEndpointInput, {
      formInputGroupProps: { id: ScimToken.endpointUrlInputId, class: 'gl-form-input-xl' },
      value: mockApiResponse.scim_api_url,
      copyButtonTitle: 'Copy SCIM API endpoint URL',
      showToggleVisibilityButton: false,
      readonly: true,
      label: 'SCIM API endpoint URL',
      labelFor: ScimToken.endpointUrlInputId,
    });
  });
};
const itShowsLoadingIconThenCallsCreateAlert = (expectedErrorMessage) => {
  it('shows loading icon then calls `createAlert`', async () => {
    expectLoadingIconExists();

    await waitForPromises();

    expect(createAlert).toHaveBeenCalledWith({
      message: expectedErrorMessage,
      captureError: true,
      error: expect.any(Error),
    });
  });
};

beforeEach(() => {
  axiosMock = new AxiosMockAdapter(axios);
});

afterEach(() => {
  axiosMock.restore();
});

describe('when the SAML provider is not enabled', () => {
  describe('and no token has been generated', () => {
    beforeEach(() => {
      createComponent({ provide: { samlProviderEnabled: false } });
    });

    it('shows an explanatory message instead of the token controls', () => {
      expect(wrapper.findByTestId('saml-provider-disabled-no-token-message').text()).toBe(
        'SCIM provisioning requires SAML to be enabled. Enable SAML to generate a SCIM token.',
      );
      expect(findGenerateTokenButton().exists()).toBe(false);
    });
  });

  describe('and a token already exists', () => {
    const initialEndpointUrl = 'https://foo.bar/api/scim/v2/groups/saml-test';

    beforeEach(() => {
      createComponent({ provide: { samlProviderEnabled: false, initialEndpointUrl } });
    });

    it('still shows the existing token, with a warning that SAML is disabled', () => {
      expect(wrapper.findByTestId('saml-provider-disabled-with-token-alert').text()).toBe(
        'SAML is disabled. The SCIM token below is still active, and you can reset it without re-enabling SAML.',
      );
      expect(wrapper.findByTestId('content-container').exists()).toBe(true);
      expect(wrapper.findByTestId('saml-provider-disabled-no-token-message').exists()).toBe(false);
    });
  });
});

describe('when token has not been generated', () => {
  beforeEach(() => {
    createComponent();
  });

  it('displays message and button to generate token', () => {
    expect(
      wrapper
        .findByText(
          'Generate a SCIM token to set up your System for Cross-Domain Identity Management.',
        )
        .exists(),
    ).toBe(true);
    expect(findGenerateTokenButton().exists()).toBe(true);
  });

  describe('when `Generate a SCIM token` button is clicked', () => {
    describe('when API request is successful', () => {
      beforeEach(async () => {
        axiosMock.onPost(defaultProvide.generateTokenPath).reply(HTTP_STATUS_OK, mockApiResponse);

        await findGenerateTokenButton().trigger('click');
      });

      itShowsLoadingIconThenDisplaysInputs();
    });

    describe('when API request is not successful', () => {
      beforeEach(async () => {
        axiosMock.onPost(defaultProvide.generateTokenPath).networkError();

        await findGenerateTokenButton().trigger('click');
      });

      itShowsLoadingIconThenCallsCreateAlert(
        'An error occurred generating your SCIM token. Please try again.',
      );
    });
  });
});

describe('when token has been generated but needs to be reset', () => {
  const initialEndpointUrl = 'https://foo.bar/api/scim/v2/groups/saml-test';

  beforeEach(() => {
    createComponent({
      provide: {
        initialEndpointUrl,
      },
    });
  });

  it('displays message and reset link', () => {
    expect(
      wrapper
        .findByText(
          'The SCIM token is now hidden. To see the value of the token again, you need to',
          { exact: false },
        )
        .exists(),
    ).toBe(true);

    expect(wrapper.findByRole('button', { name: 'reset it' }).exists()).toBe(true);
  });

  it('displays hidden token and SCIM API endpoint URL', () => {
    const [tokenInput, apiEndpointInput] =
      wrapper.findAllComponents(InputCopyToggleVisibility).wrappers;

    expectInputRenderedWithProps(tokenInput, {
      formInputGroupProps: { id: ScimToken.tokenInputId, class: 'gl-form-input-xl' },
      value: '********************',
      showToggleVisibilityButton: false,
      showCopyButton: false,
      readonly: true,
      label: 'Your SCIM token',
      labelFor: ScimToken.tokenInputId,
    });

    expectInputRenderedWithProps(apiEndpointInput, {
      formInputGroupProps: { id: ScimToken.endpointUrlInputId, class: 'gl-form-input-xl' },
      value: initialEndpointUrl,
      copyButtonTitle: 'Copy SCIM API endpoint URL',
      showToggleVisibilityButton: false,
      readonly: true,
      label: 'SCIM API endpoint URL',
      labelFor: ScimToken.endpointUrlInputId,
    });
  });

  describe('when `reset it` button is clicked', () => {
    describe('when API request is successful', () => {
      beforeEach(() => {
        axiosMock.onPost(defaultProvide.generateTokenPath).reply(HTTP_STATUS_OK, mockApiResponse);

        resetAndConfirm();
      });

      itShowsLoadingIconThenDisplaysInputs();
    });

    describe('when API request is not successful', () => {
      beforeEach(() => {
        axiosMock.onPost(defaultProvide.initialEndpointUrl).networkError();

        resetAndConfirm();
      });

      itShowsLoadingIconThenCallsCreateAlert(
        'An error occurred resetting your SCIM token. Please try again.',
      );
    });
  });
});
