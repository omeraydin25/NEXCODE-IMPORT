import { http, HttpResponse } from 'msw';
import projectWikiNewPage from 'test_fixtures/wikis/integration/project_wiki_new_page.html';
import groupWikiNewPage from 'test_fixtures/wikis/integration/group_wiki_new_page.html';
import projectWikiTemplateRaw from 'test_fixtures/wikis/integration/project_wiki_template_raw.json';
import groupWikiTemplateRaw from 'test_fixtures/wikis/integration/group_wiki_template_raw.json';
import { captureRequest } from 'ee_jest/integration/core/operation_helpers';
import { recordedDataset } from 'ee_jest/integration/helpers/test_helpers';
import { server } from '../server';
import { WIKI_APP_SELECTOR } from './test_setup';

const newPagePath = (page) => JSON.parse(recordedDataset(page, WIKI_APP_SELECTOR).pageInfo).path;

const NEW_PAGES = { projectWikiNewPage, groupWikiNewPage };
const TEMPLATES = { projectWikiTemplateRaw, groupWikiTemplateRaw };

export const installWikiFormHandlers = () => {
  server.use(
    // A new page has no content API, so the wiki content loader requests the page itself.
    ...Object.entries(NEW_PAGES).map(([name, page]) =>
      http.get(newPagePath(page), ({ request }) => {
        captureRequest(name, request);
        return HttpResponse.html(page);
      }),
    ),
    ...Object.entries(TEMPLATES).map(([name, template]) =>
      http.get(template.path, ({ request }) => {
        captureRequest(name, request);
        return HttpResponse.text(template.content);
      }),
    ),
  );
};
