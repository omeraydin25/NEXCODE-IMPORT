import { createTestingPinia } from '@pinia/testing';
import MockAdapter from 'axios-mock-adapter';
import { DEFAULT_TIMEOUT, DEFAULT_ALLOWED_IP } from 'ee/geo_settings/constants';
import { useGeoSettings } from 'ee/geo_settings/store';
import waitForPromises from 'helpers/wait_for_promises';
import { createAlert } from '~/alert';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_INTERNAL_SERVER_ERROR, HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { MOCK_BASIC_SETTINGS_DATA, MOCK_APPLICATION_SETTINGS_FETCH_RESPONSE } from '../mock_data';

jest.mock('~/alert');

describe('GeoSettings Store', () => {
  let mock;
  let store;

  beforeEach(() => {
    mock = new MockAdapter(axios);
    createTestingPinia({ stubActions: false });
    store = useGeoSettings();
  });

  afterEach(() => {
    mock.restore();
  });

  describe('initial state', () => {
    it('uses the default timeout and allowed IP', () => {
      expect(store.isLoading).toBe(false);
      expect(store.timeout).toBe(DEFAULT_TIMEOUT);
      expect(store.allowedIp).toBe(DEFAULT_ALLOWED_IP);
      expect(store.formErrors).toEqual({ timeout: '', allowedIp: '' });
    });
  });

  describe('setInitialState', () => {
    it('sets the sites path', () => {
      store.setInitialState({ sitesPath: 'gitlab/admin/geo/sites' });

      expect(store.sitesPath).toBe('gitlab/admin/geo/sites');
    });
  });

  describe('getters', () => {
    describe('formHasError', () => {
      it('with error returns true', () => {
        store.formErrors.timeout = 'Error';

        expect(store.formHasError).toBe(true);
      });

      it('without error returns false', () => {
        store.formErrors.timeout = '';

        expect(store.formHasError).toBe(false);
      });
    });
  });

  describe('setFormError', () => {
    it('sets error for field', () => {
      store.setFormError({ key: 'timeout', error: 'error' });

      expect(store.formErrors.timeout).toBe('error');
    });
  });

  describe('fetchGeoSettings', () => {
    it('sets isLoading while the request is pending', () => {
      mock.onGet().replyOnce(HTTP_STATUS_OK, MOCK_APPLICATION_SETTINGS_FETCH_RESPONSE);

      store.fetchGeoSettings();

      expect(store.isLoading).toBe(true);
    });

    describe('on success', () => {
      beforeEach(async () => {
        store.timeout = 99;
        store.allowedIp = '1.1.1.1';
        mock.onGet().replyOnce(HTTP_STATUS_OK, {
          geo_status_timeout: 30,
          geo_node_allowed_ips: '2.2.2.2',
        });

        store.fetchGeoSettings();
        await waitForPromises();
      });

      it('sets timeout and allowedIp with the response data', () => {
        expect(store.timeout).toBe(30);
        expect(store.allowedIp).toBe('2.2.2.2');
      });

      it('stops loading and does not alert', () => {
        expect(store.isLoading).toBe(false);
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('on error', () => {
      beforeEach(async () => {
        store.timeout = MOCK_BASIC_SETTINGS_DATA.timeout + 1;
        store.allowedIp = '1.1.1.1';
        mock.onGet().replyOnce(HTTP_STATUS_INTERNAL_SERVER_ERROR);

        store.fetchGeoSettings();
        await waitForPromises();
      });

      it('creates an alert', () => {
        expect(createAlert).toHaveBeenCalledTimes(1);
        expect(createAlert).toHaveBeenCalledWith({
          message: 'There was an error fetching the Geo Settings',
        });
      });

      it('stops loading and resets timeout and allowedIp', () => {
        expect(store.isLoading).toBe(false);
        expect(store.timeout).toBe(DEFAULT_TIMEOUT);
        expect(store.allowedIp).toBe(DEFAULT_ALLOWED_IP);
      });
    });
  });

  describe('updateGeoSettings', () => {
    it('sets isLoading while the request is pending', () => {
      mock.onPut().replyOnce(HTTP_STATUS_OK, MOCK_APPLICATION_SETTINGS_FETCH_RESPONSE);

      store.updateGeoSettings();

      expect(store.isLoading).toBe(true);
    });

    it('sends the current timeout and allowedIp', async () => {
      store.timeout = 30;
      store.allowedIp = '2.2.2.2';
      mock.onPut().replyOnce(HTTP_STATUS_OK, MOCK_APPLICATION_SETTINGS_FETCH_RESPONSE);

      store.updateGeoSettings();
      await waitForPromises();

      expect(JSON.parse(mock.history.put[0].data)).toEqual({
        geo_status_timeout: 30,
        geo_node_allowed_ips: '2.2.2.2',
      });
    });

    describe('on success', () => {
      beforeEach(async () => {
        store.timeout = 99;
        store.allowedIp = '1.1.1.1';
        mock.onPut().replyOnce(HTTP_STATUS_OK, {
          geo_status_timeout: 30,
          geo_node_allowed_ips: '2.2.2.2',
        });

        store.updateGeoSettings();
        await waitForPromises();
      });

      it('sets timeout and allowedIp with the response data', () => {
        expect(store.timeout).toBe(30);
        expect(store.allowedIp).toBe('2.2.2.2');
      });

      it('stops loading and does not alert', () => {
        expect(store.isLoading).toBe(false);
        expect(createAlert).not.toHaveBeenCalled();
      });
    });

    describe('on error', () => {
      beforeEach(async () => {
        store.timeout = MOCK_BASIC_SETTINGS_DATA.timeout + 1;
        store.allowedIp = '1.1.1.1';
        mock.onPut().replyOnce(HTTP_STATUS_INTERNAL_SERVER_ERROR);

        store.updateGeoSettings();
        await waitForPromises();
      });

      it('creates an alert', () => {
        expect(createAlert).toHaveBeenCalledTimes(1);
        expect(createAlert).toHaveBeenCalledWith({
          message: 'There was an error updating the Geo Settings',
        });
      });

      it('stops loading and resets timeout and allowedIp', () => {
        expect(store.isLoading).toBe(false);
        expect(store.timeout).toBe(DEFAULT_TIMEOUT);
        expect(store.allowedIp).toBe(DEFAULT_ALLOWED_IP);
      });
    });
  });
});
