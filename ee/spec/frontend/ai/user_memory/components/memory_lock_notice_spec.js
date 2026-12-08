import { GlAlert } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import MemoryLockNotice from 'ee/ai/user_memory/components/memory_lock_notice.vue';

describe('MemoryLockNotice', () => {
  let wrapper;

  const createComponent = ({ lockedByGroup = false } = {}) => {
    wrapper = shallowMountExtended(MemoryLockNotice, {
      propsData: { groupName: 'Acme & Co', lockedByGroup },
    });
  };

  const findAlert = () => wrapper.findComponent(GlAlert);

  it('shows a Pajamas info alert that the user cannot dismiss', () => {
    createComponent();

    expect(wrapper.findByTestId('memory-lock-notice').exists()).toBe(true);
    expect(findAlert().props()).toMatchObject({ variant: 'info', dismissible: false });
  });

  it('names the administrator when the instance setting turns memory off', () => {
    createComponent();

    expect(findAlert().props('title')).toBe('Your administrator turned off memory');
    expect(findAlert().text()).toBe(
      "Your saved text is kept, but Duo won't use it or save anything new. To use memory, ask your administrator to turn it on.",
    );
  });

  it('names the group, without escaping it twice, when the group setting turns memory off', () => {
    createComponent({ lockedByGroup: true });

    expect(findAlert().props('title')).toBe('An Owner turned off memory for Acme & Co');
    expect(findAlert().text()).toBe(
      "Your saved text is kept, but Duo won't use it or save anything new in Acme & Co's projects. To use memory here, ask an Owner of Acme & Co to turn it on.",
    );
  });
});
