import { nextTick } from 'vue';
import MockAdapter from 'axios-mock-adapter';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import axios from '~/lib/utils/axios_utils';
import { buildApiUrl } from '~/api/api_utils';
import {
  HTTP_STATUS_CREATED,
  HTTP_STATUS_UNPROCESSABLE_ENTITY,
  HTTP_STATUS_TOO_MANY_REQUESTS,
  HTTP_STATUS_INTERNAL_SERVER_ERROR,
} from '~/lib/utils/http_status';
import { captureException } from '~/sentry/sentry_browser_wrapper';
import OfflineTransferImportApp from '~/import/offline_transfer/import/app.vue';
import FormStepper from '~/import/offline_transfer/components/form_stepper.vue';
import ImportConfigTab from '~/import/offline_transfer/import/import_config_tab.vue';
import ReviewImportTab from '~/import/offline_transfer/import/review_import_tab.vue';
import SelectDestinationTab from '~/import/offline_transfer/import/select_destination_tab.vue';
import { mockGroups } from '../mock_data';

jest.mock('~/sentry/sentry_browser_wrapper');

describe('OfflineTransferImportApp', () => {
  let wrapper;

  const createComponent = ({ mountFn = shallowMountExtended } = {}) => {
    wrapper = mountFn(OfflineTransferImportApp);
  };

  const existingGroup = 'existing_group';
  const [parentGroup] = mockGroups;
  const validStorageConfig = {
    accessKeyId: 'MYACCESSKEY',
    secretAccessKey: 'mySecretKey',
    region: 'us-east-1',
    bucketName: 'my-bucket',
    pathStyle: false,
    exportPrefix: 'my-export',
  };
  const findFormStepper = () => wrapper.findComponent(FormStepper);
  const findSelectDestinationTab = () => wrapper.findComponent(SelectDestinationTab);
  const findImportConfigTab = () => wrapper.findComponent(ImportConfigTab);
  const findReviewTab = () => wrapper.findComponent(ReviewImportTab);

  beforeEach(() => {
    createComponent();
  });

  describe('passes to FormStepper', () => {
    it('the correct steps', () => {
      expect(findFormStepper().props('steps')).toStrictEqual([
        'Select destination',
        'Configure',
        'Import',
      ]);
    });

    it('the correct completion button text', () => {
      expect(findFormStepper().props('completionButtonText')).toBe('Start import');
    });

    it('validateStep as a function', () => {
      expect(findFormStepper().props('validateStep')).toBeInstanceOf(Function);
    });

    it('isFormComplete as false', () => {
      expect(findFormStepper().props('isFormComplete')).toBe(false);
    });
  });

  describe('select destination tab', () => {
    it('is passed `top-level` as the initial import destination', () => {
      expect(findSelectDestinationTab().props('destinationSelection')).toEqual({
        type: 'top_level',
        parentGroup: null,
      });
    });

    it('is passed the updated selection back down after the tab emits destination-input', async () => {
      const selection = { type: existingGroup, parentGroup };
      findSelectDestinationTab().vm.$emit('destination-input', selection);
      await nextTick();

      expect(findSelectDestinationTab().props('destinationSelection')).toEqual(selection);
    });

    describe('validation', () => {
      const setDestination = async (selection) => {
        findSelectDestinationTab().vm.$emit('destination-input', selection);
        await nextTick();
      };

      it('passes with the default top-level destination', () => {
        expect(findFormStepper().props('validateStep')(0)).toBe(true);
      });

      it('fails when an existing group is chosen without a parent', async () => {
        await setDestination({ type: existingGroup, parentGroup: null });

        expect(findFormStepper().props('validateStep')(0)).toBe(false);
      });

      it('passes once a parent group is chosen', async () => {
        await setDestination({ type: existingGroup, parentGroup });

        expect(findFormStepper().props('validateStep')(0)).toBe(true);
      });

      it('registers as validationAttempted when step validation fails', async () => {
        findFormStepper().vm.$emit('validation-failed', 0);
        await nextTick();

        expect(findSelectDestinationTab().props('validationAttempted')).toBe(true);
      });

      it('clears after the corrected step is left', async () => {
        findFormStepper().vm.$emit('validation-failed', 0);
        await nextTick();
        findFormStepper().vm.$emit('stepped-forward', { previousTabIndex: 0 });
        await nextTick();

        expect(findSelectDestinationTab().props('validationAttempted')).toBe(false);
      });
    });
  });

  describe('configure tab', () => {
    const setStorageConfig = async (config) => {
      findImportConfigTab().vm.$emit('storage-input', config);
      await nextTick();
    };

    it('receives an empty initial AWS storage config', () => {
      expect(findImportConfigTab().props('storageConfig')).toEqual({
        accessKeyId: '',
        secretAccessKey: '',
        region: '',
        bucketName: '',
        pathStyle: false,
        exportPrefix: '',
      });
    });

    it('receives the updated storage config back down after the tab emits storage-input', async () => {
      await setStorageConfig(validStorageConfig);

      expect(findImportConfigTab().props('storageConfig')).toEqual(validStorageConfig);
    });

    describe('validation', () => {
      it('fails with an empty initial storage config', () => {
        expect(findFormStepper().props('validateStep')(1)).toBe(false);
      });

      it('fails when the storage config has no export prefix', async () => {
        await setStorageConfig({ ...validStorageConfig, exportPrefix: '' });

        expect(findFormStepper().props('validateStep')(1)).toBe(false);
      });

      it('passes with a complete storage config', async () => {
        await setStorageConfig(validStorageConfig);

        expect(findFormStepper().props('validateStep')(1)).toBe(true);
      });

      it('registers as validationAttempted when step validation fails', async () => {
        findFormStepper().vm.$emit('validation-failed', 1);
        await nextTick();

        expect(findImportConfigTab().props('validationAttempted')).toBe(true);
      });

      it('clears after the corrected step is left', async () => {
        findFormStepper().vm.$emit('validation-failed', 1);
        await nextTick();
        findFormStepper().vm.$emit('stepped-forward', { previousTabIndex: 1 });
        await nextTick();

        expect(findImportConfigTab().props('validationAttempted')).toBe(false);
      });
    });
  });

  describe('review tab', () => {
    it('renders the review heading', () => {
      expect(wrapper.find('h2.gl-heading-3').text()).toBe('Review and import');
    });

    it('receives the current destination and storage config', async () => {
      const selection = { type: existingGroup, parentGroup };
      findSelectDestinationTab().vm.$emit('destination-input', selection);
      findImportConfigTab().vm.$emit('storage-input', validStorageConfig);
      await nextTick();

      expect(findReviewTab().props()).toMatchObject({
        destinationConfig: selection,
        storageConfig: validStorageConfig,
        hasSubmitSucceeded: false,
        submissionError: '',
      });
    });

    it('always passes step validation', () => {
      expect(findFormStepper().props('validateStep')(2)).toBe(true);
    });
  });

  describe('form submission', () => {
    let mock;

    const submitUrl = buildApiUrl('/api/:version/offline_imports');

    const storagePayload = {
      bucket: 'my-bucket',
      export_prefix: 'my-export',
      aws_s3_configuration: {
        aws_access_key_id: 'MYACCESSKEY',
        aws_secret_access_key: 'mySecretKey',
        region: 'us-east-1',
        path_style: false,
      },
    };

    const submitForm = async () => {
      findFormStepper().vm.$emit('complete');
      await waitForPromises();
    };

    beforeEach(() => {
      mock = new MockAdapter(axios);
      findImportConfigTab().vm.$emit('storage-input', validStorageConfig);
    });

    afterEach(() => {
      mock.restore();
    });

    describe('payload', () => {
      beforeEach(() => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_CREATED, {});
      });

      it('trims whitespace from the storage config values', async () => {
        findImportConfigTab().vm.$emit('storage-input', {
          accessKeyId: ' fake-key ',
          secretAccessKey: ' fake-secret-key ',
          region: ' us-east-10 ',
          bucketName: ' my-bucket ',
          pathStyle: false,
          exportPrefix: ' my-export ',
        });
        await submitForm();

        expect(JSON.parse(mock.history.post[0].data)).toEqual({
          bucket: 'my-bucket',
          export_prefix: 'my-export',
          aws_s3_configuration: {
            aws_access_key_id: 'fake-key',
            aws_secret_access_key: 'fake-secret-key',
            region: 'us-east-10',
            path_style: false,
          },
          import_all: { destination_namespace: '' },
        });
      });

      it('is correct when request is for top-level imports', async () => {
        await submitForm();

        expect(JSON.parse(mock.history.post[0].data)).toEqual({
          ...storagePayload,
          import_all: { destination_namespace: '' },
        });
      });

      it('is correct when the request includes a parent destination group', async () => {
        findSelectDestinationTab().vm.$emit('destination-input', {
          type: existingGroup,
          parentGroup,
        });
        await submitForm();

        expect(JSON.parse(mock.history.post[0].data)).toEqual({
          ...storagePayload,
          import_all: { destination_namespace: parentGroup.fullPath },
        });
      });
    });

    it('marks isSubmitting as true only while the request is pending', async () => {
      mock.onPost(submitUrl).reply(HTTP_STATUS_CREATED, {});

      findFormStepper().vm.$emit('complete');
      await nextTick();
      expect(findFormStepper().props('isSubmitting')).toBe(true);

      await waitForPromises();
      expect(findFormStepper().props('isSubmitting')).toBe(false);
    });

    describe('when the import starts (201)', () => {
      beforeEach(async () => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_CREATED, {});
        await submitForm();
      });

      it('renders the success UI', () => {
        expect(findReviewTab().props('hasSubmitSucceeded')).toBe(true);
        expect(findReviewTab().props('submissionError')).toBe('');
        expect(findFormStepper().props('isFormComplete')).toBe(true);
      });
    });

    describe('when the server rejects with 422', () => {
      const serverMessage = 'One or more destination paths is invalid.';

      beforeEach(async () => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, {
          message: serverMessage,
        });
        await submitForm();
      });

      it('shows the server message and blocks retry', () => {
        expect(findReviewTab().props('submissionError')).toBe(serverMessage);
        expect(findFormStepper().props('isCompletionDisabled')).toBe(true);
        expect(findReviewTab().props('hasSubmitSucceeded')).toBe(false);
      });

      it('does not report the failure to Sentry', () => {
        expect(captureException).not.toHaveBeenCalled();
      });

      it('clears the error and unblocks retry when the user goes back', async () => {
        findFormStepper().vm.$emit('stepped-back', { previousTabIndex: 2 });
        await nextTick();

        expect(findReviewTab().props('submissionError')).toBe('');
        expect(findFormStepper().props('isCompletionDisabled')).toBe(false);
      });
    });

    describe('when the server responds with the rate limit 429', () => {
      const rateLimitMessage = 'This endpoint has been requested too many times. Try again later.';

      beforeEach(async () => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_TOO_MANY_REQUESTS, {
          message: { error: rateLimitMessage },
        });
        await submitForm();
      });

      it('shows the server message and blocks retry', () => {
        expect(findReviewTab().props('submissionError')).toBe(rateLimitMessage);
        expect(findFormStepper().props('isCompletionDisabled')).toBe(true);
        expect(findReviewTab().props('hasSubmitSucceeded')).toBe(false);
      });

      it('does not report the failure to Sentry', () => {
        expect(captureException).not.toHaveBeenCalled();
      });

      it('clears the error and unblocks retry when the user goes back', async () => {
        findFormStepper().vm.$emit('stepped-back', { previousTabIndex: 2 });
        await nextTick();

        expect(findReviewTab().props('submissionError')).toBe('');
        expect(findFormStepper().props('isCompletionDisabled')).toBe(false);
      });
    });

    describe('when the failure is unrecognized (500)', () => {
      beforeEach(async () => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_INTERNAL_SERVER_ERROR);
        await submitForm();
      });

      it('shows the generic error and keeps retry available', () => {
        expect(findReviewTab().props('submissionError')).toBe(
          'Something went wrong. Try again later.',
        );
        expect(findFormStepper().props('isCompletionDisabled')).toBe(false);
      });

      it('reports the failure to Sentry', () => {
        expect(captureException).toHaveBeenCalled();
      });

      it('clears the error when a retry succeeds', async () => {
        mock.reset();
        mock.onPost(submitUrl).reply(HTTP_STATUS_CREATED, {});
        await submitForm();

        expect(findReviewTab().props('submissionError')).toBe('');
        expect(findReviewTab().props('hasSubmitSucceeded')).toBe(true);
      });
    });

    describe('when a rejection carries no readable message', () => {
      beforeEach(async () => {
        mock.onPost(submitUrl).reply(HTTP_STATUS_UNPROCESSABLE_ENTITY, {});
        await submitForm();
      });

      it('falls back to the generic error and keeps retry available', () => {
        expect(findReviewTab().props('submissionError')).toBe(
          'Something went wrong. Try again later.',
        );
        expect(findFormStepper().props('isCompletionDisabled')).toBe(false);
      });

      it('reports the failure to Sentry', () => {
        expect(captureException).toHaveBeenCalled();
      });
    });
  });
});
