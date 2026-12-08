import { HttpResponse } from 'msw';
import { createFixturePaginator, setFixtureData } from 'ee_jest/integration/core/fixture_utils';

const paginatePipelines = createFixturePaginator({ lookupKey: 'pipelines' });

// The pipelines_list handlers own these operations for every other suite, so this
// handler claims them only while the name-filter spec swaps in its own recording.
let activeFixture = null;

export const activateNameFilterFixture = (fixture) => {
  activeFixture = fixture;
};

export const resetNameFilterFixture = () => {
  activeFixture = null;
};

export function handlePipelineListOperation({ operationName, variables }) {
  if (!activeFixture || !['getPipelines', 'getAllPipelinesCount'].includes(operationName)) {
    return null;
  }

  const itemCount = activeFixture.data.project.pipelines.nodes.length;
  const collection = paginatePipelines(activeFixture, variables);
  return HttpResponse.json(
    setFixtureData(collection, { path: 'project.pipelines.count' }, itemCount),
  );
}
