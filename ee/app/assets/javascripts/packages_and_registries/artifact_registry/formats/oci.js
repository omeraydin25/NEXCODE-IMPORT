import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  CONTAINER_ARTIFACT_FIELDS,
  CONTAINER_SETUP_TOOLS,
  VERSION_LIST_FAMILY_CONTAINERS,
} from './shared';

export const REPOSITORY_FORMAT_OCI = 'OCI';

export const SETUP_TOOL_ORAS = 'oras';

export default {
  label: s__('ArtifactRegistry|OCI'),
  family: VERSION_LIST_FAMILY_CONTAINERS,
  hasFiles: false,
  // A letter avatar until Linux Foundation trademark approval, tracked in
  // https://gitlab.com/gitlab-com/legal-and-compliance/-/work_items/3607.
  logo: null,
  pathSegment: 'container',
  helpPath: `${DOCS_URL}/artifact-registry/formats/oci/`,
  setupTools: [
    ...CONTAINER_SETUP_TOOLS,
    { value: SETUP_TOOL_ORAS, text: s__('ArtifactRegistry|ORAS') },
  ],
  artifactFields: CONTAINER_ARTIFACT_FIELDS,
};
