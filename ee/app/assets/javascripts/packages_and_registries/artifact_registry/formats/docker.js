import dockerLogoUrl from '@gitlab/svgs/dist/illustrations/logos/docker.svg?url';
import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  CONTAINER_ARTIFACT_FIELDS,
  CONTAINER_SETUP_TOOLS,
  VERSION_LIST_FAMILY_CONTAINERS,
} from './shared';

export const REPOSITORY_FORMAT_DOCKER = 'DOCKER';

export default {
  label: s__('ArtifactRegistry|Docker'),
  family: VERSION_LIST_FAMILY_CONTAINERS,
  hasFiles: false,
  logo: dockerLogoUrl,
  // Docker and OCI share one set of OCI Distribution Spec endpoints, so their client URLs
  // share the `container` segment (ADR-009).
  pathSegment: 'container',
  helpPath: `${DOCS_URL}/artifact-registry/formats/docker/`,
  setupTools: CONTAINER_SETUP_TOOLS,
  artifactFields: CONTAINER_ARTIFACT_FIELDS,
};
