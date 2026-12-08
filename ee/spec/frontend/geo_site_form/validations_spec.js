import {
  validateName,
  validateUrl,
  validateCapacity,
  validateBlobDownloadTimeout,
} from 'ee/geo_site_form/validations';
import { STRING_OVER_255 } from './mock_data';

describe('GeoSiteForm Validations', () => {
  describe('validateBlobDownloadTimeout', () => {
    const label = 'Blob download timeout';

    it.each([null, undefined, ''])('rejects a blank timeout (%s)', (data) => {
      expect(validateBlobDownloadTimeout({ data, label })).toBe(
        "Blob download timeout can't be blank",
      );
    });

    it.each([-1, 0, 86401, 1.5, 'abc', '1.0', '1e3', '0x10'])(
      'rejects an invalid timeout (%s)',
      (data) => {
        expect(validateBlobDownloadTimeout({ data, label })).toBe(
          'Blob download timeout must be a whole number of seconds between 1 and 86400',
        );
      },
    );

    it.each([1, 28800, 43200, 86400, '43200'])('accepts a timeout in seconds (%s)', (data) => {
      expect(validateBlobDownloadTimeout({ data, label })).toBe('');
    });
  });

  describe.each`
    data               | errorMessage
    ${null}            | ${"Site name can't be blank"}
    ${''}              | ${"Site name can't be blank"}
    ${STRING_OVER_255} | ${'Site name should be between 1 and 255 characters'}
    ${'Test'}          | ${''}
  `(`validateName`, ({ data, errorMessage }) => {
    let validateNameRes = '';

    beforeEach(() => {
      validateNameRes = validateName(data);
    });

    it(`return ${errorMessage} when data is ${data}`, () => {
      expect(validateNameRes).toBe(errorMessage);
    });
  });

  describe.each`
    data                    | errorMessage
    ${null}                 | ${"URL can't be blank"}
    ${''}                   | ${"URL can't be blank"}
    ${'abcd'}               | ${'URL must be a valid url (ex: https://gitlab.com)'}
    ${'https://gitlab.com'} | ${''}
  `(`validateUrl`, ({ data, errorMessage }) => {
    let validateUrlRes = '';

    beforeEach(() => {
      validateUrlRes = validateUrl(data);
    });

    it(`return ${errorMessage} when data is ${data}`, () => {
      expect(validateUrlRes).toBe(errorMessage);
    });
  });

  describe.each`
    data    | errorMessage
    ${null} | ${"Mock field can't be blank"}
    ${''}   | ${"Mock field can't be blank"}
    ${-1}   | ${'Mock field should be between 1-999'}
    ${0}    | ${'Mock field should be between 1-999'}
    ${1}    | ${''}
    ${999}  | ${''}
    ${1000} | ${'Mock field should be between 1-999'}
  `(`validateCapacity`, ({ data, errorMessage }) => {
    let validateCapacityRes = '';

    beforeEach(() => {
      validateCapacityRes = validateCapacity({ data, label: 'Mock field' });
    });

    it(`return ${errorMessage} when data is ${data}`, () => {
      expect(validateCapacityRes).toBe(errorMessage);
    });
  });
});
