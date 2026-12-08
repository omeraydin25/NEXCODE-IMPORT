import GpgBadges from '~/gpg_badges';

import { initCompareApp } from '~/merge_requests/init_compare_app';

import MergeRequest from '~/merge_request';
import { initPipelineCountListener } from '~/commit/pipelines/utils';
import { createRapidDiffsApp } from '~/rapid_diffs';
import { initMarkdownEditor } from 'ee_else_ce/pages/projects/merge_requests/init_markdown_editor';
import { showAlertFromLocalStorage } from '~/lib/utils/local_storage_alert';
import initCommitSessionRows from 'ee_else_ce/commit/init_commit_session_rows';

showAlertFromLocalStorage();
GpgBadges.fetch();

const mrNewCompareNode = document.querySelector('.js-merge-request-new-compare');
if (mrNewCompareNode) {
  initCompareApp();
} else {
  const mrNewSubmitNode = document.querySelector('.js-merge-request-new-submit');
  // eslint-disable-next-line no-new
  new MergeRequest({
    action: mrNewSubmitNode.dataset.mrSubmitAction,
    createRapidDiffsApp,
  });

  initPipelineCountListener(document.querySelector('#commit-pipeline-table-view'));
  initMarkdownEditor();
  initCommitSessionRows(document, 'new_merge_request_commits');
}
