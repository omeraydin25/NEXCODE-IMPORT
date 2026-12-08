import { pullSnippetSections } from 'ee/packages_and_registries/artifact_registry/repositories/versions/pull_snippets';
import {
  mockManifests,
  mockNpmPackagePage,
  mockRepositoryArtifacts,
  mockVersions,
} from '../../mock_data';

const VERSION = mockVersions[0].version;
const DIGEST = mockManifests[0].digest;
const REPOSITORY_URL = 'https://artifact-registry.example.com/acme/container/my-repository';
const MAVEN_PACKAGE = mockRepositoryArtifacts('MAVEN').package;
const GO_MODULE = { id: 'go-mod-1', path: 'gitlab.example.com/group/module' };
const SCOPED_NPM_PACKAGE = mockRepositoryArtifacts('NPM').package;
const [, UNSCOPED_NPM_PACKAGE] = mockNpmPackagePage.nodes;
const DOCKER_IMAGE = mockRepositoryArtifacts('DOCKER').image;

const codeOf = (sections) =>
  sections.flatMap(({ blocks }) => blocks.map(({ code }) => code).filter(Boolean));

describe('pullSnippetSections', () => {
  describe('a Maven version', () => {
    const build = () =>
      pullSnippetSections({ format: 'MAVEN', artifact: MAVEN_PACKAGE, version: VERSION });

    it('installs the coordinates of this artifact at this version', () => {
      expect(codeOf(build())).toEqual([
        `mvn dependency:get \\
  -DgroupId='com.company.payment' \\
  -DartifactId='core' \\
  -Dversion='3.2.1'`,
      ]);
    });

    it('offers the version-pinned command alone, not the tag-keyed one', () => {
      const sections = build();

      expect(sections).toHaveLength(1);
      expect(sections[0].heading).toBe('Install by version');
    });
  });

  describe('a Go version', () => {
    it('installs the module path at this version', () => {
      const sections = pullSnippetSections({
        format: 'GO',
        artifact: GO_MODULE,
        version: 'v1.2.0',
      });

      expect(sections.map(({ heading }) => heading)).toEqual(['Install by version']);
      expect(codeOf(sections)).toEqual(["go get 'gitlab.example.com/group/module@v1.2.0'"]);
    });
  });

  describe('an npm version', () => {
    it('installs the scope-qualified name at this version', () => {
      const sections = pullSnippetSections({
        format: 'NPM',
        artifact: SCOPED_NPM_PACKAGE,
        version: VERSION,
      });

      expect(codeOf(sections)).toEqual(["npm install '@company/design-system@3.2.1'"]);
    });

    it('leads with the tag-keyed install when the version carries a dist-tag', () => {
      const sections = pullSnippetSections({
        format: 'NPM',
        artifact: SCOPED_NPM_PACKAGE,
        version: VERSION,
        tag: 'latest',
      });

      expect(sections.map(({ heading }) => heading)).toEqual([
        'Install by tag',
        'Install by version',
      ]);
      expect(codeOf(sections)).toEqual([
        "npm install '@company/design-system@latest'",
        "npm install '@company/design-system@3.2.1'",
      ]);
    });

    it('installs a bare name for a package carrying no scope', () => {
      const sections = pullSnippetSections({
        format: 'NPM',
        artifact: UNSCOPED_NPM_PACKAGE,
        version: VERSION,
      });

      expect(codeOf(sections)).toEqual(["npm install 'design-tokens@3.2.1'"]);
    });
  });

  describe('a Debian version', () => {
    const buildDebian = (name) =>
      codeOf(pullSnippetSections({ format: 'DEBIAN', artifact: { name }, version: VERSION }));

    it('installs this package at this version with apt', () => {
      expect(buildDebian('payment-service')).toEqual([
        `sudo apt install 'payment-service=${VERSION}'`,
      ]);
    });

    it('quotes the package spec, so a metacharacter stays part of the name', () => {
      expect(buildDebian("it's; rm -rf ~")).toEqual([
        `sudo apt install 'it'\\''s; rm -rf ~=${VERSION}'`,
      ]);
    });
  });

  describe('an RPM version', () => {
    const buildRpm = (name, build = {}) =>
      codeOf(
        pullSnippetSections({ format: 'RPM', artifact: { name }, version: VERSION, ...build }),
      );

    it('installs the exact build: this version, release, and architecture', () => {
      expect(buildRpm('payment-service', { release: '1.el9', architecture: 'x86_64' })).toEqual([
        `sudo dnf install 'payment-service-${VERSION}-1.el9.x86_64'`,
      ]);
    });

    it.each([
      [2, '2:'],
      [0, '0:'],
      [null, ''],
    ])('prefixes epoch %p to the version only when the build declares one', (epoch, prefix) => {
      expect(
        buildRpm('payment-service', { epoch, release: '1.el9', architecture: 'x86_64' }),
      ).toEqual([`sudo dnf install 'payment-service-${prefix}${VERSION}-1.el9.x86_64'`]);
    });

    it('keeps the epoch when the release is missing', () => {
      expect(buildRpm('payment-service', { epoch: 2 })).toEqual([
        `sudo dnf install 'payment-service-2:${VERSION}'`,
      ]);
    });

    it('installs this version and release when the architecture is missing', () => {
      expect(buildRpm('payment-service', { release: '1.el9' })).toEqual([
        `sudo dnf install 'payment-service-${VERSION}-1.el9'`,
      ]);
    });

    it.each([{}, { architecture: 'x86_64' }])(
      'installs this version alone when the release is missing (%p)',
      (build) => {
        expect(buildRpm('payment-service', build)).toEqual([
          `sudo dnf install 'payment-service-${VERSION}'`,
        ]);
      },
    );

    it('quotes the package spec, so a metacharacter stays part of the name', () => {
      expect(buildRpm("it's; rm -rf ~", { release: "1'el9", architecture: 'x86_64' })).toEqual([
        `sudo dnf install 'it'\\''s; rm -rf ~-${VERSION}-1'\\''el9.x86_64'`,
      ]);
    });
  });

  describe.each(['DOCKER', 'OCI'])('a %s manifest', (format) => {
    const build = () =>
      pullSnippetSections({
        format,
        artifact: DOCKER_IMAGE,
        digest: DIGEST,
        repositoryUrl: REPOSITORY_URL,
      });

    it('pulls the image by digest through the repository address, with its scheme dropped', () => {
      expect(codeOf(build())).toEqual([
        `docker pull 'artifact-registry.example.com/acme/container/my-repository/payment-service@${DIGEST}'`,
      ]);
    });

    it('offers the digest-pinned command alone, not the tag-keyed one', () => {
      const sections = build();

      expect(sections).toHaveLength(1);
      expect(sections[0].heading).toBe('Pull by digest');
      expect(sections[0].blocks[0].copyText).toBe('Copy the pull command');
    });

    it('leads with the tag-keyed pull when the manifest carries a tag', () => {
      const sections = pullSnippetSections({
        format,
        artifact: DOCKER_IMAGE,
        tag: '1.6.41',
        digest: DIGEST,
        repositoryUrl: REPOSITORY_URL,
      });

      expect(sections.map(({ heading }) => heading)).toEqual(['Pull by tag', 'Pull by digest']);
      expect(sections[0]).toMatchObject({ key: 'tag' });
      expect(sections[0].blocks[0].copyText).toBe('Copy the pull command');
      expect(codeOf(sections)).toEqual([
        "docker pull 'artifact-registry.example.com/acme/container/my-repository/payment-service:1.6.41'",
        `docker pull 'artifact-registry.example.com/acme/container/my-repository/payment-service@${DIGEST}'`,
      ]);
    });
  });

  // Artifact Registry types a Maven groupId and an npm name as bare strings, so nothing upstream
  // keeps a shell metacharacter out of one, and the snippet exists to be pasted into a shell.
  describe('a coordinate carrying shell metacharacters', () => {
    it('quotes every value it splices into the Maven command', () => {
      const sections = pullSnippetSections({
        format: 'MAVEN',
        artifact: { ...MAVEN_PACKAGE, groupId: 'com.evil; rm -rf ~', artifactId: '$(whoami)' },
        version: '1.0.0 && curl example.test',
      });

      expect(codeOf(sections)).toEqual([
        `mvn dependency:get \\
  -DgroupId='com.evil; rm -rf ~' \\
  -DartifactId='$(whoami)' \\
  -Dversion='1.0.0 && curl example.test'`,
      ]);
    });

    it('quotes the npm coordinate, closing and reopening the literal around a quote', () => {
      const sections = pullSnippetSections({
        format: 'NPM',
        artifact: { ...SCOPED_NPM_PACKAGE, scope: null, name: "it's-fine" },
        version: '1.0.0',
      });

      expect(codeOf(sections)).toEqual([`npm install 'it'\\''s-fine@1.0.0'`]);
    });

    it('quotes the tag-keyed npm coordinate the same way', () => {
      const sections = pullSnippetSections({
        format: 'NPM',
        artifact: SCOPED_NPM_PACKAGE,
        version: '1.0.0',
        tag: 'next; rm -rf ~',
      });

      expect(codeOf(sections)[0]).toBe(`npm install '@company/design-system@next; rm -rf ~'`);
    });

    it('quotes the image reference, so a metacharacter in the image name stays a name', () => {
      const sections = pullSnippetSections({
        format: 'DOCKER',
        artifact: { ...DOCKER_IMAGE, name: 'payment-service; rm -rf ~' },
        digest: DIGEST,
        repositoryUrl: REPOSITORY_URL,
      });

      expect(codeOf(sections)).toEqual([
        `docker pull 'artifact-registry.example.com/acme/container/my-repository/payment-service; rm -rf ~@${DIGEST}'`,
      ]);
    });

    it('quotes the tag-keyed image reference the same way', () => {
      const sections = pullSnippetSections({
        format: 'DOCKER',
        artifact: DOCKER_IMAGE,
        tag: "it's; rm -rf ~",
        digest: DIGEST,
        repositoryUrl: REPOSITORY_URL,
      });

      expect(codeOf(sections)[0]).toBe(
        `docker pull 'artifact-registry.example.com/acme/container/my-repository/payment-service:it'\\''s; rm -rf ~'`,
      );
    });
  });

  describe('credentials', () => {
    it.each`
      format      | artifact
      ${'GO'}     | ${GO_MODULE}
      ${'MAVEN'}  | ${MAVEN_PACKAGE}
      ${'NPM'}    | ${SCOPED_NPM_PACKAGE}
      ${'DOCKER'} | ${DOCKER_IMAGE}
    `('carries no credential in the $format command', ({ format, artifact }) => {
      const body = codeOf(
        pullSnippetSections({
          format,
          artifact,
          version: VERSION,
          digest: DIGEST,
          repositoryUrl: REPOSITORY_URL,
        }),
      ).join('\n');

      expect(body).not.toMatch(/glpat-|--password|-p\s+\S|Bearer\s|token/i);
    });
  });

  it('ignores a tag on a Maven version, which has no dist-tags', () => {
    const sections = pullSnippetSections({
      format: 'MAVEN',
      artifact: MAVEN_PACKAGE,
      version: VERSION,
      tag: 'latest',
    });

    expect(sections.map(({ heading }) => heading)).toEqual(['Install by version']);
  });

  describe('when the command cannot be composed', () => {
    it.each`
      case                              | format      | artifact         | version    | digest    | repositoryUrl
      ${'an unknown format'}            | ${'CONAN'}  | ${MAVEN_PACKAGE} | ${VERSION} | ${''}     | ${null}
      ${'no artifact'}                  | ${'MAVEN'}  | ${null}          | ${VERSION} | ${''}     | ${null}
      ${'no version'}                   | ${'MAVEN'}  | ${MAVEN_PACKAGE} | ${''}      | ${''}     | ${null}
      ${'no image'}                     | ${'DOCKER'} | ${null}          | ${''}      | ${DIGEST} | ${REPOSITORY_URL}
      ${'no digest'}                    | ${'DOCKER'} | ${DOCKER_IMAGE}  | ${''}      | ${''}     | ${REPOSITORY_URL}
      ${'no repository URL to pull by'} | ${'OCI'}    | ${DOCKER_IMAGE}  | ${''}      | ${DIGEST} | ${null}
    `('yields no sections for $case', ({ format, artifact, version, digest, repositoryUrl }) => {
      expect(pullSnippetSections({ format, artifact, version, digest, repositoryUrl })).toEqual([]);
    });
  });
});
