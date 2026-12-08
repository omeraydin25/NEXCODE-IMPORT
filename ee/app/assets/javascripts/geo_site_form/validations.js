import { isValidURL } from '~/lib/utils/url_utility';
import { sprintf, s__ } from '~/locale';
import { BLOB_DOWNLOAD_TIMEOUT } from './constants';

const i18n = {
  nameBlankError: s__("Geo|Site name can't be blank"),
  nameLengthError: s__('Geo|Site name should be between 1 and 255 characters'),
  urlBlankError: s__("Geo|URL can't be blank"),
  urlFormatError: s__('Geo|URL must be a valid url (ex: https://gitlab.com)'),
  capacityBlankError: s__("Geo|%{label} can't be blank"),
  capacityLengthError: s__('Geo|%{label} should be between 1-999'),
  blobDownloadTimeoutRangeError: s__(
    'Geo|Blob download timeout must be a whole number of seconds between %{min} and %{max}',
  ),
};

export const validateName = (data) => {
  if (!data) {
    return i18n.nameBlankError;
  }
  if (data.length > 255) {
    return i18n.nameLengthError;
  }

  return '';
};

export const validateUrl = (data) => {
  if (!data) {
    return i18n.urlBlankError;
  }
  if (!isValidURL(data)) {
    return i18n.urlFormatError;
  }

  return '';
};

export const validateCapacity = ({ data, label }) => {
  if (!data && data !== 0) {
    return sprintf(i18n.capacityBlankError, { label });
  }
  if (data < 1 || data > 999) {
    return sprintf(i18n.capacityLengthError, { label });
  }

  return '';
};

export const validateBlobDownloadTimeout = ({ data, label }) => {
  if (data === null || data === undefined || data === '') {
    return sprintf(i18n.capacityBlankError, { label });
  }

  const { min, max } = BLOB_DOWNLOAD_TIMEOUT;
  const timeout = Number(data);
  if (!/^\d+$/.test(String(data)) || timeout < min || timeout > max) {
    return sprintf(i18n.blobDownloadTimeoutRangeError, { min, max });
  }

  return '';
};
