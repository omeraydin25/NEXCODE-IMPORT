import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AgentSessionCliInboxItem from 'ee/ai/duo_agents_platform/panel/agent_session_cli_inbox_item.vue';
import InboxRow from 'ee/ai/duo_agents_platform/panel/inbox_row.vue';
import { buildInboxRowItem } from '../../mocks';

describe('AgentSessionCliInboxItem', () => {
  let wrapper;

  const buildItem = (status = 'INPUT_REQUIRED') =>
    buildInboxRowItem({
      status,
      humanStatus: status.toLowerCase(),
      sourceType: 'DUO_CLI_INTERACTIVE',
    });
  const item = buildItem();

  const createComponent = (props = { item }) => {
    wrapper = shallowMountExtended(AgentSessionCliInboxItem, {
      propsData: props,
      stubs: { InboxRow },
      mocks: { $router: { push: jest.fn() } },
    });
  };

  beforeEach(() => createComponent());

  const findInboxRow = () => wrapper.findComponent(InboxRow);
  const findIconColumn = () => wrapper.findByTestId('item-icon');
  const findCliIcon = () => findIconColumn().findComponentByTestId('item-cli-icon');
  const findCliLabel = () => wrapper.findByTestId('item-cli-label');
  const findStatusLabel = () => wrapper.findByTestId('item-status-label');
  const findCliReadOnlyNote = () => wrapper.findByTestId('item-cli-readonly-note');
  const findTitle = () => wrapper.findByTestId('item-title');
  const findMetadata = () => wrapper.findByTestId('item-metadata');

  it('hands the item to the row', () => {
    expect(findInboxRow().props('item')).toBe(item);
  });

  it('renders a decorative terminal icon', () => {
    expect(findCliIcon().exists()).toBe(true);
    expect(findCliIcon().props('name')).toBe('terminal');
    expect(findCliIcon().attributes('aria-hidden')).toBe('true');
  });

  it('renders the "CLI" label in place of a status', () => {
    expect(findCliLabel().text()).toBe('CLI');
    expect(findStatusLabel().exists()).toBe(false);
  });

  it('renders the read-only note under the title', () => {
    expect(findCliReadOnlyNote().text()).toBe('Read-only on the web');
  });

  describe.each(['PLAN_APPROVAL_REQUIRED', 'TOOL_CALL_APPROVAL_REQUIRED'])(
    'when the status is %s',
    (status) => {
      beforeEach(() => createComponent({ item: buildItem(status) }));

      it('renders an approve hint', () => {
        expect(findCliReadOnlyNote().text()).toBe('Approve in the CLI');
      });
    },
  );

  it('keeps the title and metadata line from the row', () => {
    expect(findTitle().text()).toBe('Fix the login bug');
    expect(findMetadata().text()).toContain('42');
  });
});
