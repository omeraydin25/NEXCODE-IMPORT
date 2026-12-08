import npmLogoUrl from '@gitlab/svgs/dist/illustrations/logos/npm.svg?url';
import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  ACTIONS_FIELD,
  LAST_DOWNLOADED_FIELD,
  PACKAGE_NAME_FIELD,
  REPOSITORY_KIND_HOSTED,
  REPOSITORY_KIND_REMOTE,
  VERSION_LIST_FAMILY_PACKAGES,
  VERSIONS_FIELD,
} from './shared';

export const REPOSITORY_FORMAT_NPM = 'NPM';

export const SETUP_TOOL_NPM = 'npm';

export const SETUP_TOOL_YARN = 'yarn';

export const SETUP_TOOL_PNPM = 'pnpm';

export default {
  label: s__('ArtifactRegistry|npm'),
  family: VERSION_LIST_FAMILY_PACKAGES,
  hasFiles: true,
  logo: npmLogoUrl,
  pathSegment: 'npm',
  helpPath: `${DOCS_URL}/artifact-registry/formats/npm/`,
  setupTools: [
    { value: SETUP_TOOL_NPM, text: s__('ArtifactRegistry|npm') },
    { value: SETUP_TOOL_YARN, text: s__('ArtifactRegistry|yarn') },
    { value: SETUP_TOOL_PNPM, text: s__('ArtifactRegistry|pnpm') },
  ],
  artifactFields: {
    [REPOSITORY_KIND_HOSTED]: [PACKAGE_NAME_FIELD, VERSIONS_FIELD, { ...ACTIONS_FIELD }],
    // No remote artifact read supplies a versions count.
    [REPOSITORY_KIND_REMOTE]: [PACKAGE_NAME_FIELD, LAST_DOWNLOADED_FIELD, { ...ACTIONS_FIELD }],
  },
};
