import { GlEmptyState } from '@gitlab/ui';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { focusDuoChatInput } from 'ee/ai/utils';
import MemoryEmptyState from 'ee/ai/user_memory/components/memory_empty_state.vue';

jest.mock('ee/ai/utils');

describe('MemoryEmptyState', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(MemoryEmptyState, { propsData: props });
  };

  const findEmptyState = () => wrapper.findComponent(GlEmptyState);

  it('names the group in the design copy', () => {
    createComponent({ groupName: 'Open Source Collective' });

    expect(findEmptyState().props()).toMatchObject({
      title: 'No memory in Open Source Collective yet',
      description:
        "Add what Duo should know when you work in Open Source Collective's projects, or tell Duo in chat. Memory from your other top-level groups doesn't carry over.",
    });
    expect(wrapper.findByTestId('add-memory-button').text()).toBe('Add memory');
    expect(wrapper.findByTestId('try-chat-button').text()).toBe('Try in Duo Chat');
  });

  it('does not escape the group name, as Vue renders it as text', () => {
    createComponent({ groupName: 'R&D' });

    expect(findEmptyState().props('title')).toBe('No memory in R&D yet');
  });

  it('falls back to copy without a group name', () => {
    createComponent();

    expect(findEmptyState().props()).toMatchObject({
      title: 'No memory yet',
      description: 'Add what Duo should know when you work, or tell Duo in chat.',
    });
  });

  it('emits add when the user clicks Add memory', async () => {
    createComponent();
    await wrapper.findByTestId('add-memory-button').trigger('click');

    expect(wrapper.emitted('add')).toHaveLength(1);
  });

  it('opens and focuses Duo Chat when the user clicks Try in Duo Chat', async () => {
    createComponent();
    await wrapper.findByTestId('try-chat-button').trigger('click');

    expect(focusDuoChatInput).toHaveBeenCalled();
  });
});
