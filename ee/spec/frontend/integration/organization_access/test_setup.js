import { waitFor } from '@testing-library/vue';
import setWindowLocation from 'helpers/set_window_location_helper';
import { initOrganizationAccessArtifactRegistry } from 'ee/organizations/access/index';
import {
  getText,
  registerBootstrappedApp,
  screen,
  waitForAssertion,
} from 'ee_jest/integration/helpers/test_helpers';

const ORGANIZATION_PATH = 'default';

export const mountArtifactRegistryAccessApp = ({ canInviteMembers = true } = {}) => {
  setWindowLocation(`/o/${ORGANIZATION_PATH}/-/access/artifact-central`);

  const el = document.createElement('div');
  el.id = 'js-organization-access-artifact-registry';
  Object.assign(el.dataset, {
    organizationPath: ORGANIZATION_PATH,
    organizationGid: 'gid://gitlab/Organizations::Organization/1',
    canInviteMembers: String(canInviteMembers),
  });
  document.body.appendChild(el);

  return registerBootstrappedApp(initOrganizationAccessArtifactRegistry());
};

export const findMemberRow = (username) =>
  screen
    .queryAllByTestId('member-avatar-link')
    .find((link) => link.textContent.includes(`@${username}`))
    ?.closest('tr') ?? null;

// Resolves to the rows in the order given, once the members query has rendered them all.
// Mounting is setup: call it from `setupBeforeEach`.
export const waitForMemberRows = (...usernames) =>
  waitFor(() =>
    usernames.map((username) => {
      const row = findMemberRow(username);
      if (!row) throw new Error(`No row for @${username} yet`);
      return row;
    }),
  );

export const findInviteButton = () => screen.queryByRole('button', { name: 'Invite members' });

export const findRoleButton = (row) => row.querySelector('[data-testid="member-role-button"]');

export const findRoleText = (row) => row.querySelector('[data-testid="member-role-text"]');

export const findRowActionsToggle = (row) =>
  row.querySelector('[data-testid="member-actions"] button');

const findRowActionItems = (row) =>
  [
    ...row.querySelectorAll(
      '[data-testid="member-actions"] [data-testid="disclosure-dropdown-item"]',
    ),
  ].map((item) => getText(item));

export const openRowActions = async (row) => {
  findRowActionsToggle(row).click();

  await waitForAssertion(() => {
    expect(findRowActionsToggle(row).getAttribute('aria-expanded')).toBe('true');
  });

  return findRowActionItems(row);
};
