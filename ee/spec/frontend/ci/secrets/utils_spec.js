import {
  formatGraphQLError,
  hasSelectedTrialOrPaidAddOn,
  isEnrollmentBlockedByEntitlement,
} from 'ee/ci/secrets/utils';

describe('ee/ci/secrets/utils', () => {
  describe('formatGraphQLError', () => {
    it('formats GraphQL errors', () => {
      expect(formatGraphQLError('GraphQL error: Permission denied')).toBe('Permission denied');
    });

    it('returns a fallback error when error is not a valid string', () => {
      expect(formatGraphQLError([])).toBe(
        'An error occurred while fetching secrets manager data. Please try again.',
      );
    });

    it('uses a provided backup message when error string is empty', () => {
      expect(formatGraphQLError(undefined, 'Error message')).toBe('Error message');
    });
  });

  describe('isEnrollmentBlockedByEntitlement', () => {
    // Each state appears with both isEnrolled values to show that only
    // BLOCKED is direction-aware: enrolled may still switch off.
    it.each`
      entitlement                    | isEnrolled | isBlocked
      ${null}                        | ${false}   | ${false}
      ${null}                        | ${true}    | ${false}
      ${undefined}                   | ${false}   | ${false}
      ${{ state: 'TRIAL_ELIGIBLE' }} | ${false}   | ${false}
      ${{ state: 'TRIAL_ELIGIBLE' }} | ${true}    | ${false}
      ${{ state: 'TRIAL' }}          | ${false}   | ${false}
      ${{ state: 'TRIAL' }}          | ${true}    | ${false}
      ${{ state: 'PAID' }}           | ${false}   | ${false}
      ${{ state: 'PAID' }}           | ${true}    | ${false}
      ${{ state: 'OFFLINE_PAID' }}   | ${false}   | ${false}
      ${{ state: 'OFFLINE_PAID' }}   | ${true}    | ${false}
      ${{ state: 'BLOCKED' }}        | ${false}   | ${true}
      ${{ state: 'BLOCKED' }}        | ${true}    | ${false}
      ${{ state: 'INELIGIBLE' }}     | ${false}   | ${true}
      ${{ state: 'INELIGIBLE' }}     | ${true}    | ${true}
    `(
      'returns $isBlocked when entitlement is $entitlement and isEnrolled is $isEnrolled',
      ({ entitlement, isEnrolled, isBlocked }) => {
        expect(isEnrollmentBlockedByEntitlement(entitlement, isEnrolled)).toBe(isBlocked);
      },
    );
  });

  describe('hasSelectedTrialOrPaidAddOn', () => {
    it.each`
      entitlement                    | hasSelected
      ${null}                        | ${false}
      ${undefined}                   | ${false}
      ${{ state: 'TRIAL_ELIGIBLE' }} | ${false}
      ${{ state: 'INELIGIBLE' }}     | ${false}
      ${{ state: 'TRIAL' }}          | ${true}
      ${{ state: 'PAID' }}           | ${true}
      ${{ state: 'OFFLINE_PAID' }}   | ${true}
      ${{ state: 'BLOCKED' }}        | ${true}
    `('returns $hasSelected when entitlement is $entitlement', ({ entitlement, hasSelected }) => {
      expect(hasSelectedTrialOrPaidAddOn(entitlement)).toBe(hasSelected);
    });
  });
});
