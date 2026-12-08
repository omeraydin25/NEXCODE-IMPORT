import { join } from 'node:path';
import { http, HttpResponse } from 'msw';
import { isEqual } from 'lodash-es';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import {
  captureMissingOperation,
  captureRequest,
} from 'ee_jest/integration/core/operation_helpers';
import { server } from '../server';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/rich_text_editor/integration/');

const {
  previewMarkdown,
  previewMarkdownPlainText,
  previewMarkdownProjectWiki,
  previewMarkdownGroupWiki,
} = loadFixturesMap(FIXTURES_PATH);

const byParams =
  (recordings) =>
  ({ params }) =>
    recordings.find((recording) => isEqual(params, recording.params));

const byPathAndParams =
  (recordings) =>
  ({ path, params }) =>
    recordings.find((recording) => recording.path === path && isEqual(params, recording.params));

const previewHandler =
  (operationName, findRecording) =>
  async ({ request }) => {
    const { text } = await request.json();
    const { pathname: path, searchParams } = new URL(request.url);
    const params = Object.fromEntries(searchParams);

    const fixture = findRecording({ path, params });

    if (!fixture || !Object.hasOwn(fixture.previews, text)) {
      captureMissingOperation(`${operationName} ${JSON.stringify({ path, params, text })}`);
      return new HttpResponse(null, { status: 400 });
    }

    captureRequest(operationName, request, { text });
    return HttpResponse.json(fixture.previews[text]);
  };

export const installRichTextEditorHandlers = () => {
  server.use(
    http.post(
      /\/-\/wikis\/.+\/preview_markdown(\?|$)/,
      previewHandler(
        'previewMarkdownWiki',
        byPathAndParams([previewMarkdownProjectWiki, previewMarkdownGroupWiki]),
      ),
    ),
    http.post(
      /\/-\/preview_markdown(\?|$)/,
      previewHandler('previewMarkdown', byParams([previewMarkdown, previewMarkdownPlainText])),
    ),
  );
};
