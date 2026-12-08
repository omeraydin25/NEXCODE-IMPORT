import { performanceMarkAndMeasure } from '~/performance/utils';
import { REPO_TREE_LOAD_START, REPO_BLOB_LOAD_START } from '~/performance/constants';

const isBlobRoute = (route) => Boolean(route?.name?.startsWith('blobPath'));

/**
 * Marks content shown on both the file list and the file viewer, such as the last commit,
 * and measures it from the start of the current visit.
 *
 * Both start marks can exist after moving between a folder and a file,
 * so the route decides which one belongs to this visit.
 */
export const markRepositoryContent = (route, { mark, treeMeasure, blobMeasure }) => {
  const measure = isBlobRoute(route)
    ? { name: blobMeasure, start: REPO_BLOB_LOAD_START }
    : { name: treeMeasure, start: REPO_TREE_LOAD_START };

  // Each visit gets its own mark.
  performance.clearMarks(mark);
  performanceMarkAndMeasure({
    mark,
    measures: [measure],
    // Measure the DOM update before paint, rather than waiting for an animation frame.
    sync: true,
  });
};
