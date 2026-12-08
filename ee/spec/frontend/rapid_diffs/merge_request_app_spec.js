import MockAdapter from 'axios-mock-adapter';
import { createTestingPinia } from '@pinia/testing';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { setHTMLFixture } from 'helpers/fixtures';
import waitForPromises from 'helpers/wait_for_promises';
import createDefaultClient from '~/lib/graphql';
import { createAlert } from '~/alert';
import { createMergeRequestRapidDiffsApp } from 'ee/rapid_diffs/merge_request_app';
import axios from '~/lib/utils/axios_utils';
import { HTTP_STATUS_OK } from '~/lib/utils/http_status';
import { useDiffsList } from '~/rapid_diffs/stores/diffs_list';
import { useMergeRequestDiscussions } from '~/merge_request/stores/merge_request_discussions';
import { useLegacyDiffs } from '~/diffs/stores/legacy_diffs';
import { useCodeQuality } from '~/rapid_diffs/stores/code_quality';
import { initFileBrowser } from '~/rapid_diffs/app/file_browser';
import { globalAccessorPlugin } from '~/pinia/plugins';

jest.mock('~/lib/graphql');
jest.mock('~/alert');
jest.mock('~/rapid_diffs/app/view_settings');
jest.mock('~/rapid_diffs/app/init_hidden_files_warning');
jest.mock('~/rapid_diffs/app/file_browser');
jest.mock('~/rapid_diffs/app/quirks/safari_fix');
jest.mock('~/rapid_diffs/app/quirks/content_visibility_fix');
jest.mock('~/rapid_diffs/app/init_compare_versions');
jest.mock('~/rapid_diffs/app/init_new_discussions_toggle');
jest.mock('~/rapid_diffs/app/init_line_range_selection');
jest.mock('ee/diffs/components/shared/findings_drawer.vue', () => ({
  props: ['branchRef'],
  render(h) {
    return h('div', {
      attrs: {
        'data-testid': 'findings-drawer',
        'data-has-apollo': Boolean(this.$apolloProvider),
        'data-branch-ref': this.branchRef,
      },
    });
  },
}));

Vue.use(VueApollo);

const findDrawer = () => document.querySelector('[data-testid="findings-drawer"]');

const hasInlineFindingsAdapter = (adapterList) =>
  adapterList.some((adapter) => adapter.clicks?.showInlineFindings);

