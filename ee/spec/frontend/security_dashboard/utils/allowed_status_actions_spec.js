import { getAllowedStatusActions } from 'ee/security_dashboard/utils/allowed_status_actions';

describe('getAllowedStatusActions', () => {
  it('returns every status action when all are allowed', () => {
    expect(
      getAllowedStatusActions({
        canRevertVulnerability: 'true',
        canConfirmVulnerability: 'true',
        canResolveVulnerability: 'true',
        canDismissVulnerability: 'true',
      }),
    ).toEqual(['revert', 'confirm', 'resolve', 'dismiss']);
  });

  it('returns only the allowed status actions', () => {
    expect(
      getAllowedStatusActions({
        canRevertVulnerability: 'false',
        canConfirmVulnerability: 'true',
        canResolveVulnerability: 'false',
        canDismissVulnerability: 'true',
      }),
    ).toEqual(['confirm', 'dismiss']);
  });

  it('returns no status actions when the flags are missing', () => {
    expect(getAllowedStatusActions({})).toEqual([]);
  });
});
