import initCommitSessionRows from 'ee_else_ce/commit/init_commit_session_rows';
import { initSearchApp } from '~/search';

initSearchApp();
initCommitSessionRows(document, 'search_commits');
