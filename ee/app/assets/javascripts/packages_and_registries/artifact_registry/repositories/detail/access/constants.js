import { s__ } from '~/locale';

export const ROLE_NAMES = {
  ARTIFACT_VIEWER: s__('ArtifactRegistry|Artifact Viewer'),
  ARTIFACT_CONTRIBUTOR: s__('ArtifactRegistry|Artifact Contributor'),
  ARTIFACT_MANAGER: s__('ArtifactRegistry|Artifact Manager'),
  ARTIFACT_ADMIN: s__('ArtifactRegistry|Artifact Admin'),
};

const GRANTABLE_ROLES = [
  'ARTIFACT_ADMIN',
  'ARTIFACT_MANAGER',
  'ARTIFACT_CONTRIBUTOR',
  'ARTIFACT_VIEWER',
];

const ROLE_DESCRIPTIONS = {
  ARTIFACT_VIEWER: s__('ArtifactRegistry|Pull and browse artifacts.'),
  ARTIFACT_CONTRIBUTOR: s__('ArtifactRegistry|Publish artifacts (for example, CI jobs).'),
  ARTIFACT_MANAGER: s__('ArtifactRegistry|Manage artifacts and repository configuration.'),
  ARTIFACT_ADMIN: s__('ArtifactRegistry|Manage repository configuration and access.'),
};

export const ROLE_ITEMS = GRANTABLE_ROLES.map((role) => ({
  value: role,
  text: ROLE_NAMES[role],
  description: ROLE_DESCRIPTIONS[role],
}));

export const ROLE_ASSIGNMENTS_PAGE_SIZE = 100;

export const ROLE_ASSIGNMENTS_ERROR_DENIED = 'denied';

export const ROLE_ASSIGNMENTS_ERROR_UNAVAILABLE = 'unavailable';

export const ROLE_ASSIGNMENTS_ERROR_INVALID_REQUEST = 'invalid_request';

export const ROLE_ASSIGNMENTS_ERROR_SEARCH_TOO_BROAD = 'search_too_broad';

export const ROLE_ASSIGNMENTS_ERROR_UNKNOWN = 'unknown';
