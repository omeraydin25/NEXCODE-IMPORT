import { GlDisclosureDropdownItem } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import UserMenuMemoryItem from 'ee/ai/user_memory/components/user_menu_memory_item.vue';

describe('UserMenuMemoryItem', () => {
  let wrapper;

  const findItem = () => wrapper.findComponent(GlDisclosureDropdownItem);

  beforeEach(() => {
    wrapper = shallowMountExtended(UserMenuMemoryItem);
  });

  it('links to the Memory page with tracking attributes', () => {
    expect(findItem().props('item')).toMatchObject({
      text: 'Memory',
      href: '/-/user_settings/memory',
      extraAttrs: {
        'data-track-action': 'click_link',
        'data-track-property': 'nav_user_menu',
        'data-track-label': 'user_memory',
      },
    });
  });

  it('shows the bookmark icon', () => {
    expect(findItem().attributes('icon')).toBe('bookmark');
  });
});
