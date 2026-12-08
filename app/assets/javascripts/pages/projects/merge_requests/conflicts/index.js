import initMergeConflicts from '~/merge_conflicts/merge_conflicts_bundle';
import { initAgentPresence } from '~/merge_requests/init_agent_presence';
import initCheckoutModal from '../init_checkout_modal';
import initMergeRequestTitleActions from '../init_merge_request_title_actions';

initAgentPresence();
initMergeConflicts();
initCheckoutModal();
initMergeRequestTitleActions();
