import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentSessionIdeInboxItem from 'ee/ai/duo_agents_platform/panel/agent_session_ide_inbox_item.vue';
import InboxRow from 'ee/ai/duo_agents_platform/panel/inbox_row.vue';
import { buildInboxRowItem } from '../../mocks';

describe('AgentSessionIdeInboxItem', () => {
  let wrapper;

  const buildItem = (status = 'INPUT_REQUIRED') =>
    buildInboxRowItem({ status, humanStatus: status.toLowerCase(), sourceType: 'IDE_EXTENSION' });
  const item = buildItem();

  const createComponent = (props = { item }) => {
    wrapper = shallowMountExtended(AgentSessionIdeInboxItem, {
      propsData: props,
      stubs: { InboxRow },
      mocks: { $router: { push: jest.fn() } },
    });
  };

  beforeEach(() => createComponent());

  const findInboxRow = () => wrapper.findComponent(InboxRow);
  const findIconColumn = () => wrapper.findByTestId('item-icon');
  const findIdeIcon = () => findIconColumn().findComponentByTestId('item-ide-icon');
  const findIdeLabel = () => wrapper.findByTestId('item-ide-label');
  const findStatusLabel = () => wrapper.findByTestId('item-status-label');
  const findIdeReadOnlyNote = () => wrapper.findByTestId('item-ide-readonly-note');
  const findTitle = () => wrapper.findByTestId('item-title');
  const findMetadata = () => wrapper.findByTestId('item-metadata');

  it('hands the item to the row', () => {
    expect(findInboxRow().props('item')).toBe(item);
  });

  it('renders a code icon', () => {
    expect(findIdeIcon().exists()).toBe(true);
    expect(findIdeIcon().props('name')).toBe('code');
  });

  it('renders the "IDE" label in place of a status', () => {
    expect(findIdeLabel().text()).toBe('IDE');
    expect(findStatusLabel().exists()).toBe(false);
  });

  it('renders the read-only note under the title', () => {
    expect(findIdeReadOnlyNote().text()).toBe('Read-only on the web');
  });

  describe.each(['PLAN_APPROVAL_REQUIRED', 'TOOL_CALL_APPROVAL_REQUIRED'])(
    'when the status is %s',
    (status) => {
      beforeEach(() => createComponent({ item: buildItem(status) }));

      it('renders an approve hint', () => {
        expect(findIdeReadOnlyNote().text()).toBe('Approve in the IDE');
      });
    },
  );

  it('keeps the title and metadata line from the row', () => {
    expect(findTitle().text()).toBe('Fix the login bug');
    expect(findMetadata().text()).toContain('42');
  });
});
