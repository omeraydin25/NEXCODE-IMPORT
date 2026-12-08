import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import UserMemoryApp from 'ee/ai/user_memory/components/user_memory_app.vue';
import MemoryEditor from 'ee/ai/user_memory/components/memory_editor.vue';
import MemoryGroupSelector from 'ee/ai/user_memory/components/memory_group_selector.vue';
import MemoryLock from 'ee/ai/user_memory/components/memory_lock.vue';
import { acme, beta } from '../mock_data';

describe('UserMemoryApp', () => {
  let wrapper;
  const lockSaveError = jest.fn();
  const lockSave = jest.fn();

  const MemoryLockStub = stubComponent(MemoryLock, {
    methods: { lockSaveError, lockSave },
    template: '<div><slot :on-save-error="lockSaveError" :on-save="lockSave" /></div>',
  });

  const createComponent = (props = {}, stubs = {}) => {
    wrapper = shallowMountExtended(UserMemoryApp, {
      propsData: { maxLength: 4000, ...props },
      stubs: { MemoryLock: MemoryLockStub, ...stubs },
    });
  };

  const findEditor = () => wrapper.findComponent(MemoryEditor);
  const findSelector = () => wrapper.findComponent(MemoryGroupSelector);
  const findLock = () => wrapper.findComponent(MemoryLock);

  it('renders the app root', () => {
    createComponent();

    expect(wrapper.findByTestId('user-memory-app').exists()).toBe(true);
  });

  it('renders no editor without a group or an organization', () => {
    createComponent();

    expect(findEditor().exists()).toBe(false);
  });

  it('renders the editor for the organization without a default group', () => {
    const organizationId = 'gid://gitlab/Organizations::Organization/1';
    createComponent({ organizationId });

    expect(findEditor().props()).toMatchObject({ scope: { organizationId }, groupName: '' });
    expect(findLock().props('lockedByGroup')).toBe(false);
  });

  it('hides the group selector by default (self-managed)', () => {
    createComponent({ organizationId: 'gid://gitlab/Organizations::Organization/1' });

    expect(findSelector().exists()).toBe(false);
  });

  describe('with the group selector', () => {
    const recheckAccess = jest.fn();

    const createWithSelector = () =>
      createComponent(
        { defaultGroupId: acme.id, showGroupSelector: true },
        { MemoryGroupSelector: stubComponent(MemoryGroupSelector, { methods: { recheckAccess } }) },
      );

    beforeEach(createWithSelector);

    it('passes the Default group and waits for the selector', () => {
      expect(findSelector().props()).toEqual({ defaultGroupId: acme.id });
      expect(findEditor().exists()).toBe(false);
    });

    it('keeps the selected group, with its full path, and loads its editor', async () => {
      await findSelector().vm.$emit('change', beta);

      expect(findEditor().props()).toMatchObject({
        scope: { namespaceId: beta.id },
        groupName: 'Beta',
      });
      expect(findLock().props()).toMatchObject({
        namespaceId: beta.id,
        groupName: 'Beta',
        lockedByGroup: true,
      });
    });

    it('asks the selector to recheck access when a save fails', async () => {
      await findSelector().vm.$emit('change', acme);
      findEditor().vm.$emit('save-error', 'Failed');

      expect(recheckAccess).toHaveBeenCalled();
    });

    it('passes a save error to the lock', async () => {
      await findSelector().vm.$emit('change', acme);
      findEditor().vm.$emit('save-error', 'Failed');

      expect(lockSaveError).toHaveBeenCalledWith('Failed');
    });

    it('clears the lock when a save works', async () => {
      await findSelector().vm.$emit('change', acme);
      findEditor().vm.$emit('save');

      expect(lockSave).toHaveBeenCalled();
    });
  });
});
