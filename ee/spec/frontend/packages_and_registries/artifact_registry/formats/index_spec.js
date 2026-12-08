import { cloneDeep, get, isNil, isPlainObject, set } from 'lodash-es';
import {
  REPOSITORY_FORMATS,
  availableRepositoryFormatOptions,
  availableRepositoryFormats,
} from 'ee/packages_and_registries/artifact_registry/formats';
import { SETUP_SECTION_INSTALL } from 'ee/packages_and_registries/artifact_registry/constants';
import { setupSnippetSections } from 'ee/packages_and_registries/artifact_registry/repositories/detail/setup_instructions/snippets';
import { pullSnippetSections } from 'ee/packages_and_registries/artifact_registry/repositories/versions/pull_snippets';
import { buildRepositoryClientUrl } from 'ee/packages_and_registries/artifact_registry/utils';
import { CLIENT_BASE_URL, SLUG } from '../mock_data';

// Facts or builders (`setupSnippets`, `pullSnippets`) a format still in development may leave
// out, each with its work item, e.g. `RPM: ['artifactFields.HOSTED'], // <work item URL>`.
const PENDING_BY_FORMAT = {
  // https://gitlab.com/gitlab-org/gitlab/-/work_items/639756
  DEBIAN: ['setupTools', 'artifactFields.HOSTED'],
  // https://gitlab.com/gitlab-org/gitlab/-/work_items/640932
  RPM: ['setupTools'],
};

const NAME = 'my-repository';
const DIGEST = `sha256:${'a1b2c3d4'.repeat(8)}`;

const FACTS = [
  'label',
  'family',
  'hasFiles',
  'logo',
  'pathSegment',
  'helpPath',
  'setupTools',
  'artifactFields.HOSTED',
  'artifactFields.REMOTE',
];

const setupSnippets = (format, facts) => {
  const repositoryUrl = buildRepositoryClientUrl({
    clientBaseUrl: CLIENT_BASE_URL,
    slug: SLUG,
    format,
    name: NAME,
  });

  return setupSnippetSections({
    format,
    kind: 'HOSTED',
    tool: facts.setupTools?.[0]?.value,
    section: SETUP_SECTION_INSTALL,
    slug: SLUG,
    name: NAME,
    repositoryUrl,
  });
};

const pullSnippets = (format) =>
  pullSnippetSections({
    format,
    artifact: { name: 'app', groupId: 'com.example', artifactId: 'app' },
    version: '1.0.0',
    digest: DIGEST,
    repositoryUrl: `https://artifact-registry.example.com/${SLUG}/container/${NAME}`,
  });

const REQUIRED_BUILDERS = {
  setupSnippets: (format, facts) => setupSnippets(format, facts).length > 0,
  pullSnippets: (format) => pullSnippets(format).length > 0,
};

const pendingFacts = (format) => PENDING_BY_FORMAT[format] ?? [];

const KINDS = ['HOSTED', 'REMOTE', 'VIRTUAL'];

const impossibleFacts = ({ kinds = KINDS }) =>
  kinds.includes('REMOTE') ? [] : ['artifactFields.REMOTE'];

// The facts a format may set to `null` to say it has none on purpose.
const NULLABLE_FACTS = ['logo'];

const isFilled = (format, facts, fact) => {
  if (REQUIRED_BUILDERS[fact]) return REQUIRED_BUILDERS[fact](format, facts);

  const value = get(facts, fact);

  return NULLABLE_FACTS.includes(fact) ? value !== undefined : !isNil(value);
};

const leafPaths = (value, prefix) =>
  isPlainObject(value)
    ? Object.entries(value).flatMap(([key, child]) =>
        leafPaths(child, prefix ? `${prefix}.${key}` : key),
      )
    : [prefix];

