import { RouterLinkStub } from '@vue/test-utils';
import { GlBadge } from '@gitlab/ui';
import mavenVersionFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version.query.graphql.json';
import npmVersionFixture from 'test_fixtures/ee/graphql/packages_and_registries/artifact_registry/graphql/queries/get_version.npm.query.graphql.json';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import SourceBlock from 'ee/packages_and_registries/artifact_registry/repositories/versions/source_block.vue';
import VersionSidebar from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/version_sidebar.vue';

const mavenRepository = mavenVersionFixture.data.organization.artifactRegistryRepository;
const npmRepository = npmVersionFixture.data.organization.artifactRegistryRepository;
const attributedVersion = mavenRepository.version;
const unattributedVersion = npmRepository.version;

describe('ArtifactRegistryVersionSidebar', () => {
  let wrapper;

  const createComponent = ({ repository = {}, version = attributedVersion } = {}) => {
    wrapper = shallowMountExtended(VersionSidebar, {
      propsData: {
        repository: { name: mavenRepository.name, kind: mavenRepository.kind, ...repository },
        version,
      },
      stubs: {
        RouterLink: RouterLinkStub,
      },
    });
  };

  const findRepositoryLink = () => wrapper.findComponent(RouterLinkStub);
  const findKindBadge = () => wrapper.findComponent(GlBadge);
  const findRepositorySection = () => wrapper.findByTestId('version-repository');
  const findSize = () => wrapper.findByTestId('version-size');
  const findPublished = () => wrapper.findByTestId('version-published');
  const findUnknownPublished = () => wrapper.findByTestId('version-published-unknown');
  const findSourceSection = () => wrapper.findByTestId('version-source');
  const findSourceBlock = () => wrapper.findComponent(SourceBlock);

  describe('the repository section', () => {
    it('names the section with an h2, so the heading order does not skip a level', () => {
      createComponent();

      expect(findRepositorySection().find('h2').text()).toBe('Repository');
    });

    it('links the repository name to the repository it names', () => {
      createComponent();

      expect(findRepositoryLink().text()).toBe('maven-releases');
      expect(findRepositoryLink().props('to')).toEqual({
        name: 'repository_detail',
        params: { id: 'maven-releases' },
      });
    });

    it('names the repository kind', () => {
      createComponent({ repository: { kind: 'REMOTE' } });

      expect(findKindBadge().text()).toBe('Remote');
    });
  });

  describe('the size row', () => {
    it('labels the version size', () => {
      createComponent({ version: unattributedVersion });

      expect(findSize().text()).toMatchInterpolatedText('512.00 KiB Size');
    });

    it('renders a zero as a zero on a hosted repository', () => {
      createComponent({ version: { ...unattributedVersion, sizeBytes: '0' } });

      expect(findSize().text()).toMatchInterpolatedText('0 B Size');
    });

    it('hides when the version reports no size', () => {
      createComponent({ version: { ...attributedVersion, sizeBytes: null } });

      expect(findSize().exists()).toBe(false);
    });

    it('hides rather than rendering NaN when the size is not a number', () => {
      createComponent({ version: { ...unattributedVersion, sizeBytes: 'not-a-number' } });

      expect(findSize().exists()).toBe(false);
    });

    it('hides on a remote repository', () => {
      createComponent({ repository: { kind: 'REMOTE' }, version: unattributedVersion });

      expect(findSize().exists()).toBe(false);
    });
  });

  describe('the published section', () => {
    it('names the section with an h2, so the heading order does not skip a level', () => {
      createComponent();

      expect(findPublished().find('h2').text()).toBe('Published');
    });

    it('renders the date the version was published', () => {
      createComponent({ version: unattributedVersion });

      expect(findPublished().text()).toMatchInterpolatedText('Published Jun 10, 2026');
    });

    it('renders unknown, not an epoch date, when the version carries no timestamp', () => {
      createComponent({ version: { ...attributedVersion, createdAt: null } });

      expect(findUnknownPublished().text()).toBe('Unknown');
    });
  });

  describe('the source section', () => {
    it('names the section with an h2, so the heading order does not skip a level', () => {
      createComponent();

      expect(findSourceSection().find('h2').text()).toBe('Source');
    });

    it('renders the source block with the publisher avatar', () => {
      createComponent();

      expect(findSourceBlock().props()).toEqual({ record: attributedVersion, showAvatar: true });
    });

    it('has no source section for a version carrying no attribution', () => {
      createComponent({ version: unattributedVersion });

      expect(findSourceSection().exists()).toBe(false);
      expect(findSourceBlock().exists()).toBe(false);
    });
  });
});
