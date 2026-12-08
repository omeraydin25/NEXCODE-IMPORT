import { markRepositoryContent } from '~/repository/utils/performance';
import { performanceMarkAndMeasure } from '~/performance/utils';

jest.mock('~/performance/utils');

describe('markRepositoryContent', () => {
  const names = {
    mark: 'repository-last-commit-rendered',
    treeMeasure: 'Repository File List: Last commit',
    blobMeasure: 'Repository File Viewer: Last commit',
  };

  beforeEach(() => {
    jest.spyOn(performance, 'clearMarks');
  });

  it.each`
    route                      | measure
    ${{ name: 'blobPath' }}    | ${{ name: names.blobMeasure, start: 'repository-blob-load-start' }}
    ${{ name: 'treePath' }}    | ${{ name: names.treeMeasure, start: 'repository-tree-load-start' }}
    ${{ name: 'projectRoot' }} | ${{ name: names.treeMeasure, start: 'repository-tree-load-start' }}
    ${undefined}               | ${{ name: names.treeMeasure, start: 'repository-tree-load-start' }}
  `('measures from the start of the visit for route $route', ({ route, measure }) => {
    markRepositoryContent(route, names);

    expect(performanceMarkAndMeasure).toHaveBeenCalledWith({
      mark: names.mark,
      measures: [measure],
      sync: true,
    });
  });

  it('clears the mark from the previous visit first', () => {
    markRepositoryContent({ name: 'blobPathDecoded' }, names);

    expect(performance.clearMarks).toHaveBeenCalledWith(names.mark);
    expect(performance.clearMarks.mock.invocationCallOrder[0]).toBeLessThan(
      performanceMarkAndMeasure.mock.invocationCallOrder[0],
    );
  });
});
