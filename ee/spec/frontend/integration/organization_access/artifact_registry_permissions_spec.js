import { setQueryVariant } from 'ee_jest/integration/helpers/setup_utils';
import { getResourceMembers } from './fixture_variants';
import {
  findInviteButton,
  findRoleButton,
  findRoleText,
  findRowActionsToggle,
  mountArtifactRegistryAccessApp,
  openRowActions,
  waitForMemberRows,
} from './test_setup';

describe('Organization access Artifact Registry permissions', () => {
  describe.each`
    canInviteMembers | shown
    ${true}          | ${true}
    ${false}         | ${false}
  `('when canInviteMembers is $canInviteMembers', ({ canInviteMembers, shown }) => {
    setupBeforeEach(async () => {
      mountArtifactRegistryAccessApp({ canInviteMembers });
      await waitForMemberRows('ar-viewer');
    });

    it(`${shown ? 'shows' : 'hides'} the Invite members button`, () => {
      expect(findInviteButton() !== null).toBe(shown);
    });
  });

  describe('when the user can manage Artifact Registry access', () => {
    let otherRow;
    let ownRow;

    setupBeforeEach(async () => {
      mountArtifactRegistryAccessApp();
      [otherRow, ownRow] = await waitForMemberRows('ar-viewer', 'ar-owner');
    });

    it('lets the user edit the role of another member', () => {
      expect(findRoleButton(otherRow)).not.toBeNull();
      expect(findRoleText(otherRow)).toBeNull();
    });

    it('offers Edit role and Remove member, but not Leave, for another member', async () => {
      expect(await openRowActions(otherRow)).toEqual(['Edit role', 'Remove member']);
    });

    it('offers Edit role and Leave, but not Remove member, on their own row', async () => {
      expect(await openRowActions(ownRow)).toEqual(['Edit role', 'Leave']);
    });
  });

  describe('when the user cannot manage Artifact Registry access', () => {
    let otherRow;
    let ownRow;

    setupBeforeEach(async () => {
      setQueryVariant(getResourceMembers).cannotManage();
      mountArtifactRegistryAccessApp({ canInviteMembers: false });
      [otherRow, ownRow] = await waitForMemberRows('ar-viewer', 'ar-member');
    });

    it('shows the role of another member as plain text', () => {
      expect(findRoleText(otherRow)).not.toBeNull();
      expect(findRoleButton(otherRow)).toBeNull();
    });

    it('offers no actions for another member', () => {
      expect(findRowActionsToggle(otherRow)).toBeNull();
    });

    it('offers only Leave on their own row', async () => {
      expect(await openRowActions(ownRow)).toEqual(['Leave']);
    });
  });
});
