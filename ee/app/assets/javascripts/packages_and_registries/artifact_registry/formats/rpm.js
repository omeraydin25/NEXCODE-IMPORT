import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  ACTIONS_FIELD,
  PACKAGE_NAME_FIELD,
  REPOSITORY_KIND_HOSTED,
  VERSION_LIST_FAMILY_PACKAGES,
  VERSIONS_FIELD,
} from './shared';

export const REPOSITORY_FORMAT_RPM = 'RPM';

export default {
  label: s__('ArtifactRegistry|RPM'),
  family: VERSION_LIST_FAMILY_PACKAGES,
  hasFiles: false,
  kinds: [REPOSITORY_KIND_HOSTED],
  logo: null,
  pathSegment: 'rpm',
  helpPath: `${DOCS_URL}/artifact-registry/formats/rpm/`,
  artifactFields: {
    [REPOSITORY_KIND_HOSTED]: [PACKAGE_NAME_FIELD, VERSIONS_FIELD, { ...ACTIONS_FIELD }],
  },
};
