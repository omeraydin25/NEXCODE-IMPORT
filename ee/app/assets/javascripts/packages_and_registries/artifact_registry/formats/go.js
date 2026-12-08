import goLogoUrl from '@gitlab/svgs/dist/illustrations/logos/go_logo.svg?url';
import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  ACTIONS_FIELD,
  PACKAGE_NAME_FIELD,
  REPOSITORY_KIND_HOSTED,
  VERSION_LIST_FAMILY_PACKAGES,
} from './shared';

export const REPOSITORY_FORMAT_GO = 'GO';

export const SETUP_TOOL_GO = 'go';

export default {
  label: s__('ArtifactRegistry|Go'),
  family: VERSION_LIST_FAMILY_PACKAGES,
  hasFiles: false,
  kinds: [REPOSITORY_KIND_HOSTED],
  logo: goLogoUrl,
  pathSegment: 'go',
  helpPath: `${DOCS_URL}/artifact-registry/formats/go/`,
  setupTools: [{ value: SETUP_TOOL_GO, text: s__('ArtifactRegistry|Go') }],
  artifactFields: {
    [REPOSITORY_KIND_HOSTED]: [PACKAGE_NAME_FIELD, { ...ACTIONS_FIELD }],
  },
};
