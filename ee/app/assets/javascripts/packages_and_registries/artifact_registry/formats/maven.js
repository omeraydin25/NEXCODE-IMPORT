import mavenLogoUrl from '@gitlab/svgs/dist/illustrations/logos/maven.svg?url';
import { DOCS_URL } from '~/constants';
import { s__ } from '~/locale';
import {
  ACTIONS_FIELD,
  LAST_DOWNLOADED_FIELD,
  PACKAGE_NAME_FIELD,
  REPOSITORY_KIND_HOSTED,
  REPOSITORY_KIND_REMOTE,
  VERSION_LIST_FAMILY_PACKAGES,
} from './shared';

export const REPOSITORY_FORMAT_MAVEN = 'MAVEN';

export const SETUP_TOOL_MAVEN = 'maven';

export const SETUP_TOOL_GRADLE_GROOVY = 'gradle_groovy';

export const SETUP_TOOL_GRADLE_KOTLIN = 'gradle_kotlin';

export const SETUP_TOOL_SBT = 'sbt';

export default {
  label: s__('ArtifactRegistry|Maven'),
  family: VERSION_LIST_FAMILY_PACKAGES,
  hasFiles: true,
  logo: mavenLogoUrl,
  pathSegment: 'maven',
  helpPath: `${DOCS_URL}/artifact-registry/formats/maven/`,
  setupTools: [
    { value: SETUP_TOOL_MAVEN, text: s__('ArtifactRegistry|Maven') },
    { value: SETUP_TOOL_GRADLE_GROOVY, text: s__('ArtifactRegistry|Gradle (Groovy)') },
    { value: SETUP_TOOL_GRADLE_KOTLIN, text: s__('ArtifactRegistry|Gradle (Kotlin)') },
    { value: SETUP_TOOL_SBT, text: s__('ArtifactRegistry|sbt') },
  ],
  artifactFields: {
    [REPOSITORY_KIND_HOSTED]: [PACKAGE_NAME_FIELD, { ...ACTIONS_FIELD }],
    [REPOSITORY_KIND_REMOTE]: [PACKAGE_NAME_FIELD, LAST_DOWNLOADED_FIELD, { ...ACTIONS_FIELD }],
  },
};
