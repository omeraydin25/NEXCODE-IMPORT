import { __, s__ } from '~/locale';
import { roleDropdownItems, initialSelectedRole, canOverride } from 'ee/members/utils';

export { callRoleUpdateApi, setMemberRole } from '~/members/components/table/drawer/utils';

export const ldapRole = { text: s__('MemberRole|Use LDAP sync role'), value: 'ldap-role' };

export const getRoleDropdownItems = (member) => {
  const roles = roleDropdownItems(member);

  if (!canOverride(member)) {
    return roles;
  }

  // Add in the LDAP group and role if the member is a direct LDAP member. The listbox takes either options or groups
  // of options, so without custom roles the default roles get a group of their own.
  const isGrouped = roles.formatted.some(({ options }) => options);
  const groups = isGrouped
    ? roles.formatted
    : [{ text: s__('MemberRole|Default roles'), options: roles.flatten }];

  return {
    flatten: [ldapRole, ...roles.flatten],
    formatted: [{ text: __('LDAP'), options: [ldapRole] }, ...groups],
  };
};

export const getMemberRole = (roles, member) => {
  // If the member is a direct LDAP member and their role is synced to the LDAP settings, return the LDAP role instead
  // of the actual role they have.
  if (canOverride(member) && !member.isOverridden) {
    return ldapRole;
  }

  const { stringValue, integerValue, memberRoleId } = member.accessLevel;
  const role = initialSelectedRole(roles, member);
  // When the user is logged out or has the Minimal Access role, the member data won't have available custom roles,
  // only the current role data in the accessLevel property. This means that if the member has a custom role,
  // initialSelectedRole() won't return anything, so the role name won't show. To fix this, we'll manually create a role
  // object using the accessLevel data.
  return role || { text: stringValue, value: integerValue, memberRoleId };
};
