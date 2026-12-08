import { nextTick } from 'vue';
import MockAdapter from 'axios-mock-adapter';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { visitUrl } from '~/lib/utils/url_utility';
import axios from '~/lib/utils/axios_utils';
import { createAlert } from '~/alert';
import waitForPromises from 'helpers/wait_for_promises';
import { HTTP_STATUS_OK, HTTP_STATUS_BAD_REQUEST } from '~/lib/utils/http_status';
import IdentityVerificationWizard from 'ee/users/identity_verification/components/wizard.vue';
import VerificationStep from 'ee/users/identity_verification/components/verification_step.vue';
import CreditCardVerification from 'ee/users/identity_verification/components/credit_card_verification.vue';
import PhoneVerification from 'ee/users/identity_verification/components/phone_verification.vue';
import EmailVerification from 'ee/users/identity_verification/components/email_verification.vue';
import { I18N_GENERIC_ERROR } from 'ee/users/identity_verification/constants';

jest.mock('~/alert');
jest.mock('~/lib/utils/url_utility', () => {
  const originalModule = jest.requireActual('~/lib/utils/url_utility');

  return {
    ...originalModule,
    visitUrl: jest.fn().mockName('visitUrlMock'),
  };
});

const VERIFICATION_STEPS = [
  { title: 'Credit card verification', index: 0 },
  { title: 'Phone number verification', index: 1 },
  { title: 'Email verification', index: 2 },
];