describe('Merge Request Rapid Diffs app EE', () => {
  let app;
  let mockAxios;

  const appData = {
    diffsStreamUrl: '/stream',
    reloadStreamUrl: '/reload',
    diffFilesEndpoint: '/diff-files-metadata',
    shouldSortMetadataFiles: true,
    lazy: false,
  };

  const buildApp = (data = {}) => {
    setHTMLFixture(
      `
      <main>
        <div class="container-fluid" data-diffs-container>
          <div data-rapid-diffs data-app-data='${JSON.stringify({ ...appData, ...data })}'>
            <div data-view-settings></div>
            <div data-file-browser></div>
            <div data-file-browser-toggle></div>
            <div data-hidden-files-warning></div>
            <div data-stream-remaining-diffs></div>
            <div data-after-browser-toggle></div>
          </div>
        </div>
      </main>
      `,
    );
    app = createMergeRequestRapidDiffsApp();
  };

  const sastResponse = ({ status = 'PARSED', statusReason = null, added = [] } = {}) => ({
    data: {
      project: {
        mergeRequest: {
          diffHeadSha: 'abc123',
          sastReport: { status, statusReason, report: status === 'PARSED' ? { added } : null },
        },
      },
    },
  });

  const mockSastQuery = (added = []) => {
    const query = jest.fn().mockResolvedValue(sastResponse({ added }));
    createDefaultClient.mockReturnValue({ query });
    return query;
  };

  beforeAll(() => {
    Object.defineProperty(window, 'customElements', {
      value: { define: jest.fn() },
      writable: true,
    });
  });

  let pinia;

  beforeEach(() => {
    window.gon = { current_user_id: 1 };
    pinia = createTestingPinia({ plugins: [globalAccessorPlugin] });
    useLegacyDiffs();
    mockAxios = new MockAdapter(axios);
    mockAxios
      .onGet(appData.diffFilesEndpoint)
      .reply(HTTP_STATUS_OK, { diff_files: [], diffs_stats: {} });
    useDiffsList().streamRemainingDiffs.mockResolvedValue();
    useMergeRequestDiscussions().fetchNotesAndDrafts.mockResolvedValue();
    useCodeQuality().fetchCodeQuality.mockResolvedValue();
    initFileBrowser.mockResolvedValue();
  });

  afterEach(() => {
    mockAxios.restore();
    window.gon = {};
  });

  it('registers the inline findings adapter for the text viewers', () => {
    buildApp();

    expect(hasInlineFindingsAdapter(app.adapterConfig.text_inline)).toBe(true);
    expect(hasInlineFindingsAdapter(app.adapterConfig.text_parallel)).toBe(true);
  });

  it('fetches code quality on init when the endpoint is present', async () => {
    buildApp({ codequalityEndpoint: '/code-quality' });
    await app.init();

    expect(useCodeQuality(pinia).fetchCodeQuality).toHaveBeenCalled();
  });

  it('does not fetch code quality when the endpoint is absent', async () => {
    buildApp();
    await app.init();

    expect(useCodeQuality(pinia).fetchCodeQuality).not.toHaveBeenCalled();
  });

  it('fetches SAST findings when the report is available', async () => {
    const query = mockSastQuery();
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    expect(query).toHaveBeenCalledWith(
      expect.objectContaining({
        variables: { fullPath: 'group/project', iid: '1' },
        fetchPolicy: 'network-only',
        context: { featureCategory: 'vulnerability_management' },
      }),
    );
  });

  it('fetches the SAST report again until it is parsed', async () => {
    const added = [{ location: { file: 'foo.js', startLine: '1' }, severity: 'high' }];
    const query = jest
      .fn()
      .mockResolvedValueOnce(sastResponse({ status: 'PARSING' }))
      .mockResolvedValueOnce(sastResponse({ added }));
    createDefaultClient.mockReturnValue({ query });
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    expect(query).toHaveBeenCalledTimes(1);
    expect(findDrawer()).toBe(null);

    jest.runOnlyPendingTimers();
    await waitForPromises();
    await nextTick();

    expect(query).toHaveBeenCalledTimes(2);
    expect(findDrawer()).not.toBe(null);
  });

  it('stops without an alert when the SAST report is still parsing after the backoff timeout', async () => {
    const query = jest.fn().mockResolvedValue(sastResponse({ status: 'PARSING' }));
    createDefaultClient.mockReturnValue({ query });
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    // Backoff waits 2s, 4s, 8s, 16s, then 32s until 180s have passed, and rejects
    for (let i = 0; i < 10; i += 1) {
      jest.runOnlyPendingTimers();
      // eslint-disable-next-line no-await-in-loop
      await waitForPromises();
    }

    expect(query).toHaveBeenCalledTimes(10);
    expect(createAlert).not.toHaveBeenCalled();
    expect(findDrawer()).toBe(null);
  });

  it('shows an alert when the SAST report request fails', async () => {
    const error = new Error('Network error');
    createDefaultClient.mockReturnValue({ query: jest.fn().mockRejectedValue(error) });
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    expect(createAlert).toHaveBeenCalledWith(
      expect.objectContaining({
        message: 'Failed to load SAST findings. Try reloading the page.',
        captureError: true,
        error,
      }),
    );
  });

  it('shows an alert when the SAST report comparison fails', async () => {
    const query = jest
      .fn()
      .mockResolvedValue(sastResponse({ status: 'ERROR', statusReason: 'Base pipeline failed' }));
    createDefaultClient.mockReturnValue({ query });
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    expect(query).toHaveBeenCalledTimes(1);
    expect(createAlert).toHaveBeenCalledWith(
      expect.objectContaining({
        message: 'Failed to load SAST findings. Try reloading the page.',
        captureError: true,
        error: new Error('SAST report comparison failed: Base pipeline failed'),
      }),
    );
  });

  it('stops fetching the SAST report once it is parsed', async () => {
    const query = mockSastQuery();
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();

    jest.runOnlyPendingTimers();
    await waitForPromises();

    expect(query).toHaveBeenCalledTimes(1);
  });

  it('does not fetch SAST findings when the report is not available', async () => {
    const query = mockSastQuery();
    buildApp();
    await app.init();
    await waitForPromises();

    expect(query).not.toHaveBeenCalled();
  });

  it('renders the findings drawer once code quality findings are available', async () => {
    buildApp({ codequalityEndpoint: '/code-quality' });
    await app.init();

    expect(findDrawer()).toBe(null);

    const store = useCodeQuality(pinia);
    store.files = { 'foo.js': [{ line: 1, description: 'x' }] };
    store.loaded = true;
    await nextTick();

    expect(findDrawer()).not.toBe(null);
  });

  it('renders the findings drawer once SAST findings are available', async () => {
    mockSastQuery([{ location: { file: 'foo.js', startLine: '1' }, severity: 'high' }]);
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();
    await nextTick();

    expect(findDrawer()).not.toBe(null);
  });

  it('provides Apollo to the findings drawer for the code flow tab', async () => {
    mockSastQuery([{ location: { file: 'foo.js', startLine: '1' }, severity: 'high' }]);
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();
    await nextTick();

    expect(findDrawer().dataset.hasApollo).toBe('true');
  });

  it('passes the diff head SHA to the findings drawer as the branch ref', async () => {
    mockSastQuery([{ location: { file: 'foo.js', startLine: '1' }, severity: 'high' }]);
    buildApp({ sastReportAvailable: true, projectPath: 'group/project', iid: '1' });
    await app.init();
    await waitForPromises();
    await nextTick();

    expect(findDrawer().dataset.branchRef).toBe('abc123');
  });

  it('does not render the findings drawer when there are no findings', async () => {
    buildApp({ codequalityEndpoint: '/code-quality' });
    await app.init();

    useCodeQuality(pinia).loaded = true;
    await nextTick();

    expect(findDrawer()).toBe(null);
  });
});
