import { h, nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import MemoryLock from 'ee/ai/user_memory/components/memory_lock.vue';
import MemoryLockNotice from 'ee/ai/user_memory/components/memory_lock_notice.vue';
import { USER_MEMORY_DISABLED_ERROR } from 'ee/ai/user_memory/constants';

describe('MemoryLock', () => {
  let wrapper;
  let slotProps;

  const createComponent = () => {
    wrapper = shallowMountExtended(MemoryLock, {
      propsData: {
        namespaceId: 'gid://gitlab/Group/1',
        groupName: 'Acme Corp',
        lockedByGroup: true,
      },
      scopedSlots: {
        default(props) {
          slotProps = props;
          return h('div', { 'data-testid': 'slot' });
        },
      },
    });
  };

  const findNotice = () => wrapper.findComponent(MemoryLockNotice);
  const failSave = async (message) => {
    slotProps.onSaveError(message);
    await nextTick();
  };
  const succeedSave = async () => {
    slotProps.onSave();
    await nextTick();
  };

  beforeEach(() => {
    createComponent();
  });

  it('renders its content with no notice', () => {
    expect(wrapper.findByTestId('slot').exists()).toBe(true);
    expect(findNotice().exists()).toBe(false);
  });

  it.each`
    case                       | message
    ${'another save error'}    | ${'Content is too long'}
    ${'an error with no text'} | ${undefined}
  `('shows no notice after $case', async ({ message }) => {
    await failSave(message);

    expect(findNotice().exists()).toBe(false);
  });

  describe('when a save fails because memory was turned off', () => {
    beforeEach(() => failSave(USER_MEMORY_DISABLED_ERROR));

    it('shows the notice for the group and keeps the content', () => {
      expect(findNotice().props()).toEqual({ groupName: 'Acme Corp', lockedByGroup: true });
      expect(wrapper.findByTestId('slot').exists()).toBe(true);
    });

    it('hides the notice when the user selects a group with the same name but a different id', async () => {
      await wrapper.setProps({ namespaceId: 'gid://gitlab/Group/2' });

      expect(findNotice().exists()).toBe(false);
    });

    it('keeps the notice when only the group name changes', async () => {
      await wrapper.setProps({ groupName: 'Acme Corp renamed' });

      expect(findNotice().exists()).toBe(true);
    });

    it('hides the notice after a later save works', async () => {
      await succeedSave();

      expect(findNotice().exists()).toBe(false);
    });
  });
});
