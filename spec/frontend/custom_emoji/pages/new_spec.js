import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import NewPage from '~/custom_emoji/pages/new.vue';
import CreateForm from '~/custom_emoji/components/form.vue';
import PageHeading from '~/vue_shared/components/page_heading.vue';

describe('Custom emoji new page', () => {
  let wrapper;
  const push = jest.fn();

  const createComponent = () => {
    wrapper = shallowMountExtended(NewPage, {
      mocks: { $router: { push } },
    });
  };

  beforeEach(() => {
    createComponent();
  });

  it('renders the page heading', () => {
    expect(wrapper.findComponent(PageHeading).props('heading')).toBe('Create new emoji');
  });

  describe('when the form is saved', () => {
    beforeEach(() => {
      wrapper.findComponent(CreateForm).vm.$emit('saved');
    });

    it('goes back to the custom emoji list', () => {
      expect(push).toHaveBeenCalledWith('/');
    });
  });
});