describe('Artifact Registry formats', () => {
  describe('REPOSITORY_FORMATS', () => {
    const formats = Object.entries(REPOSITORY_FORMATS);

    it('lists the formats alphabetically, the order the create form and the filter show', () => {
      const names = Object.keys(REPOSITORY_FORMATS);

      expect(names).toEqual([...names].sort());
    });

    it.each(formats)('gives %s every fact it does not list as pending', (format, facts) => {
      const skipped = [...pendingFacts(format), ...impossibleFacts(facts)];
      const missing = [...FACTS, ...Object.keys(REQUIRED_BUILDERS)].filter(
        (fact) => !skipped.includes(fact) && !isFilled(format, facts, fact),
      );

      expect(missing).toEqual([]);
    });

    it.each(formats)('gives %s none of the facts its kinds rule out', (format, facts) => {
      const filled = impossibleFacts(facts).filter((fact) => isFilled(format, facts, fact));

      expect(filled).toEqual([]);
    });

    it.each(formats)('gives %s only known kinds', (format, { kinds = KINDS }) => {
      expect(kinds.filter((kind) => !KINDS.includes(kind))).toEqual([]);
    });

    it.each(formats)('gives %s none of the facts it lists as pending', (format, facts) => {
      const filled = pendingFacts(format).filter((fact) => isFilled(format, facts, fact));

      expect(filled).toEqual([]);
    });

    it.each(formats)('gives %s a known family', (format, { family }) => {
      expect(['packages', 'containers']).toContain(family);
    });

    it('checks every fact a complete entry holds', () => {
      const unchecked = leafPaths(REPOSITORY_FORMATS.MAVEN).filter((path) => !FACTS.includes(path));

      expect(unchecked).toEqual([]);
    });

    it.each(['label', 'helpPath', 'artifactFields.HOSTED'])(
      'does not count a null %s as filled',
      (fact) => {
        const facts = set(cloneDeep(REPOSITORY_FORMATS.MAVEN), fact, null);

        expect(isFilled('MAVEN', facts, fact)).toBe(false);
      },
    );

    it('counts a null logo as filled', () => {
      expect(isFilled('OCI', REPOSITORY_FORMATS.OCI, 'logo')).toBe(true);
    });
  });
});

describe('availableRepositoryFormats', () => {
  const FLAG_ON = {
    artifactRegistryDebianUi: true,
    artifactRegistryGoDebianRpm: true,
    artifactRegistryRpmUi: true,
  };

  it('leaves out the formats whose feature flag is off', () => {
    expect(availableRepositoryFormats()).toEqual(['DOCKER', 'MAVEN', 'NPM', 'OCI']);
  });

  it.each([
    ['artifactRegistryDebianUi', 'DEBIAN', 'RPM'],
    ['artifactRegistryGoDebianRpm', 'GO', 'DEBIAN'],
    ['artifactRegistryRpmUi', 'RPM', 'DEBIAN'],
  ])('offers only the format %s turns on', (flag, offered, hidden) => {
    const formats = availableRepositoryFormats({ glFeatures: { [flag]: true } });

    expect(formats).toContain(offered);
    expect(formats).not.toContain(hidden);
  });

  it('offers the formats whose feature flag is on', () => {
    expect(availableRepositoryFormats({ glFeatures: FLAG_ON })).toEqual([
      'DEBIAN',
      'DOCKER',
      'GO',
      'MAVEN',
      'NPM',
      'OCI',
      'RPM',
    ]);
  });

  it.each(['DEBIAN', 'GO', 'RPM'])(
    'offers the hosted-only %s for a hosted repository',
    (format) => {
      expect(availableRepositoryFormats({ glFeatures: FLAG_ON, kind: 'HOSTED' })).toContain(format);
    },
  );

  it.each(['REMOTE', 'VIRTUAL'])(
    'leaves out the hosted-only formats for a %s repository',
    (kind) => {
      expect(availableRepositoryFormats({ glFeatures: FLAG_ON, kind })).toEqual([
        'DOCKER',
        'MAVEN',
        'NPM',
        'OCI',
      ]);
    },
  );

  it('pairs each format with its label as a listbox option', () => {
    expect(availableRepositoryFormatOptions({ glFeatures: FLAG_ON })).toEqual(
      expect.arrayContaining([
        { value: 'DEBIAN', text: 'Debian' },
        { value: 'RPM', text: 'RPM' },
      ]),
    );
  });
});
