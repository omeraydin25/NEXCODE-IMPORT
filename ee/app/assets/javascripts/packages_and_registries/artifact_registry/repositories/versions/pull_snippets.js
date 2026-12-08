import { s__ } from '~/locale';
import {
  REPOSITORY_FORMAT_DEBIAN,
  REPOSITORY_FORMAT_GO,
  REPOSITORY_FORMAT_MAVEN,
  REPOSITORY_FORMAT_NPM,
  REPOSITORY_FORMAT_RPM,
} from '../../constants';
import { artifactDisplayName, isContainerFormat, rpmBuildLabel, withoutScheme } from '../../utils';

export const PULL_SECTION_TAG = 'tag';

const i18n = {
  installByTag: s__('ArtifactRegistry|Install by tag'),
  installByVersion: s__('ArtifactRegistry|Install by version'),
  pullByDigest: s__('ArtifactRegistry|Pull by digest'),
  pullByTag: s__('ArtifactRegistry|Pull by tag'),
  copyInstallCommand: s__('ArtifactRegistry|Copy the install command'),
  copyPullCommand: s__('ArtifactRegistry|Copy the pull command'),
};

/* eslint-disable @gitlab/require-i18n-strings -- Snippet bodies are code, not interface copy. */

// Every value spliced into a snippet is Artifact Registry metadata, and the snippet exists for a
// viewer to paste into a shell, so an unquoted value carrying a metacharacter would run as one.
// Single quotes suppress every expansion a shell performs; an embedded quote has to close the
// literal, escape itself, and reopen it.
const shellQuoted = (value) => `'${String(value).replaceAll("'", "'\\''")}'`;

// No repository URL and no credential: the client reads one from the configuration the
// repository's setup instructions hand over, which is where the design keeps it.
const mavenSections = ({ artifact, version }) => [
  {
    heading: i18n.installByVersion,
    blocks: [
      {
        code: `mvn dependency:get \\
  -DgroupId=${shellQuoted(artifact.groupId)} \\
  -DartifactId=${shellQuoted(artifact.artifactId)} \\
  -Dversion=${shellQuoted(version)}`,
        copyText: i18n.copyInstallCommand,
      },
    ],
  },
];

const npmInstallBlock = (artifact, reference) => ({
  code: `npm install ${shellQuoted(
    `${artifactDisplayName(artifact, REPOSITORY_FORMAT_NPM)}@${reference}`,
  )}`,
  copyText: i18n.copyInstallCommand,
});

const npmSections = ({ artifact, version, tag }) => [
  ...(tag
    ? [
        {
          key: PULL_SECTION_TAG,
          heading: i18n.installByTag,
          blocks: [npmInstallBlock(artifact, tag)],
        },
      ]
    : []),
  {
    heading: i18n.installByVersion,
    blocks: [npmInstallBlock(artifact, version)],
  },
];

const debianSections = ({ artifact, version }) => [
  {
    heading: i18n.installByVersion,
    blocks: [
      {
        code: `sudo apt install ${shellQuoted(`${artifact.name}=${version}`)}`,
        copyText: i18n.copyInstallCommand,
      },
    ],
  },
];

const goSections = ({ artifact, version }) => [
  {
    heading: i18n.installByVersion,
    blocks: [
      {
        code: `go get ${shellQuoted(`${artifactDisplayName(artifact, REPOSITORY_FORMAT_GO)}@${version}`)}`,
        copyText: i18n.copyInstallCommand,
      },
    ],
  },
];

const rpmPackageSpec = ({ artifact, ...build }) => `${artifact.name}-${rpmBuildLabel(build)}`;

const rpmSections = (rpmVersion) => [
  {
    heading: i18n.installByVersion,
    blocks: [
      {
        code: `sudo dnf install ${shellQuoted(rpmPackageSpec(rpmVersion))}`,
        copyText: i18n.copyInstallCommand,
      },
    ],
  },
];

const containerPullBlock = (repositoryUrl, artifact, reference) => ({
  code: `docker pull ${shellQuoted(`${withoutScheme(repositoryUrl)}/${artifact.name}${reference}`)}`,
  copyText: i18n.copyPullCommand,
});

const containerSections = ({ artifact, tag, digest, repositoryUrl }) => [
  ...(tag
    ? [
        {
          key: PULL_SECTION_TAG,
          heading: i18n.pullByTag,
          blocks: [containerPullBlock(repositoryUrl, artifact, `:${tag}`)],
        },
      ]
    : []),
  {
    heading: i18n.pullByDigest,
    blocks: [containerPullBlock(repositoryUrl, artifact, `@${digest}`)],
  },
];

/* eslint-enable @gitlab/require-i18n-strings */

const PACKAGE_SECTION_BUILDERS = {
  [REPOSITORY_FORMAT_DEBIAN]: debianSections,
  [REPOSITORY_FORMAT_GO]: goSections,
  [REPOSITORY_FORMAT_MAVEN]: mavenSections,
  [REPOSITORY_FORMAT_NPM]: npmSections,
  [REPOSITORY_FORMAT_RPM]: rpmSections,
};

// This drawer's builder only. The setup instructions build container commands of their own in
// `detail/setup_instructions/snippets.js`; the two surfaces are separate on purpose.
export const pullSnippetSections = ({
  format,
  artifact,
  version,
  epoch,
  release,
  architecture,
  tag,
  digest,
  repositoryUrl,
}) => {
  if (!artifact) return [];

  if (isContainerFormat(format)) {
    return digest && repositoryUrl
      ? containerSections({ artifact, tag, digest, repositoryUrl })
      : [];
  }

  const build = PACKAGE_SECTION_BUILDERS[format];

  if (!build || !version) return [];

  return build({ artifact, version, epoch, release, architecture, tag });
};
