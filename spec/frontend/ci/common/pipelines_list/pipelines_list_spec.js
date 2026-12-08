import { GlKeysetPagination, GlLoadingIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import PipelinesList from '~/ci/common/pipelines_list/pipelines_list.vue';
import PipelinesTable from '~/ci/common/pipelines_table.vue';
import PipelinesEmptyState from '~/ci/common/empty_state/pipelines_empty_state.vue';
import PipelinesErrorState from '~/ci/common/empty_state/pipelines_error_state.vue';

const pipelines = [{ id: 'gid://gitlab/Ci::Pipeline/1' }, { id: 'gid://gitlab/Ci::Pipeline/2' }];

describe('PipelinesList', () => {
  let wrapper;

  const createComponent = ({ props = {}, slots = {} } = {}) => {
    wrapper = shallowMountExtended(PipelinesList, {
      propsData: { pipelines, ...props },
      slots,
      stubs: { PipelinesEmptyState, PipelinesTable },
    });
  };

  const findTable = () => wrapper.findComponent(PipelinesTable);
  const findLoadingIcon = () => wrapper.findComponent(GlLoadingIcon);
  const findEmptyState = () => wrapper.findComponent(PipelinesEmptyState);
  const findErrorState = () => wrapper.findComponent(PipelinesErrorState);
  const findPagination = () => wrapper.findComponent(GlKeysetPagination);

  it('renders only the loading icon while loading', () => {
    createComponent({ props: { isLoading: true, hasError: true } });

    expect(findLoadingIcon().exists()).toBe(true);
    expect(findErrorState().exists()).toBe(false);
    expect(findTable().exists()).toBe(false);
  });

  it('renders the error state', () => {
    createComponent({ props: { hasError: true } });

    expect(findErrorState().exists()).toBe(true);
    expect(findTable().exists()).toBe(false);
  });

  describe('without pipelines', () => {
    it('renders the empty state', () => {
      createComponent({ props: { pipelines: [] } });

      expect(findEmptyState().props('title')).toBe('There are currently no pipelines.');
      expect(findTable().exists()).toBe(false);
    });

    it('renders the empty state slots', () => {
      createComponent({
        props: { pipelines: [] },
        slots: {
          'empty-state-description': '<p data-testid="description">Description</p>',
          'empty-state-actions': '<button data-testid="action">Run</button>',
        },
      });

      expect(wrapper.findByTestId('description').exists()).toBe(true);
      expect(wrapper.findByTestId('action').exists()).toBe(true);
    });
  });

  describe('with pipelines', () => {
    it('renders the table', () => {
      createComponent({ props: { isCreatingPipeline: true } });

      expect(findTable().props()).toMatchObject({ pipelines, isCreatingPipeline: true });
      expect(findEmptyState().exists()).toBe(false);
    });

    it('renders the table slots', () => {
      createComponent({
        slots: {
          'before-table': '<div data-testid="before-table" />',
          'table-header-actions': '<button data-testid="header-action">Run</button>',
        },
      });

      expect(wrapper.findByTestId('before-table').exists()).toBe(true);
      expect(wrapper.findByTestId('header-action').exists()).toBe(true);
    });

    it.each(['cancel-pipeline', 'retry-pipeline', 'job-action-executed'])(
      'forwards %s from the table',
      (event) => {
        createComponent();

        findTable().vm.$emit(event, pipelines[0]);

        expect(wrapper.emitted(event)).toEqual([[pipelines[0]]]);
      },
    );
  });

  describe('pagination', () => {
    it('is hidden when there is only one page', () => {
      createComponent({ props: { pageInfo: { hasNextPage: false, hasPreviousPage: false } } });

      expect(findPagination().exists()).toBe(false);
    });

    it.each(['next', 'prev'])('emits %s', (event) => {
      createComponent({ props: { pageInfo: { hasNextPage: true, endCursor: 'end' } } });

      expect(findPagination().props('endCursor')).toBe('end');

      findPagination().vm.$emit(event);

      expect(wrapper.emitted(event)).toHaveLength(1);
    });
  });
});
