import { useLocalStorageSpy, useWithoutLocalStorage } from 'helpers/local_storage_helper';
import {
  isWebSearchAvailable,
  loadWebSearchPreference,
  saveWebSearchPreference,
} from 'ee/ai/duo_agentic_chat/utils/web_search_preference';
import { WEB_SEARCH_PREFERENCE_STORAGE_KEY } from 'ee/ai/duo_agentic_chat/constants';

describe('web_search_preference', () => {
  describe('with localStorage available', () => {
    useLocalStorageSpy();

    describe('saveWebSearchPreference', () => {
      it.each([true, false])('stores %s under the preference key', (webSearchEnabled) => {
        saveWebSearchPreference(webSearchEnabled);

        expect(localStorage.setItem).toHaveBeenCalledWith(
          WEB_SEARCH_PREFERENCE_STORAGE_KEY,
          JSON.stringify(webSearchEnabled),
        );
      });
    });

    describe('loadWebSearchPreference', () => {
      it.each([true, false])('round-trips a saved %s', (webSearchEnabled) => {
        saveWebSearchPreference(webSearchEnabled);

        expect(loadWebSearchPreference()).toBe(webSearchEnabled);
      });

      it.each`
        scenario                 | stored
        ${'nothing stored'}      | ${null}
        ${'malformed JSON'}      | ${'{'}
        ${'a non-boolean false'} | ${'"false"'}
      `('returns true for $scenario', ({ stored }) => {
        if (stored !== null) {
          localStorage.setItem(WEB_SEARCH_PREFERENCE_STORAGE_KEY, stored);
        }

        expect(loadWebSearchPreference()).toBe(true);
      });
    });
  });

  // Reading or writing site data throws outright in some private browsing modes,
  // which must not take the chat panel down with it.
  describe('with localStorage unavailable', () => {
    useWithoutLocalStorage();

    it('reports the preference as on rather than throwing', () => {
      expect(loadWebSearchPreference()).toBe(true);
    });

    it('swallows the write', () => {
      expect(() => saveWebSearchPreference(true)).not.toThrow();
    });
  });

  describe('isWebSearchAvailable', () => {
    it.each`
      dapWebSearch | webSearchAllowedForGroup | expected
      ${true}      | ${true}                  | ${true}
      ${true}      | ${false}                 | ${false}
      ${false}     | ${true}                  | ${false}
      ${false}     | ${false}                 | ${false}
    `(
      'is $expected when the flag is $dapWebSearch and the group grant is $webSearchAllowedForGroup',
      ({ dapWebSearch, webSearchAllowedForGroup, expected }) => {
        expect(isWebSearchAvailable({ dapWebSearch }, webSearchAllowedForGroup)).toBe(expected);
      },
    );

    it('is false when no feature flags are provided at all', () => {
      expect(isWebSearchAvailable(undefined, true)).toBe(false);
    });
  });
});
