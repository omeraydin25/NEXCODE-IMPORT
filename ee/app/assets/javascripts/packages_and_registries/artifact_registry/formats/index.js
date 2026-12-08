import debian, { REPOSITORY_FORMAT_DEBIAN } from './debian';
import docker, { REPOSITORY_FORMAT_DOCKER } from './docker';
import go, { REPOSITORY_FORMAT_GO } from './go';
import maven, { REPOSITORY_FORMAT_MAVEN } from './maven';
import npm, { REPOSITORY_FORMAT_NPM } from './npm';
import oci, { REPOSITORY_FORMAT_OCI } from './oci';
import rpm, { REPOSITORY_FORMAT_RPM } from './rpm';
import {
  REPOSITORY_KIND_HOSTED,
  REPOSITORY_KIND_REMOTE,
  VERSION_LIST_FAMILY_CONTAINERS,
} from './shared';

export const REPOSITORY_FORMATS = {
  [REPOSITORY_FORMAT_DEBIAN]: debian,
  [REPOSITORY_FORMAT_DOCKER]: docker,
  [REPOSITORY_FORMAT_GO]: go,
  [REPOSITORY_FORMAT_MAVEN]: maven,
  [REPOSITORY_FORMAT_NPM]: npm,
  [REPOSITORY_FORMAT_OCI]: oci,
  [REPOSITORY_FORMAT_RPM]: rpm,
};

const formatEntries = Object.entries(REPOSITORY_FORMATS);

const byFormat = (read) =>
  Object.fromEntries(
    formatEntries.flatMap(([format, facts]) => {
      const value = read(facts);

      return value === null || value === undefined ? [] : [[format, value]];
    }),
  );

export const REPOSITORY_FORMAT_LABELS = byFormat(({ label }) => label);

export const availableRepositoryFormats = ({ glFeatures = {}, kind } = {}) => {
  const flagOn = {
    [REPOSITORY_FORMAT_DEBIAN]: Boolean(glFeatures.artifactRegistryDebianUi),
    [REPOSITORY_FORMAT_GO]: Boolean(glFeatures.artifactRegistryGoDebianRpm),
    [REPOSITORY_FORMAT_RPM]: Boolean(glFeatures.artifactRegistryRpmUi),
  };

  return formatEntries
    .filter(
      ([format, { kinds }]) =>
        (flagOn[format] ?? true) && (!kind || !kinds || kinds.includes(kind)),
    )
    .map(([format]) => format);
};

export const availableRepositoryFormatOptions = (options) =>
  availableRepositoryFormats(options).map((value) => ({
    value,
    text: REPOSITORY_FORMAT_LABELS[value],
  }));

export const REPOSITORY_FORMAT_CONTAINER_FAMILY = formatEntries
  .filter(([, { family }]) => family === VERSION_LIST_FAMILY_CONTAINERS)
  .map(([format]) => format);

export const REPOSITORY_FORMATS_WITH_FILES = formatEntries
  .filter(([, { hasFiles }]) => hasFiles)
  .map(([format]) => format);

export const REPOSITORY_FORMAT_LOGOS = byFormat(({ logo }) => logo);

export const REPOSITORY_FORMAT_PATH_SEGMENTS = byFormat(({ pathSegment }) => pathSegment);

export const REPOSITORY_FORMAT_HELP_PATHS = byFormat(({ helpPath }) => helpPath);

export const SETUP_TOOLS = byFormat(({ setupTools }) => setupTools);

export const ARTIFACTS_TABLE_FIELDS = {
  [REPOSITORY_KIND_HOSTED]: byFormat(
    ({ artifactFields }) => artifactFields?.[REPOSITORY_KIND_HOSTED],
  ),
  [REPOSITORY_KIND_REMOTE]: byFormat(
    ({ artifactFields }) => artifactFields?.[REPOSITORY_KIND_REMOTE],
  ),
};
