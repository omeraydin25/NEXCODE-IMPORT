import { GlDisclosureDropdown } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import DisableTwoFactorDropdownItem from 'ee/members/components/action_dropdowns/disable_two_factor_dropdown_item.vue';
import BanMemberDropdownItem from 'ee/members/components/action_dropdowns/ban_member_dropdown_item.vue';
import waitForPromises from 'helpers/wait_for_promises';
import { member } from 'jest/members/mock_data';
import { sprintf } from '~/locale';
import UserActionDropdown from '~/members/components/action_dropdowns/user_action_dropdown.vue';
import { I18N } from '~/members/components/action_dropdowns/constants';
import { MEMBERS_TAB_TYPES } from '~/members/constants';
import { stubComponent } from 'helpers/stub_component';

describe('UserActionDropdown', () => {
  let wrapper;

  const createComponent = (propsData = {}) => {
    wrapper = shallowMount(UserActionDropdown, {
      stubs: {
        BanMemberDropdownItem: stubComponent(BanMemberDropdownItem),
        DisableTwoFactorDropdownItem: stubComponent(DisableTwoFactorDropdownItem),
      },
      provide: {
        namespace: MEMBERS_TAB_TYPES.user,
      },
      propsData: {
        member,
        isCurrentUser: false,
        isInvitedUser: false,
        ...propsData,
      },
    });

    return waitForPromises();
  };

  const findDisableTwoFactorDropdownItem = () =>
    wrapper.findComponent(DisableTwoFactorDropdownItem);
  const findDropdown = () => wrapper.findComponent(GlDisclosureDropdown);
  const findBanMemberDropdownItem = () => wrapper.findComponent(BanMemberDropdownItem);

  describe('when `canDisableTwoFactor` permission', () => {
    describe('is `true`', () => {
      it('renders the dropdown item', async () => {
        await createComponent({
          permissions: { canDisableTwoFactor: true },
        });

        expect(findDisableTwoFactorDropdownItem().props('modalMessage')).toBe(
          sprintf(I18N.confirmDisableTwoFactor, { userName: member.user.username }),
        );
      });
    });

    describe('is `false`', () => {
      it('does not render the dropdown item', async () => {
        await createComponent({
          permissions: { canDisableTwoFactor: false },
        });

        expect(findDisableTwoFactorDropdownItem().exists()).toBe(false);
      });
    });
  });

  describe('when member is LDAP user', () => {
    it('does not render the dropdown when overriding is the only permission', async () => {
      await createComponent({
        permissions: { canOverride: true },
        member: {
          ...member,
          isOverridden: false,
        },
      });

      expect(findDropdown().exists()).toBe(false);
    });
  });

  describe('Ban member dropdown item', () => {
    it.each`
      isCurrentUser | canBan   | rendered
      ${true}       | ${true}  | ${false}
      ${true}       | ${false} | ${false}
      ${false}      | ${true}  | ${true}
      ${false}      | ${false} | ${false}
    `(
      'rendered=$rendered when isCurrentUser=$isCurrentUser and canBan=$canBan',
      async ({ isCurrentUser, canBan, rendered }) => {
        await createComponent({
          permissions: { canBan },
          isCurrentUser,
        });

        const dropdownItem = findBanMemberDropdownItem();
        expect(dropdownItem.exists()).toBe(rendered);
      },
    );
  });
});
