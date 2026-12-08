import initCompareSelector from '~/projects/compare';
import GpgBadges from '~/gpg_badges';
import { createRapidDiffsApp } from '~/rapid_diffs';
import initCommitSessionRows from 'ee_else_ce/commit/init_commit_session_rows';

initCompareSelector();
GpgBadges.fetch();
initCommitSessionRows(document, 'compare_commits');

const app = createRapidDiffsApp();
app.init();
