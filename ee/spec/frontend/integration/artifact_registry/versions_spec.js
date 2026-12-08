import { getText, screen, waitForElement, within } from 'ee_jest/integration/helpers/test_helpers';
import { imageRepository, mavenRepository, missingArtifactRepository } from './handlers';
import { ARTIFACT_ID, mountArtifactRegistryApp } from './test_setup';

const findShell = () => screen.queryByTestId('repositories-shell');
const findArtifactName = () => screen.queryByTestId('artifact-name');
const textsOf = (testId) => screen.queryAllByTestId(testId).map((el) => getText(el));

const findHeading = () => findShell()?.querySelector('h1') ?? null;
const artifactRoute = ({ name }) => `/${name}/${ARTIFACT_ID}`;

describe('Artifact Registry artifact page', () => {
  describe('with a package the schema resolves', () => {
    setupBeforeEach(async () => {
      mountArtifactRegistryApp(artifactRoute(mavenRepository));
      await waitForElement(() => screen.queryAllByTestId('version-name')[0] ?? null);
    });

    it('heads the page with the coordinates the read returned', () => {
      expect(getText(findArtifactName())).toContain('com.example.payments:payment-core');
      expect(getText(within(findShell()).queryByTestId('artifact-format-name'))).toContain('Maven');
    });

    it('renders the versions the connection returned', () => {
      expect(textsOf('version-name')).toEqual([
        expect.stringContaining('3.2.1'),
        expect.stringContaining('2.0.0'),
      ]);
    });
  });

  describe('with a container image the schema resolves', () => {
    setupBeforeEach(async () => {
      mountArtifactRegistryApp(artifactRoute(imageRepository));
      await waitForElement(() => screen.queryAllByTestId('manifest-digest')[0] ?? null);
    });

    it('heads the page with the image name the read returned', () => {
      expect(getText(findArtifactName())).toContain('payment-service');
      expect(getText(within(findShell()).queryByTestId('artifact-format-name'))).toContain(
        'Docker',
      );
    });

    it('renders the manifests the connection returned', () => {
      expect(textsOf('manifest-digest')).toEqual([
        expect.stringContaining('3f2a9c1e7b4d'),
        expect.stringContaining('9e1d4b7a2c5f'),
      ]);
    });
  });

  describe('with an artifact Artifact Registry does not hold', () => {
    setupBeforeEach(async () => {
      mountArtifactRegistryApp(artifactRoute(missingArtifactRepository));
      await waitForElement(findHeading);
    });

    it('renders the in-SPA not-found state', () => {
      expect(
        within(findShell()).queryByRole('heading', { level: 1, name: 'Page not found' }),
      ).not.toBeNull();
    });
  });
});
