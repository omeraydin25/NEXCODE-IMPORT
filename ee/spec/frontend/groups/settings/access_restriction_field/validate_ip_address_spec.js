import validateRestrictedIpAddress from 'ee/groups/settings/access_restriction_field/validate_ip_address';

describe('validateRestrictedIpAddress', () => {
  it('returns an error message when the IP address is not valid', () => {
    expect(validateRestrictedIpAddress('foo bar')).toBe('foo bar is an invalid IP address range');
  });

  it('returns an empty string when the IP address is valid', () => {
    expect(validateRestrictedIpAddress('192.168.0.0')).toBe('');
  });
});
