import { defineStore } from 'pinia';
import { getApplicationSettings, updateApplicationSettings } from '~/rest_api';
import { createAlert } from '~/alert';
import { s__ } from '~/locale';
import { DEFAULT_TIMEOUT, DEFAULT_ALLOWED_IP, FORM_VALIDATION_FIELDS } from '../constants';

const i18n = {
  errorFetchingSettings: s__('Geo|There was an error fetching the Geo Settings'),
  errorUpdatingSettings: s__('Geo|There was an error updating the Geo Settings'),
};

export const useGeoSettings = defineStore('geoSettings', {
  state() {
    return {
      sitesPath: '',
      isLoading: false,
      timeout: DEFAULT_TIMEOUT,
      allowedIp: DEFAULT_ALLOWED_IP,
      formErrors: Object.keys(FORM_VALIDATION_FIELDS)
        .map((key) => FORM_VALIDATION_FIELDS[key])
        .reduce((acc, cur) => ({ ...acc, [cur]: '' }), {}),
    };
  },
  getters: {
    formHasError() {
      return Object.keys(this.formErrors)
        .map((key) => this.formErrors[key])
        .some((val) => Boolean(val));
    },
  },
  actions: {
    setInitialState({ sitesPath } = {}) {
      this.sitesPath = sitesPath;
    },
    fetchGeoSettings() {
      this.isLoading = true;
      getApplicationSettings()
        .then(({ data }) => {
          // `geo_node_allowed_ips` to be renamed `geo_site_allowed_ips` => https://gitlab.com/gitlab-org/gitlab/-/issues/396748
          this.isLoading = false;
          this.timeout = data.geo_status_timeout;
          this.allowedIp = data.geo_node_allowed_ips;
        })
        .catch(() => {
          createAlert({
            message: i18n.errorFetchingSettings,
          });
          this.isLoading = false;
          this.timeout = DEFAULT_TIMEOUT;
          this.allowedIp = DEFAULT_ALLOWED_IP;
        });
    },
    updateGeoSettings() {
      this.isLoading = true;
      // `geo_node_allowed_ips` to be renamed `geo_site_allowed_ips` => https://gitlab.com/gitlab-org/gitlab/-/issues/396748
      updateApplicationSettings({
        geo_status_timeout: this.timeout,
        geo_node_allowed_ips: this.allowedIp,
      })
        .then(({ data }) => {
          // `geo_node_allowed_ips` to be renamed `geo_site_allowed_ips` => https://gitlab.com/gitlab-org/gitlab/-/issues/396748
          this.isLoading = false;
          this.timeout = data.geo_status_timeout;
          this.allowedIp = data.geo_node_allowed_ips;
        })
        .catch(() => {
          createAlert({
            message: i18n.errorUpdatingSettings,
          });
          this.isLoading = false;
          this.timeout = DEFAULT_TIMEOUT;
          this.allowedIp = DEFAULT_ALLOWED_IP;
        });
    },
    setFormError({ key, error }) {
      this.formErrors[key] = error;
    },
  },
});
