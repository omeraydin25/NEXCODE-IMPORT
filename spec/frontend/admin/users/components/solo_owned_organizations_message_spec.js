import { GlSprintf, GlLink } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockClient } from 'helpers/mock_apollo_helper';
import SoloOwnedOrganizationsMessage from '~/admin/users/components/solo_owned_organizations_message.vue';
import getSoloOwnedOrganizationsQuery from '~/admin/users/graphql/queries/get_solo_owned_organizations.query.graphql';
import { getSoloOwnedOrganizations } from '~/admin/users/utils';
import {
  oneSoloOwnedOrganization,
  twoSoloOwnedOrganizations,
  multipleSoloOwnedOrganizations,
  multipleWithOneExtraSoloOwnedOrganizations,
  multipleWithExtrasSoloOwnedOrganizations,
} from '../mock_data';

describe('SoloOwnedOrganizationsMessage', () => {
  let wrapper;

  function createComponent({ propsData = {} } = {}) {
    wrapper = shallowMountExtended(SoloOwnedOrganizationsMessage, {
      propsData,
      stubs: {
        GlSprintf,
      },
    });
  }

  const findLinks = () => wrapper.findAllComponents(GlLink);

  it.each`
    organizations                                 | expectedMessage
    ${oneSoloOwnedOrganization}                   | ${'Organizations must have at least one owner. To delete the user, first assign a new owner to Foo 0.'}
    ${twoSoloOwnedOrganizations}                  | ${'Organizations must have at least one owner. To delete the user, first assign a new owner to Foo 0 and Foo 1.'}
    ${multipleSoloOwnedOrganizations}             | ${'Organizations must have at least one owner. To delete the user, first assign a new owner to Foo 0, Foo 1, and Foo 2.'}
    ${multipleWithOneExtraSoloOwnedOrganizations} | ${'Organizations must have at least one owner. To delete the user, first assign a new owner to Foo 0, Foo 1, Foo 2, Foo 3, Foo 4, Foo 5, Foo 6, Foo 7, Foo 8, Foo 9, and 1 other Organization.'}
    ${multipleWithExtrasSoloOwnedOrganizations}   | ${'Organizations must have at least one owner. To delete the user, first assign a new owner to Foo 0, Foo 1, Foo 2, Foo 3, Foo 4, Foo 5, Foo 6, Foo 7, Foo 8, Foo 9, and 2 other Organizations.'}
  `('renders expected message', ({ organizations, expectedMessage }) => {
    createComponent({ propsData: { organizations } });

    expect(wrapper.text()).toMatchInterpolatedText(expectedMessage);
  });

  it('renders organizations as links to their `webPath`', () => {
    createComponent({ propsData: { organizations: multipleSoloOwnedOrganizations } });

    const links = findLinks();

    expect(links.at(0).attributes('href')).toBe('/o/foo-0/-/overview');
    expect(links.at(0).text()).toBe('Foo 0');

    expect(links.at(1).attributes('href')).toBe('/o/foo-1/-/overview');
    expect(links.at(1).text()).toBe('Foo 1');

    expect(links.at(2).attributes('href')).toBe('/o/foo-2/-/overview');
    expect(links.at(2).text()).toBe('Foo 2');
  });

  describe('with organizations from `getUserOrganizations`', () => {
    beforeEach(() => {
      window.gon = { features: { uiForOrganizations: true } };
    });

    afterEach(() => {
      window.gon = {};
    });

    it('links each organization to the `webPath` that the query returns', async () => {
      const client = createMockClient([
        [
          getSoloOwnedOrganizationsQuery,
          jest.fn().mockResolvedValue({
            data: {
              user: {
                __typename: 'UserCore',
                id: 'gid://gitlab/User/1',
                organizations: {
                  __typename: 'OrganizationConnection',
                  count: 2,
                  nodes: [0, 1].map((index) => ({
                    __typename: 'Organization',
                    id: `gid://gitlab/Organizations::Organization/${index}`,
                    name: `Foo ${index}`,
                    webPath: `/o/foo-${index}/-/overview`,
                    webUrl: `http://gdk.test:3000/o/foo-${index}/-/overview`,
                  })),
                },
              },
            },
          }),
        ],
      ]);
      const organizations = await getSoloOwnedOrganizations(client, 1);

      createComponent({ propsData: { organizations } });

      expect(findLinks().wrappers.map((link) => link.attributes('href'))).toEqual([
        '/o/foo-0/-/overview',
        '/o/foo-1/-/overview',
      ]);
    });
  });
});
