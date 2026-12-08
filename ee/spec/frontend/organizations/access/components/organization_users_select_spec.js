import { GlAvatar, GlCollapsibleListbox } from '@gitlab/ui';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import createMockApollo from 'helpers/mock_apollo_helper';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import waitForPromises from 'helpers/wait_for_promises';
import OrganizationUsersSelect from 'ee/organizations/access/components/organization_users_select.vue';
import searchOrganizationUsers from 'ee/organizations/access/graphql/queries/search_organization_users.query.graphql';
import { DEFAULT_DEBOUNCE_AND_THROTTLE_MS } from '~/lib/utils/constants';

Vue.use(VueApollo);

const ORGANIZATION_GID = 'gid://gitlab/Organizations::Organization/1';

const user = (id, name, username) => ({
  __typename: 'UserCore',
  id: `gid://gitlab/User/${id}`,
  name,
  username,
  avatarUrl: null,
});

const CASEY = user(7, 'Casey Wu', 'cwu');
const DREW = user(8, 'Drew Park', 'dpark');
const ROBIN = user(9, 'Robin Hale', 'rhale');

const usersResponse = (users) => ({
  data: {
    organization: {
      __typename: 'Organization',
      id: ORGANIZATION_GID,
      organizationUsers: {
        __typename: 'OrganizationUserConnection',
        nodes: users.map((u, index) => ({
          __typename: 'OrganizationUser',
          id: `gid://gitlab/Organizations::OrganizationUser/${index}`,
          user: u,
        })),
      },
    },
  },
});

describe('OrganizationAccessUsersSelect', () => {
  let wrapper;
  let usersHandler;

  const createComponent = ({
    handler = jest.fn().mockResolvedValue(usersResponse([CASEY, DREW, ROBIN])),
  } = {}) => {
    usersHandler = handler;
    wrapper = shallowMountExtended(OrganizationUsersSelect, {
      apolloProvider: createMockApollo([[searchOrganizationUsers, usersHandler]]),
      provide: { organizationGid: ORGANIZATION_GID },
      propsData: { toggleId: 'members-toggle' },
      stubs: { GlCollapsibleListbox },
    });
  };

  const findListbox = () => wrapper.findComponent(GlCollapsibleListbox);
  const findItemValues = () =>
    findListbox()
      .props('items')
      .map(({ value }) => value);
  const select = async (ids) => {
    findListbox().vm.$emit('select', ids);
    await waitForPromises();
  };
  // The query is debounced, including the first load.
  const settle = async () => {
    jest.advanceTimersByTime(DEFAULT_DEBOUNCE_AND_THROTTLE_MS);
    await waitForPromises();
  };
  const search = async (term) => {
    findListbox().vm.$emit('search', term);
    await nextTick();
    await settle();
  };

  describe('when it loads', () => {
    beforeEach(async () => {
      createComponent();
      await settle();
    });

    it('lists organization members from organizationUsers', () => {
      expect(usersHandler).toHaveBeenCalledWith({
        organizationId: ORGANIZATION_GID,
        search: null,
        first: 20,
      });
      expect(findItemValues()).toEqual([CASEY.id, DREW.id, ROBIN.id]);
    });

    it('renders a searchable multi-select with the toggle id', () => {
      expect(findListbox().props()).toMatchObject({
        toggleId: 'members-toggle',
        multiple: true,
        searchable: true,
        toggleText: 'Select members',
        noResultsText: 'No matching organization members.',
      });
    });

    it('renders each member with an avatar and username', () => {
      expect(wrapper.findAllComponents(GlAvatar)).toHaveLength(3);
      expect(findListbox().text()).toContain('@cwu');
    });

    it('marks the avatars as decorative', () => {
      expect(wrapper.findComponent(GlAvatar).props('alt')).toBe('');
    });
  });

  describe('when members are selected', () => {
    beforeEach(async () => {
      createComponent();
      await settle();
    });

    it('emits the selected users', async () => {
      await select([CASEY.id, DREW.id]);

      expect(wrapper.emitted('input')).toEqual([[[CASEY, DREW]]]);
    });

    it('names up to two members in the toggle', async () => {
      await select([CASEY.id, DREW.id]);

      expect(findListbox().props('toggleText')).toBe('Casey Wu, Drew Park');
    });

    it('counts the rest when more than two are selected', async () => {
      await select([CASEY.id, DREW.id, ROBIN.id]);

      expect(findListbox().props('toggleText')).toBe('Casey Wu, Drew Park, and 1 more');
    });
  });

  describe('when the user searches', () => {
    beforeEach(async () => {
      createComponent();
      await settle();
      await select([CASEY.id]);
      usersHandler.mockResolvedValue(usersResponse([ROBIN]));
      await search('  rob ');
    });

    it('searches organizationUsers with the trimmed term', () => {
      expect(usersHandler).toHaveBeenLastCalledWith({
        organizationId: ORGANIZATION_GID,
        search: 'rob',
        first: 20,
      });
    });

    it('keeps the selected member listed above the results', () => {
      expect(findItemValues()).toEqual([CASEY.id, ROBIN.id]);
      expect(findListbox().props('selected')).toEqual([CASEY.id]);
    });
  });

  describe('when the search fails', () => {
    beforeEach(async () => {
      createComponent({ handler: jest.fn().mockRejectedValue(new Error('denied')) });
      await settle();
    });

    it('says the members could not be searched', () => {
      expect(findListbox().props('noResultsText')).toBe(
        'Members could not be searched. Try again later.',
      );
    });
  });
});
