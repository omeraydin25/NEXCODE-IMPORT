import validateIpAddress from 'ee/validators/ip_address';

describe('validateIpAddress', () => {
  it.each([
    '192.168.0.1',
    '192.168.0.0/24',
    '0.0.0.0/0',
    '::1',
    '::/0',
    '2001:db8::/32',
    '::ffff:1.2.3.4',
    '::1.2.3.4',
    'fe80::1%eth0',
  ])('accepts %s', (address) => {
    expect(validateIpAddress(address)).toBe(true);
  });

  it.each([
    '',
    'foo',
    '1',
    '192',
    '10.1',
    '10.1.2/24',
    '0x7f.1',
    '010.0.0.1',
    '1.2.3.04',
    '256.1.1.1',
    '1.2.3.4/33',
    '1.2.3.4/a',
    '1::2::3',
  ])('rejects %s', (address) => {
    expect(validateIpAddress(address)).toBe(false);
  });
});
