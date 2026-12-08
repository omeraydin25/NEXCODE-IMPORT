import Vue from 'vue';
import VueRouter from 'vue-router';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import List from '~/custom_emoji/components/list.vue';
import routes from '~/custom_emoji/routes';
import DeleteItem from '~/custom_emoji/components/delete_item.vue';
import IndexLayout from '~/vue_shared/components/index_layout.vue';
import { CUSTOM_EMOJI } from '../mock_data';

jest.mock('~/lib/utils/datetime/locale_dateformat', () => ({
  localeDateFormat: {
    asDate: {
      format: (date) => date,
    },
  },
}));

Vue.use(VueRouter);

const router = new VueRouter({
  mode: 'history',
  routes,
});

let wrapper;

function createComponent(propsData = {}) {
  wrapper = mountExtended(List, {
    propsData: {
      customEmojis: CUSTOM_EMOJI,
      pageInfo: {},
      count: CUSTOM_EMOJI.length,
      userPermissions: { createCustomEmoji: true },
      ...propsData,
    },
    router,
  });
}

const findIndexLayout = () => wrapper.findComponent(IndexLayout);
const findNewButton = () => wrapper.findByTestId('new-custom-emoji-button');
const findTable = () => wrapper.findByRole('table');

describe('Custom emoji settings list component', () => {
  describe('layout', () => {
    beforeEach(() => {
      createComponent();
    });

    it('renders the index layout with the page heading and description', () => {
      expect(findIndexLayout().props()).toMatchObject({
        heading: 'Custom emoji',
        description: 'Custom emoji will be available to use in every project in the group.',
        loading: false,
      });
    });

    it('renders one row for each custom emoji', () => {
      expect(findTable().findAll('tbody tr')).toHaveLength(CUSTOM_EMOJI.length);
      expect(findTable().text()).toContain(':confused_husky:');
    });
  });

  describe('when loading', () => {
    beforeEach(() => {
      createComponent({ loading: true });
    });

    it('passes the loading state to the index layout', () => {
      expect(findIndexLayout().props('loading')).toBe(true);
    });

    it('does not render the table', () => {
      expect(findTable().exists()).toBe(false);
    });
  });

  describe.each`
    count | caption
    ${1}  | ${'1 custom emoji'}
    ${3}  | ${'3 custom emoji'}
  `('with a count of $count', ({ count, caption }) => {
    beforeEach(() => {
      createComponent({ count });
    });

    it(`names the table "${caption}" in its caption`, () => {
      expect(findTable().find('caption').text()).toBe(caption);
    });
  });

  describe('user permissions', () => {
    it.each`
      createCustomEmoji | visible
      ${true}           | ${true}
      ${false}          | ${false}
    `(
      'renders create new button if createCustomEmoji is $createCustomEmoji',
      ({ createCustomEmoji, visible }) => {
        createComponent({ userPermissions: { createCustomEmoji } });

        expect(findNewButton().exists()).toBe(visible);
      },
    );

    it('links the create new button to the new custom emoji page', () => {
      createComponent();

      expect(findNewButton().attributes('href')).toBe('/new');
      expect(findNewButton().text()).toBe('New custom emoji');
    });
  });

  describe('pagination', () => {
    it.each`
      emits                        | button          | pageInfo
      ${{ before: 'startCursor' }} | ${'prevButton'} | ${{ hasPreviousPage: true, startCursor: 'startCursor' }}
      ${{ after: 'endCursor' }}    | ${'nextButton'} | ${{ hasNextPage: true, endCursor: 'endCursor' }}
    `('emits $emits when $button is clicked', async ({ emits, button, pageInfo }) => {
      createComponent({ pageInfo });

      await wrapper.findComponentByTestId(button).vm.$emit('click');

      expect(wrapper.emitted('input')[0]).toEqual([emits]);
    });
  });

  describe('delete button', () => {
    it.each`
      deleteCustomEmoji | rendersText          | renders
      ${true}           | ${'renders'}         | ${true}
      ${false}          | ${'does not render'} | ${false}
    `(
      '$rendersText delete button when deleteCustomEmoji is $deleteCustomEmoji',
      ({ deleteCustomEmoji, renders }) => {
        createComponent({
          customEmojis: [{ ...CUSTOM_EMOJI[0], userPermissions: { deleteCustomEmoji } }],
        });

        expect(wrapper.findComponent(DeleteItem).exists()).toBe(renders);
      },
    );
  });
});
