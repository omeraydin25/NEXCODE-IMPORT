import { join } from 'node:path';
import mergeRequestPage from 'test_fixtures/merge_request_notes/integration/merge_request_page.html';
import mergeRequestPageClosed from 'test_fixtures/merge_request_notes/integration/merge_request_page_closed.html';
import mergeRequestPageGuest from 'test_fixtures/merge_request_notes/integration/merge_request_page_guest.html';
import mergeRequestPageSignedOut from 'test_fixtures/merge_request_notes/integration/merge_request_page_signed_out.html';
import { loadFixturesMap } from 'ee_jest/integration/core/fixture_utils';
import { recordedDataset } from 'ee_jest/integration/helpers/test_helpers';
import restMergeRequestDiscussionsVariants from './fixture_variants/rest_merge_request_discussions';

const FIXTURES_PATH = join('tmp/tests/frontend/fixtures-ee/merge_request_notes/integration/');

export const { discussions, discussionDiffLines } = loadFixturesMap(FIXTURES_PATH);

const rootDataset = (page) => recordedDataset(page, '#js-vue-mr-discussions');
const counterDataset = (page) => recordedDataset(page, '#js-vue-discussion-counter');

export const discussionsRootDataset = rootDataset(mergeRequestPage);
export const discussionsRootDatasetClosed = rootDataset(mergeRequestPageClosed);
export const discussionsRootDatasetGuest = rootDataset(mergeRequestPageGuest);
export const discussionsRootDatasetSignedOut = rootDataset(mergeRequestPageSignedOut);
export const discussionCounterDataset = counterDataset(mergeRequestPage);
export const discussionCounterDatasetGuest = counterDataset(mergeRequestPageGuest);
export const discussionCounterDatasetSignedOut = counterDataset(mergeRequestPageSignedOut);

export const mergeRequestNotesRestEndpoints = [
  {
    name: 'mergeRequestDiscussions',
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/discussions\.json/,
    variants: restMergeRequestDiscussionsVariants,
  },
  {
    name: 'mergeRequestDiscussionDiffLines',
    method: 'get',
    path: /\/-\/merge_requests\/\d+\/discussions\/[0-9a-f]{40}$/,
    response: discussionDiffLines,
  },
];
