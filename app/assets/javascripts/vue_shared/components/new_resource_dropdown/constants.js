import { __ } from '~/locale';

export const RESOURCE_TYPE_ISSUE = 'issue';
export const RESOURCE_TYPE_MERGE_REQUEST = 'merge-request';
export const RESOURCE_TYPE_MILESTONE = 'milestone';

export const RESOURCE_TYPES = [
  RESOURCE_TYPE_ISSUE,
  RESOURCE_TYPE_MERGE_REQUEST,
  RESOURCE_TYPE_MILESTONE,
];

export const RESOURCE_OPTIONS = {
  [RESOURCE_TYPE_ISSUE]: {
    path: 'issues/new',
    selectProjectText: __('Select project to create issue'),
    newInProjectText: __('New issue in %{project}'),
  },
  [RESOURCE_TYPE_MERGE_REQUEST]: {
    path: 'merge_requests/new',
    selectProjectText: __('Select project to create merge request'),
    newInProjectText: __('New merge request in %{project}'),
  },
  [RESOURCE_TYPE_MILESTONE]: {
    path: 'milestones/new',
    selectProjectText: __('Select project to create milestone'),
    newInProjectText: __('New milestone in %{project}'),
  },
};
