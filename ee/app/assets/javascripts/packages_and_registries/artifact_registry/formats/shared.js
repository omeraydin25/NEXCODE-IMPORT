import { __, s__ } from '~/locale';

export const REPOSITORY_KIND_HOSTED = 'HOSTED';

export const REPOSITORY_KIND_REMOTE = 'REMOTE';

export const REPOSITORY_KIND_VIRTUAL = 'VIRTUAL';

export const VERSION_LIST_FAMILY_PACKAGES = 'packages';

export const VERSION_LIST_FAMILY_CONTAINERS = 'containers';

export const CELL_CLASS = '!gl-align-middle';

// The header stays visible, per the additional-actions guidance in
// https://design.gitlab.com/components/table#additional-actions. `thAlignRight` rather than a
// text-alignment class: GlTable wraps every header in a flex container, which lays its label out
// as a flex item that `gl-text-right` cannot move.
export const ACTIONS_FIELD = {
  key: 'actions',
  label: __('Actions'),
  thAlignRight: true,
  tdClass: `${CELL_CLASS} gl-text-right`,
};

export const IMAGE_NAME_FIELD = {
  key: 'name',
  label: s__('ArtifactRegistry|Image'),
  tdClass: CELL_CLASS,
};

export const PACKAGE_NAME_FIELD = {
  key: 'name',
  label: s__('ArtifactRegistry|Package'),
  tdClass: CELL_CLASS,
};

export const VERSIONS_FIELD = {
  key: 'versionsCount',
  label: s__('ArtifactRegistry|Versions'),
  tdClass: CELL_CLASS,
};

export const LAST_DOWNLOADED_FIELD = {
  key: 'lastDownloadedAt',
  label: s__('ArtifactRegistry|Last downloaded'),
  tdClass: CELL_CLASS,
};

export const SETUP_TOOL_DOCKER = 'docker';

export const SETUP_TOOL_PODMAN = 'podman';

export const CONTAINER_SETUP_TOOLS = [
  { value: SETUP_TOOL_DOCKER, text: s__('ArtifactRegistry|Docker CLI') },
  { value: SETUP_TOOL_PODMAN, text: s__('ArtifactRegistry|Podman') },
];

export const CONTAINER_ARTIFACT_FIELDS = {
  [REPOSITORY_KIND_HOSTED]: [IMAGE_NAME_FIELD, { ...ACTIONS_FIELD }],
  [REPOSITORY_KIND_REMOTE]: [IMAGE_NAME_FIELD, LAST_DOWNLOADED_FIELD, { ...ACTIONS_FIELD }],
};
