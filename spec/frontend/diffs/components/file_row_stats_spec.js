import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import FileRowStats from '~/diffs/components/file_row_stats.vue';

describe('Diff file row stats', () => {
  let wrapper;

  const findAdded = () => wrapper.findByTestId('file-added-lines');
  const findRemoved = () => wrapper.findByTestId('file-removed-lines');
  const visibleText = (counter) => counter.find('[aria-hidden="true"]').text();
  const srText = (counter) => counter.find('.gl-sr-only').text();

  const createComponent = (file) => {
    wrapper = shallowMountExtended(FileRowStats, { propsData: { file } });
  };

  it('renders added and removed lines count', () => {
    createComponent({ addedLines: 20, removedLines: 10 });

    expect(visibleText(findAdded())).toBe('+20');
    expect(visibleText(findRemoved())).toBe('−10');
  });

  it('describes the counts to screen readers', () => {
    createComponent({ addedLines: 1, removedLines: 10 });

    expect(srText(findAdded())).toBe('1 line added');
    expect(srText(findRemoved())).toBe('10 lines removed');
  });

  it('omits the removed count when no lines were removed', () => {
    createComponent({ addedLines: 20, removedLines: 0 });

    expect(visibleText(findAdded())).toBe('+20');
    expect(findRemoved().exists()).toBe(false);
  });

  it('omits the added count when no lines were added', () => {
    createComponent({ addedLines: 0, removedLines: 10 });

    expect(findAdded().exists()).toBe(false);
    expect(visibleText(findRemoved())).toBe('−10');
  });
});
