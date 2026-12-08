import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import { REPOSITORY_KIND_HOSTED, VERSION_LIST_FAMILY_PACKAGES } from './shared';

export const REPOSITORY_FORMAT_DEBIAN = 'DEBIAN';

export default {
  label: s__('ArtifactRegistry|Debian'),
  family: VERSION_LIST_FAMILY_PACKAGES,
  hasFiles: false,
  kinds: [REPOSITORY_KIND_HOSTED],
  logo: null,
  pathSegment: 'debian',
  helpPath: `${DOCS_URL}/artifact-registry/formats/debian/`,
};
