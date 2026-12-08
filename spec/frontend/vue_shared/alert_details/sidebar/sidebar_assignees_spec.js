import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAvatar, GlCollapsibleListbox } from '@gitlab/ui';
import MockAdapter from 'axios-mock-adapter';
import axios from '~/lib/utils/axios_utils';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import SidebarAssignee from '~/vue_shared/alert_details/components/sidebar/sidebar_assignee.vue';
import SidebarAssignees from '~/vue_shared/alert_details/components/sidebar/sidebar_assignees.vue';
import AlertSetAssignees from '~/vue_shared/alert_details/graphql/mutations/alert_set_assignees.mutation.graphql';
import createMockApollo from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { useConfigurePathHelpers } from 'helpers/configure_path_helpers';
import mockAlerts from '../mocks/alerts.json';

const mockAlert = mockAlerts[0];

describe('Alert Details Sidebar Assignees', () => {
  let wrapper;
  let requestHandlers;
  let mock;

  const mockPath = '/-/autocomplete/users.json';
  const mockUrlRoot = '/gitlab';
  const expectedUrl = `${mockUrlRoot}${mockPath}`;

  const mockUsers = [
    {
      avatar_url:
        'https://www.gravatar.com/avatar/e64c7d89f26bd1972efa854d13d7dd61?s=80&d=identicon',
      id: 1,
      name: 'User 1',
      username: 'root',
      webUrl: 'https://gitlab:3443/root',
    },
    {
      avatar_url:
        'https://www.gravatar.com/avatar/e64c7d89f26bd1972efa854d13d7dd61?s=80&d=identicon',
      id: 2,
      name: 'User 2',
      username: 'not-root',
      webUrl: 'https://gitlab:3443/non-root',
    },
  ];

  const findAssigned = () => wrapper.findByTestId('assigned-users');
  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findEditButton = () => wrapper.findComponentByTestId('edit-button');
  const findUnassigned = () => wrapper.findComponentByTestId('unassigned-users');

  const mockDefaultHandler = (errors = []) =>
    jest.fn().mockResolvedValue({
      data: {
        issuableSetAssignees: {
          errors,
          issuable: {
            id: 'id',
            iid: 'iid',
            assignees: {
              nodes: [],
            },
            notes: {
              nodes: [],
            },
          },
        },
      },
    });
  const createMockApolloProvider = (handlers) => {
    Vue.use(VueApollo);
    requestHandlers = handlers;

    return createMockApollo([[AlertSetAssignees, handlers]]);
  };

  function createComponent({
    props,
    handlers = mockDefaultHandler(),
    mountFn = shallowMountExtended,
  } = {}) {
    wrapper = mountFn(SidebarAssignees, {
      apolloProvider: createMockApolloProvider(handlers),
      propsData: {
        alert: { ...mockAlert },
        ...props,
        projectPath: 'projectPath',
        projectId: '1',
      },
    });
  }

  useConfigurePathHelpers(mockUrlRoot);

  beforeEach(() => {
    mock = new MockAdapter(axios);

    mock.onGet(expectedUrl).reply(HTTP_STATUS_OK, mockUsers);
    createComponent({
      props: { alert: mockAlert },
    });
  });

  it('renders a listbox with an unassigned option and an assignee group', async () => {
    await waitForPromises();

    expect(findListbox().props()).toMatchObject({
      selected: '',
      searchable: true,
      headerText: 'Select assignees',
      toggleText: 'Select assignee',
      positioningStrategy: 'fixed',
    });
    expect(findListbox().props('items')).toEqual([
      {
        text: 'Unassigned',
        textSrOnly: true,
        options: [{ value: '', text: 'Unassigned' }],
      },
      {
        text: 'Assignee',
        options: mockUsers.map((user) => ({
          value: user.username,
          text: user.name,
          user: { ...user, active: false },
        })),
      },
    ]);
  });

  it('renders users with the assignee item', async () => {
    createComponent({ mountFn: mountExtended });
    await waitForPromises();

    expect(wrapper.findAllComponents(SidebarAssignee)).toHaveLength(mockUsers.length);
    expect(wrapper.findAllComponents(SidebarAssignee).at(0).props('user')).toMatchObject(
      mockUsers[0],
    );
  });

  it('is hidden until the edit button is clicked', async () => {
    expect(findListbox().classes()).toContain('gl-hidden');

    await findEditButton().vm.$emit('click');

    expect(findListbox().classes()).not.toContain('gl-hidden');
  });

  it('opens the listbox when the edit button is clicked', async () => {
    createComponent({ mountFn: mountExtended });
    await waitForPromises();

    const toggle = findListbox().find('button[aria-haspopup]');
    expect(toggle.attributes('aria-expanded')).toBe('false');

    await findEditButton().trigger('click');
    await waitForPromises();

    expect(findListbox().classes()).not.toContain('gl-hidden');
    expect(toggle.attributes('aria-expanded')).toBe('true');
  });

  it('hides the listbox when it is closed', async () => {
    await findEditButton().vm.$emit('click');
    await findListbox().vm.$emit('hidden');

    expect(findListbox().classes()).toContain('gl-hidden');
  });

  it('searches users when the listbox search changes', async () => {
    await waitForPromises();
    findListbox().vm.$emit('search', ' not-root ');
    jest.advanceTimersByTime(250);
    await waitForPromises();

    expect(mock.history.get.at(-1).params).toMatchObject({ search: 'not-root' });
  });

  it('calls `AlertSetAssignees` mutation and variables containing `iid`, `assigneeUsernames`, & `projectPath`', async () => {
    await waitForPromises();
    findListbox().vm.$emit('select', 'root');

    expect(requestHandlers).toHaveBeenCalledWith({
      iid: '1527542',
      assigneeUsernames: ['root'],
      fullPath: 'projectPath',
    });
  });

  it('emits an error when request contains error messages', async () => {
    createComponent({
      handlers: mockDefaultHandler(['There was a problem for sure.']),
    });
    await waitForPromises();

    findListbox().vm.$emit('select', 'root');

    await waitForPromises();
    expect(wrapper.emitted('alert-error')).toHaveLength(1);
  });

  it('unassigns when the unassigned option is selected', async () => {
    createComponent({ props: { alert: mockAlerts[1] } });
    await waitForPromises();
    findListbox().vm.$emit('select', '');

    expect(requestHandlers).toHaveBeenCalledWith({
      iid: mockAlerts[1].iid,
      assigneeUsernames: [''],
      fullPath: 'projectPath',
    });
  });

  it('stops updating and cancels loading when the request fails', () => {
    expect(findUnassigned().text()).toBe('assign yourself');
  });

  it('assigns the current user when "assign yourself" is clicked', () => {
    gon.current_username = 'current-user';
    findUnassigned().vm.$emit('click');

    expect(requestHandlers).toHaveBeenCalledWith({
      iid: '1527542',
      assigneeUsernames: ['current-user'],
      fullPath: 'projectPath',
    });
  });

  it('shows a user avatar, username and full name when a user is set', () => {
    createComponent({
      props: { alert: mockAlerts[1] },
    });

    expect(findAssigned().findComponent(GlAvatar).props('src')).toBe('/url');
    expect(findAssigned().find('.dropdown-menu-user-full-name').text()).toBe('root');
    expect(findAssigned().find('.dropdown-menu-user-username').text()).toBe('@root');
  });
});
