import { s__ } from '~/locale';
import {
  STAGE_BUILD,
  STAGE_PLAN,
  STAGE_REVIEW,
  STAGE_SHIP,
  STAGE_TRIAGE,
  STAGE_VERIFY,
} from 'ee/ai/duo_agents_platform/pages/software_factory/constants';

export const STAGE_STATUS_DONE = 'done';
export const STAGE_STATUS_ACTIVE = 'active';
export const STAGE_STATUS_PENDING = 'pending';

export const SESSION_SOURCE_WORK_ITEM = 'work_item';
export const SESSION_SOURCE_MERGE_REQUEST = 'merge_request';

export const STEP_CONFIRM_LABELS = 'confirm_labels';
export const STEP_WRITE_WORKPLAN = 'write_plan';
export const STEP_CREATE_MERGE_REQUEST = 'create_mr';
export const STEP_MARK_READY = 'mark_ready';
export const STEP_PIPELINE_PASSES = 'pipeline_passes';
export const STEP_ASSIGN_REVIEWERS = 'assign_reviewers';
export const STEP_GET_APPROVAL = 'get_approval';
export const STEP_MERGE = 'merge';
export const STEP_CLOSE_WORK_ITEM = 'close_work_item';

export const PIPELINE_STATUS_SUCCESS = 'SUCCESS';

export const MERGE_REQUEST_STATE_OPENED = 'opened';
export const MERGE_REQUEST_STATE_MERGED = 'merged';
export const BUILD_MERGE_REQUEST_STATES = [MERGE_REQUEST_STATE_OPENED, MERGE_REQUEST_STATE_MERGED];

export const FLOW_WORKPLAN = 'workplan';
export const FLOW_DEVELOPER = 'developer';
export const FLOW_FIX_PIPELINE = 'fix_pipeline';

/* eslint-disable @gitlab/require-i18n-strings -- matched against status names, never shown */
export const DEFAULT_STAGE_STATUS_NAMES = {
  [STAGE_TRIAGE]: 'Start',
  [STAGE_PLAN]: 'Planning breakdown',
  [STAGE_BUILD]: 'In dev',
  [STAGE_VERIFY]: 'Verify',
  [STAGE_REVIEW]: 'In review',
};
/* eslint-enable @gitlab/require-i18n-strings */

export const STAGE_DEFINITIONS = [
  {
    key: STAGE_TRIAGE,
    steps: [{ key: STEP_CONFIRM_LABELS, text: s__('DapSoftwareFactory|Confirm labels') }],
  },
  {
    key: STAGE_PLAN,
    steps: [{ key: STEP_WRITE_WORKPLAN, text: s__('DapSoftwareFactory|Write the work plan') }],
    currentStepKey: STEP_WRITE_WORKPLAN,
  },
  {
    key: STAGE_BUILD,
    steps: [
      { key: STEP_CREATE_MERGE_REQUEST, text: s__('DapSoftwareFactory|Create the merge request') },
      { key: STEP_MARK_READY, text: s__('DapSoftwareFactory|Mark the merge request as ready') },
    ],
  },
  {
    key: STAGE_VERIFY,
    steps: [{ key: STEP_PIPELINE_PASSES, text: s__('DapSoftwareFactory|Pipeline passes') }],
  },
  {
    key: STAGE_REVIEW,
    steps: [
      { key: STEP_ASSIGN_REVIEWERS, text: s__('DapSoftwareFactory|Assign reviewers') },
      { key: STEP_GET_APPROVAL, text: s__('DapSoftwareFactory|Get approval') },
    ],
  },
  {
    key: STAGE_SHIP,
    steps: [
      { key: STEP_MERGE, text: s__('DapSoftwareFactory|Merged') },
      { key: STEP_CLOSE_WORK_ITEM, text: s__('DapSoftwareFactory|Close the work item') },
    ],
  },
];
