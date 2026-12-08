import ipaddr from 'ipaddr.js';

// Accept only the forms Ruby's IPAddr accepts: four-part decimal IPv4, not `10.1` or `0x7f.1`.
export default (address) =>
  ipaddr.IPv4.isValidFourPartDecimal(address) ||
  ipaddr.IPv4.isValidCIDRFourPartDecimal(address) ||
  ipaddr.IPv6.isValid(address) ||
  ipaddr.IPv6.isValidCIDR(address);
