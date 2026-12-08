import { waitFor } from '@testing-library/vue';
import { parse } from 'graphql';
import Vue from 'vue';
import VueApollo from 'vue-apollo';
import setWindowLocation from 'helpers/set_window_location_helper';
import {
  fullMount,
  getText,
  screen,
  setInputValue,
  waitAndClick,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';
import { lastRequestVariables } from 'ee_jest/integration/core/operation_helpers';
import { setFeatureFlags } from 'ee_jest/integration/helpers/setup_utils';
import { setFixtureData, setFixtureItemsCount } from 'ee_jest/integration/core/fixture_utils';
import createDefaultClient from '~/lib/graphql';
import { server } from 'ee_jest/integration/server';
import PipelinesApp from '~/ci/pipelines_page/pipelines_app.vue';
import baseFixture from 'test_fixtures/graphql/pipelines/get_pipelines.query.graphql.json';
import { activateNameFilterFixture, resetNameFilterFixture } from './handlers';

Vue.use(VueApollo);
const apolloProvider = new VueApollo({ defaultClient: createDefaultClient() });
const fullPath = 'frontend-fixtures/pipelines-project';
const name = 'Nightly "release" + тест 🧪 & ? = # % \\ build';
const findTermInput = () => screen.queryByTestId('filtered-search-term-input');
const findTokenInput = () => screen.queryByTestId('filtered-search-token-segment-input');
let requestQueries = {};

const captureQuery = async ({ request }) => {
  if (!new URL(request.url).pathname.endsWith('/api/graphql')) return;

  const body =
    request.method === 'GET'
      ? Object.fromEntries(new URL(request.url).searchParams)
      : await request.clone().json();
  requestQueries[body.operationName] = body.query;
};

beforeAll(() => server.events.on('request:start', captureQuery));
afterAll(() => server.events.removeListener('request:start', captureQuery));

// One template prevents related pipeline nodes from overwriting names in Apollo's cache.
const singleNodeFixture = setFixtureData(baseFixture, { path: 'project.pipelines.nodes' }, [
  baseFixture.data.project.pipelines.nodes[0],
]);
const paginatedFixture = setFixtureItemsCount({
  fixture: singleNodeFixture,
  lookupKey: 'pipelines',
  itemCount: 16,
});
const namedPaginatedFixture = setFixtureData(
  paginatedFixture,
  { path: 'project.pipelines.nodes' },
  paginatedFixture.data.project.pipelines.nodes.map((pipeline) => ({
    ...pipeline,
    name: 'Nightly build',
  })),
);
const emptyFixture = setFixtureItemsCount({
  fixture: baseFixture,
  lookupKey: 'pipelines',
  itemCount: 0,
});

const mountPage = (params = {}) =>
  fullMount(PipelinesApp, {
    apolloProvider,
    propsData: { params },
    provide: {
      fullPath,
      projectId: '2',
      defaultBranchName: 'main',
      hasGitlabCi: true,
      newPipelinePath: `/${fullPath}/-/pipelines/new`,
      pipelinesAnalyticsPath: '',
      identityVerificationRequired: false,
      identityVerificationPath: '/identity_verification',
    },
  });

const pressKey = (key) => {
  findTokenInput().dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true }));
};

// The count query shares the list query document, so the name lands in both.
const expectNameInRequests = (expectedName) =>
  waitFor(() => {
    expect(lastRequestVariables('getPipelines').name).toBe(expectedName);
    expect(lastRequestVariables('getAllPipelinesCount').name).toBe(expectedName);
  });

const expectNameInList = (expectedName) =>
  waitFor(() => expect(lastRequestVariables('getPipelines').name).toBe(expectedName));

