import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import BoardSkeleton from '~/work_items/board/components/board_skeleton.vue';
import WorkItemCardSkeleton from '~/work_items/board/components/work_item_card_skeleton.vue';

describe('BoardSkeleton', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = shallowMountExtended(BoardSkeleton, { propsData: props });
  };

  const findColumns = () => wrapper.findAllByTestId('board-skeleton-column');

  it('renders four columns of card skeletons by default', () => {
    createComponent();

    expect(findColumns()).toHaveLength(4);
    expect(wrapper.findAllComponents(WorkItemCardSkeleton)).toHaveLength(12);
  });

  it('renders the given number of columns', () => {
    createComponent({ columnCount: 2 });

    expect(findColumns()).toHaveLength(2);
  });

  it('announces the loading state to screen readers', () => {
    createComponent();

    expect(wrapper.find('[role="status"]').text()).toBe('Loading');
  });
});