describe('IdentityVerificationWizard', () => {
  let wrapper;
  let axiosMock;

  const DEFAULT_PROVIDE = {
    verificationStatePath: '/users/identity_verification/verification_state',
    successfulVerificationPath: '/users/identity_verification/success',
    phoneExemptionPath: '/users/identity_verification/toggle_phone_exemption',
    unifiedRegistration: false,
  };

  const verificationStatePath = `${DEFAULT_PROVIDE.verificationStatePath}?no_cache=1`;

  const createComponent = ({ provide } = { provide: {} }) => {
    wrapper = shallowMountExtended(IdentityVerificationWizard, {
      provide: { ...DEFAULT_PROVIDE, ...provide },
    });
  };

  const findSteps = () => wrapper.findAllComponents(VerificationStep);
  const findHeader = () => wrapper.find('h1');

  const buildVerificationStateResponse = (mockState) => ({
    verification_methods: Object.keys(mockState),
    verification_state: mockState,
    methods_requiring_arkose_challenge: [],
  });

  const mockVerificationState = (mockState) => {
    axiosMock
      .onGet(verificationStatePath)
      .replyOnce(HTTP_STATUS_OK, buildVerificationStateResponse(mockState));
  };

  beforeEach(() => {
    axiosMock = new MockAdapter(axios);
  });

  afterEach(() => {
    axiosMock.restore();
    createAlert.mockClear();
  });

  describe('Default', () => {
    beforeEach(async () => {
      mockVerificationState({ credit_card: false, phone: false, email: false });
      createComponent();
      await waitForPromises();
    });

    it('displays the header', () => {
      expect(findHeader().text()).toBe('Help keep GitLab secure');
    });

    it('renders the GitLab logo', () => {
      const logoImage = wrapper.find('img');

      expect(logoImage.exists()).toBe(true);
      expect(logoImage.attributes().alt).toBe('GitLab logo');
    });

    it('renders the correct verification method components in order', () => {
      expect(findSteps()).toHaveLength(3);
      expect(findSteps().at(0).findComponent(CreditCardVerification).exists()).toBe(true);
      expect(findSteps().at(1).findComponent(PhoneVerification).exists()).toBe(true);
      expect(findSteps().at(2).findComponent(EmailVerification).exists()).toBe(true);
    });

    it('renders steps with title, and passing correct total steps', () => {
      VERIFICATION_STEPS.forEach((step, index) => {
        expect(findSteps().at(index).props('title')).toBe(step.title);
        expect(findSteps().at(index).props('totalSteps')).toBe(VERIFICATION_STEPS.length);
        expect(findSteps().at(index).props('stepIndex')).toBe(step.index);
      });
    });

    it('centers the wrapper', () => {
      expect(wrapper.element.classList).toContain('gl-flex');
      expect(wrapper.element.classList).toContain('gl-items-center');
      expect(wrapper.element.classList).toContain('gl-justify-center');
    });

    it('renders the inner container with bordered card styling', () => {
      const innerContainer = wrapper.find('.gl-mt-6.gl-max-w-xl');

      expect(innerContainer.classes()).toEqual(
        expect.arrayContaining(['gl-border', 'gl-grow', 'gl-rounded-lg', 'gl-bg-subtle', 'gl-p-8']),
      );
    });

    it('centers the header', () => {
      expect(wrapper.find('header').classes()).toContain('gl-text-center');
    });
  });

  describe('with unified registration', () => {
    beforeEach(async () => {
      mockVerificationState({ credit_card: false, phone: false, email: false });
      createComponent({ provide: { unifiedRegistration: true } });
      await waitForPromises();
    });

    it('does not render the GitLab logo', () => {
      expect(wrapper.find('img').exists()).toBe(false);
    });

    it('does not center the header', () => {
      expect(wrapper.find('header').classes()).not.toContain('gl-text-center');
    });

    it('does not center the wrapper', () => {
      expect(wrapper.element.classList).not.toContain('gl-items-center');
      expect(wrapper.element.classList).not.toContain('gl-justify-center');
    });
  });

  describe('layout by required verification methods', () => {
    const findSingleStep = () => findSteps().at(0);

    describe('when only email is required', () => {
      beforeEach(async () => {
        mockVerificationState({ email: false });
        createComponent();
        await waitForPromises();
      });

      it('renders the email verification in an unframed step', () => {
        expect(findSteps()).toHaveLength(1);
        expect(findSingleStep().props('framed')).toBe(false);
        expect(findSingleStep().findComponent(EmailVerification).exists()).toBe(true);
      });

      it('marks the step completed and redirects once verified', async () => {
        findSingleStep().findComponent(EmailVerification).vm.$emit('completed');
        await nextTick();

        expect(findSingleStep().props()).toMatchObject({ completed: true, isActive: false });

        jest.runAllTimers();

        expect(visitUrl).toHaveBeenCalledWith(DEFAULT_PROVIDE.successfulVerificationPath);
      });
    });

    describe('when only a non-email method is required', () => {
      beforeEach(async () => {
        mockVerificationState({ phone: false });
        createComponent();
        await waitForPromises();
      });

      it('uses the single-step layout', () => {
        expect(findSteps()).toHaveLength(1);
        expect(findSingleStep().props('framed')).toBe(false);
        expect(findSingleStep().findComponent(PhoneVerification).exists()).toBe(true);
      });

      it('swaps in credit card verification when a phone exemption is granted', async () => {
        axiosMock.onPatch(DEFAULT_PROVIDE.phoneExemptionPath).reply(HTTP_STATUS_OK, {
          verification_methods: ['credit_card'],
          verification_state: { credit_card: false },
        });

        findSingleStep().findComponent(PhoneVerification).vm.$emit('exemption-requested');
        await axios.waitForAll();

        expect(findSteps()).toHaveLength(1);
        expect(findSingleStep().props('framed')).toBe(false);
        expect(findSingleStep().findComponent(PhoneVerification).exists()).toBe(false);
        expect(findSingleStep().findComponent(CreditCardVerification).exists()).toBe(true);
      });

      it('marks the step completed when set-verification-state marks it verified', async () => {
        findSingleStep()
          .findComponent(PhoneVerification)
          .vm.$emit('set-verification-state', buildVerificationStateResponse({ phone: true }));
        await nextTick();

        expect(findSingleStep().props()).toMatchObject({ completed: true, isActive: false });
      });
    });

    describe('when the only method requires an Arkose challenge', () => {
      beforeEach(async () => {
        axiosMock.onGet(verificationStatePath).replyOnce(HTTP_STATUS_OK, {
          ...buildVerificationStateResponse({ phone: false }),
          methods_requiring_arkose_challenge: ['phone'],
        });
        createComponent();
        await waitForPromises();
      });

      it('passes requireChallenge to the single-step component', () => {
        expect(findSingleStep().findComponent(PhoneVerification).props('requireChallenge')).toBe(
          true,
        );
      });
    });

    describe.each`
      description                        | state                                                 | components
      ${'email and phone'}               | ${{ email: false, phone: false }}                     | ${[EmailVerification, PhoneVerification]}
      ${'email and credit card'}         | ${{ email: false, credit_card: false }}               | ${[EmailVerification, CreditCardVerification]}
      ${'email, phone, and credit card'} | ${{ email: false, phone: false, credit_card: false }} | ${[EmailVerification, PhoneVerification, CreditCardVerification]}
    `('when $description are required', ({ state, components }) => {
      beforeEach(async () => {
        mockVerificationState(state);
        createComponent();
        await waitForPromises();
      });

      it('renders a framed step for each method', () => {
        expect(findSteps()).toHaveLength(components.length);

        components.forEach((component, index) => {
          expect(findSteps().at(index).findComponent(component).exists()).toBe(true);
          expect(findSteps().at(index).props('totalSteps')).toBe(components.length);
          expect(findSteps().at(index).props('framed')).toBe(true);
        });
      });
    });
  });

  describe('Verification method components requireChallenge prop', () => {
    beforeEach(async () => {
      const response = {
        ...buildVerificationStateResponse({ email: false, credit_card: false, phone: false }),
        methods_requiring_arkose_challenge: ['credit_card'],
      };

      axiosMock.onGet(verificationStatePath).replyOnce(HTTP_STATUS_OK, response);

      createComponent();
      await waitForPromises();
    });

    it('has the correct value', () => {
      expect(wrapper.findComponent(EmailVerification).props('requireChallenge')).toBeUndefined();
      expect(wrapper.findComponent(CreditCardVerification).props('requireChallenge')).toBe(true);
      expect(wrapper.findComponent(PhoneVerification).props('requireChallenge')).toBe(false);
    });
  });

  describe('Active verification step', () => {
    describe('when all steps are incomplete', () => {
      beforeEach(async () => {
        mockVerificationState({ credit_card: false, phone: false, email: false });
        createComponent();
        await waitForPromises();
      });

      it('is the first step', () => {
        expect(findSteps().at(0).props('isActive')).toBe(true);
        expect(findSteps().at(1).props('isActive')).toBe(false);
      });
    });

    describe('when some steps are complete', () => {
      beforeEach(async () => {
        mockVerificationState({ credit_card: true, phone: false, email: true });
        createComponent();
        await waitForPromises();
      });

      it('shows the incomplete steps at the end', () => {
        expect(findSteps().at(0).props('isActive')).toBe(false);
        expect(findSteps().at(1).props('isActive')).toBe(false);
        expect(findSteps().at(2).props('isActive')).toBe(true);

        expect(findSteps().at(0).props('title')).toBe(VERIFICATION_STEPS[0].title);
        expect(findSteps().at(1).props('title')).toBe(VERIFICATION_STEPS[2].title);
        expect(findSteps().at(2).props('title')).toBe(VERIFICATION_STEPS[1].title);
      });
    });

    describe('when all steps are complete', () => {
      beforeEach(async () => {
        mockVerificationState({ credit_card: true, phone: true, email: true });
        createComponent();
        await waitForPromises();
      });

      it('shows all steps as completed', () => {
        VERIFICATION_STEPS.forEach((step, index) => {
          expect(findSteps().at(index).props('completed')).toBe(true);
          expect(findSteps().at(index).props('completed')).toBe(true);
          expect(findSteps().at(index).props('completed')).toBe(true);
        });
      });
    });
  });

  describe('Progression of active step', () => {
    const expectMethodToBeActive = (activeMethodNumber, stepWrappers) => {
      stepWrappers.forEach((stepWrapper, index) => {
        const shouldBeActive = index + 1 === activeMethodNumber;
        expect(stepWrapper.props('isActive')).toBe(shouldBeActive);
      });
    };

    const expectAllMethodsToBeCompleted = (stepWrappers) => {
      stepWrappers.forEach((stepWrapper) => {
        expect(stepWrapper.props('completed')).toBe(true);
      });
    };

    beforeEach(async () => {
      mockVerificationState({ credit_card: false, phone: false, email: false });
      createComponent();
      await waitForPromises();
    });

    it('goes from first to last one step at a time and redirects after all are completed', async () => {
      const setTimeoutSpy = jest.spyOn(global, 'setTimeout');

      expectMethodToBeActive(1, findSteps().wrappers);

      findSteps().at(0).findComponent(CreditCardVerification).vm.$emit('completed');
      await nextTick();

      expect(setTimeoutSpy).not.toHaveBeenCalled();

      expectMethodToBeActive(2, findSteps().wrappers);

      findSteps().at(1).findComponent(PhoneVerification).vm.$emit('completed');
      await nextTick();

      expectMethodToBeActive(3, findSteps().wrappers);

      findSteps().at(2).findComponent(EmailVerification).vm.$emit('completed');
      await nextTick();

      expectAllMethodsToBeCompleted(findSteps().wrappers);

      jest.runAllTimers();

      expect(setTimeoutSpy).toHaveBeenCalledTimes(1);
      expect(visitUrl).toHaveBeenCalledWith(DEFAULT_PROVIDE.successfulVerificationPath);
    });
  });

  describe('when the `exemption-requested` event is fired from the phone verification step', () => {
    beforeEach(async () => {
      mockVerificationState({ phone: false, email: false });
      createComponent();
      await waitForPromises();
    });

    it('renders the credit card verification step instead of the phone verification step', async () => {
      axiosMock.onPatch(DEFAULT_PROVIDE.phoneExemptionPath).reply(HTTP_STATUS_OK, {
        verification_methods: ['credit_card', 'email'],
        verification_state: { credit_card: false, email: true },
      });

      wrapper.findComponent(PhoneVerification).vm.$emit('exemption-requested');

      await axios.waitForAll();

      expect(wrapper.findComponent(PhoneVerification).exists()).toBe(false);
      expect(wrapper.findComponent(CreditCardVerification).exists()).toBe(true);
    });

    describe('when there is an error requesting a phone exemption', () => {
      it('renders the credit card verification step instead of the phone verification step', async () => {
        axiosMock.onPatch(DEFAULT_PROVIDE.phoneExemptionPath).reply(HTTP_STATUS_BAD_REQUEST, {});

        wrapper.findComponent(PhoneVerification).vm.$emit('exemption-requested');

        await axios.waitForAll();

        expect(createAlert).toHaveBeenCalledWith({
          message: I18N_GENERIC_ERROR,
          captureError: true,
          error: expect.any(Error),
        });
      });
    });
  });

  describe('A verification component emits set-verification-state', () => {
    beforeEach(async () => {
      mockVerificationState({ email: false, phone: false });
      createComponent();
      await waitForPromises();
    });

    it('executes setVerificationState', async () => {
      expect(findSteps().at(0).props('completed')).toBe(false);

      findSteps()
        .at(0)
        .findComponent(EmailVerification)
        .vm.$emit(
          'set-verification-state',
          buildVerificationStateResponse({ email: true, phone: false }),
        );

      await nextTick();

      expect(findSteps().at(0).props('completed')).toBe(true);
    });
  });
});