const expectNameInDocuments = (
  expected,
  operationNames = ['getPipelines', 'getAllPipelinesCount'],
) => {
  operationNames.forEach((operationName) => {
    const operation = parse(requestQueries[operationName]).definitions.find(
      ({ kind }) => kind === 'OperationDefinition',
    );
    const pipelines = operation.selectionSet.selections[0].selectionSet.selections.find(
      (field) => field.name.value === 'pipelines',
    );

    expect(
      operation.variableDefinitions.some(({ variable }) => variable.name.value === 'name'),
    ).toBe(expected);
    expect(pipelines.arguments.some((argument) => argument.name.value === 'name')).toBe(expected);
  });
};

describe.each([false, true])(
  'Pipeline name filtering with POST caching set to %s',
  (etagCachingPostRequests) => {
    beforeEach(async () => {
      requestQueries = {};
      setFeatureFlags({ etagCachingPostRequests, pipelineNameFilter: true });
      await apolloProvider.defaultClient.cache.reset();
    });

    afterEach(() => {
      resetNameFilterFixture();
    });

    it('sends a zero-width no-break space name restored from the URL to both queries', async () => {
      const zeroWidthName = '\uFEFF';
      setWindowLocation(`/${fullPath}/-/pipelines?name=${encodeURIComponent(zeroWidthName)}`);
      mountPage();

      await expectNameInRequests(zeroWidthName);
      expectNameInDocuments(true);
      await waitForElement(() => screen.queryByText('Pipeline name'));
      expect(new URL(window.location.href).searchParams.get('name')).toBe(zeroWidthName);
    });

    describe('when opening a shared filtered URL', () => {
      beforeEach(() => {
        setWindowLocation(
          `/${fullPath}/-/pipelines?name=${encodeURIComponent(name)}&status=failed`,
        );
        mountPage({ status: 'failed' });
      });

      it('restores the exact name and status without fetching an All count', async () => {
        await expectNameInList(name);
        expectNameInDocuments(true, ['getPipelines']);

        expect(lastRequestVariables('getPipelines').status).toBe('FAILED');
        expect(requestQueries).not.toHaveProperty('getAllPipelinesCount');
        expect(screen.getByText(name)).not.toBe(null);
      });

      it('clears the name from both requests and the actual URL', async () => {
        await expectNameInList(name);
        await waitAndClick(() => screen.queryByRole('button', { name: 'Clear' }));
        await waitAndClick(() => screen.queryByTestId('search-button'));
        await expectNameInRequests(undefined);

        expect(new URL(window.location.href).searchParams.has('name')).toBe(false);
        expect(lastRequestVariables('getAllPipelinesCount')).toEqual({ fullPath });
        expect(screen.queryByText(name)).toBe(null);
      });
    });

    it('shows the filtered empty state for a status filter when the name flag is enabled', async () => {
      activateNameFilterFixture(emptyFixture);
      setWindowLocation(`/${fullPath}/-/pipelines?status=failed`);
      mountPage({ status: 'failed' });

      await expectNameInRequests(undefined);
      await waitForElement(() => screen.queryByText('No pipelines match your filters.'));

      expect(lastRequestVariables('getPipelines').status).toBe('FAILED');
      expect(screen.queryByTestId('filtered-search-input')).not.toBe(null);
    });

    describe('when the named results span multiple pages', () => {
      beforeEach(() => {
        activateNameFilterFixture(namedPaginatedFixture);
        setWindowLocation(`/${fullPath}/-/pipelines?name=Nightly+build`);
        mountPage();
      });

      it('renders matching rows and the total count while preserving the name on the next page', async () => {
        await expectNameInRequests('Nightly build');
        await waitFor(() => {
          expect(screen.queryAllByTestId('pipeline-table-row')).toHaveLength(15);
          expect(getText(screen.getByTestId('pipelines-tab-all'))).toBe('All 16');
        });
        const firstPageRows = screen.getAllByTestId('pipeline-url-link').map((row) => getText(row));
        firstPageRows.forEach((text) => expect(text).toMatch(/^#\d+ Nightly build$/));
        expect(lastRequestVariables('getPipelines').after).toBe(null);

        await waitAndClick(() => screen.queryByTestId('nextButton'));

        await waitFor(() => {
          expect(screen.queryAllByTestId('pipeline-table-row')).toHaveLength(1);
          expect(getText(screen.getByTestId('pipeline-url-link'))).toMatch(/^#\d+ Nightly build$/);
          expect(getText(screen.getByTestId('pipelines-tab-all'))).toBe('All 16');
        });
        expect(firstPageRows).not.toContain(getText(screen.getByTestId('pipeline-url-link')));
        expect(lastRequestVariables('getPipelines')).toMatchObject({
          name: 'Nightly build',
          first: 15,
          after: expect.any(String),
        });
        expect(lastRequestVariables('getAllPipelinesCount').name).toBe('Nightly build');
        expect(new URL(window.location.href).searchParams.get('name')).toBe('Nightly build');
      });
    });

    describe.each([false, undefined])('when pipelineNameFilter is %s', (pipelineNameFilter) => {
      beforeEach(() => {
        setFeatureFlags({ pipelineNameFilter });
        setWindowLocation(
          `/${fullPath}/-/pipelines?name=${encodeURIComponent(name)}&status=failed`,
        );
      });

      describe('when there are pipelines', () => {
        beforeEach(() => mountPage({ name, status: 'failed' }));

        it('loads existing filters without exposing the name token or sending the new GraphQL argument', async () => {
          await expectNameInRequests(undefined);
          expectNameInDocuments(false);
          expect(lastRequestVariables('getPipelines').status).toBe('FAILED');
          expect(lastRequestVariables('getAllPipelinesCount').status).toBe('FAILED');
          await waitForElement(() => screen.queryByRole('table'));
          expect(screen.queryByText(name)).toBe(null);

          const input = await waitForElement(findTermInput);
          input.focus();
          await waitForElement(() => screen.queryByText('Trigger author'));
          expect(screen.queryByText('Pipeline name')).toBe(null);
        });
      });

      describe('when there are no pipelines', () => {
        beforeEach(() => {
          activateNameFilterFixture(emptyFixture);
          mountPage({ name, status: 'failed' });
        });

        it('preserves the existing empty state and status filter', async () => {
          await expectNameInRequests(undefined);
          expectNameInDocuments(false);
          await waitForElement(() => screen.queryByText('There are currently no pipelines.'));
          expect(lastRequestVariables('getPipelines').status).toBe('FAILED');
          expect(screen.queryByText('No pipelines match your filters.')).toBe(null);
          expect(screen.queryByTestId('filtered-search-input')).not.toBe(null);
        });
      });
    });

    describe('when entering a name alongside an existing status filter', () => {
      beforeEach(async () => {
        setWindowLocation(`/${fullPath}/-/pipelines?status=failed`);
        mountPage({ status: 'failed' });
        const input = await waitForElement(findTermInput);
        input.focus();
        await waitForElement(findTokenInput);
        setInputValue(findTokenInput(), 'Pipeline');
        const suggestion = await waitForElement(
          () =>
            screen
              .queryAllByTestId('filtered-search-suggestion')
              .find((item) => getText(item) === 'Pipeline name') ?? null,
        );
        suggestion.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }));
        await waitFor(() => expect(findTokenInput().value).toBe(''));
        activateNameFilterFixture(emptyFixture);
        setInputValue(findTokenInput(), name);
        await waitFor(() => expect(findTokenInput().value).toBe(name));
        await pressKey('Enter');
      });

      it('sends the literal name, shares it in the URL, and keeps search available for empty results', async () => {
        await expectNameInList(name);
        await waitForElement(() => screen.queryByText('No pipelines match your filters.'));

        expect(lastRequestVariables('getPipelines').status).toBe('FAILED');
        expect(lastRequestVariables('getAllPipelinesCount')).toEqual({
          fullPath,
          status: 'FAILED',
        });
        expect(Object.fromEntries(new URL(window.location.href).searchParams)).toEqual({
          name,
          status: 'failed',
          scope: 'all',
        });
        expect(screen.queryByTestId('filtered-search-input')).not.toBe(null);
        expect(findTokenInput().value).toBe(name);
      });
    });
  },
);
