import { join } from 'node:path';
import { HttpResponse } from 'msw';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';

const GRAPHQL_FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/graphql/wikis/integration/');
const REST_FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/wikis/integration/');

const { wikiPageQuery, wikiPageQueryGroup, autoCommitMessagePreference } =
  loadFixturesMap(GRAPHQL_FIXTURES_PATH);
const {
  projectWikiPageContent,
  groupWikiPageContent,
  projectWikiAttachmentUpload,
  groupWikiAttachmentUpload,
} = loadFixturesMap(REST_FIXTURES_PATH);

export const PROJECT_WIKI_ATTACHMENTS_PATH = /\/api\/v4\/projects\/[^/]+\/wikis\/attachments$/;
export const GROUP_WIKI_ATTACHMENTS_PATH = /\/api\/v4\/groups\/[^/]+\/wikis\/attachments$/;

const OPERATION_HANDLERS = {
  wikiPageQuery: ({ variables }) => (variables.namespaceId ? wikiPageQueryGroup : wikiPageQuery),
  AutoCommitMessagePreference: () => autoCommitMessagePreference,
};

export function handleWikiOperation({ operationName, variables }) {
  const handler = OPERATION_HANDLERS[operationName];

  if (!handler) {
    return null;
  }

  return HttpResponse.json(handler({ variables }));
}

export const wikiRestEndpoints = [
  {
    name: 'projectWikiPageContent',
    method: 'get',
    path: /\/api\/v4\/projects\/[^/]+\/wikis\/[^/?]+(\?|$)/,
    response: projectWikiPageContent,
  },
  {
    name: 'groupWikiPageContent',
    method: 'get',
    path: /\/api\/v4\/groups\/[^/]+\/wikis\/[^/?]+(\?|$)/,
    response: groupWikiPageContent,
  },
  {
    name: 'projectWikiAttachmentUpload',
    method: 'post',
    path: PROJECT_WIKI_ATTACHMENTS_PATH,
    response: projectWikiAttachmentUpload,
  },
  {
    name: 'groupWikiAttachmentUpload',
    method: 'post',
    path: GROUP_WIKI_ATTACHMENTS_PATH,
    response: groupWikiAttachmentUpload,
  },
];
