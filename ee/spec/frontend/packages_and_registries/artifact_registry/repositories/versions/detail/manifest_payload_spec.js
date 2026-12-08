import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlAlert, GlSkeletonLoader } from '@gitlab/ui';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import { typePolicies as globalTypePolicies } from '~/lib/graphql';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import SimpleCopyButton from '~/vue_shared/components/simple_copy_button.vue';
import { typePolicies as artifactRegistryTypePolicies } from 'ee/packages_and_registries/artifact_registry/graphql/cache_config';
import getManifestQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_manifest.query.graphql';
import getManifestPayloadQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_manifest_payload.query.graphql';
import ManifestPayload from 'ee/packages_and_registries/artifact_registry/repositories/versions/detail/manifest_payload.vue';
import {
  ARTIFACT_ID_FOR,
  MANIFEST_DIGEST,
  MANIFEST_ID,
  MOCK_MANIFEST_PAYLOAD,
  ORGANIZATION_GID,
  mockManifestNamespaceStateFailure,
  mockManifestPayloadReadFailure,
  mockManifestPayloadRepository,
  mockManifestReadFailure,
  mockManifestRepository,
  mockRepository,
  mockRepositoryResponse,
} from '../../../mock_data';

// The browser clipboard is not available to jsdom, so the copy resolves as a successful write.
jest.mock('~/lib/utils/copy_to_clipboard');

Vue.use(VueApollo);

const ARTIFACT_ID = ARTIFACT_ID_FOR.DOCKER;

const VARIABLES = {
  organizationId: ORGANIZATION_GID,
  name: mockRepository.name,
  artifactId: ARTIFACT_ID,
  digest: MANIFEST_DIGEST,
};

const MANIFEST_TYPENAME = 'ArtifactRegistryManifestDetails';

const MANIFEST_REF = { __typename: MANIFEST_TYPENAME, id: MANIFEST_ID };

const successHandler = (repository = mockManifestPayloadRepository()) =>
  jest.fn().mockResolvedValue(mockRepositoryResponse(repository));

describe('ArtifactRegistryManifestPayload', () => {
  let wrapper;
  let handler;
  let mockApollo;

  const createApollo = (requestHandler = successHandler()) => {
    handler = requestHandler;
    mockApollo = createControlledMockApollo(
      [[getManifestPayloadQuery, handler]],
      {},
      {
        typePolicies: { ...globalTypePolicies, ...artifactRegistryTypePolicies },
      },
    );
  };

  const mountComponent = () => {
    wrapper = mountExtended(ManifestPayload, {
      apolloProvider: mockApollo.apolloProvider,
      provide: { organizationGid: ORGANIZATION_GID },
      propsData: {
        name: mockRepository.name,
        artifactId: ARTIFACT_ID,
        digest: MANIFEST_DIGEST,
      },
    });
  };

  // The read stays pending until the spec answers it, once the component has issued it.
  const resolveRead = async () => {
    await waitForPromises();
    await mockApollo.resolveQuery(getManifestPayloadQuery);
  };

  const createComponent = async (requestHandler) => {
    createApollo(requestHandler);
    mountComponent();
    await resolveRead();
  };

  const cache = () => mockApollo.client.cache;
  const readPage = () => cache().readQuery({ query: getManifestQuery, variables: VARIABLES });
  const readPayload = () =>
    cache().readQuery({ query: getManifestPayloadQuery, variables: VARIABLES });
  const cachedManifestIds = () =>
    Object.keys(cache().extract()).filter((key) => key.startsWith(MANIFEST_TYPENAME));

  const seedPageManifest = () =>
    cache().writeQuery({
      query: getManifestQuery,
      variables: VARIABLES,
      data: mockRepositoryResponse(mockManifestRepository()).data,
    });

  const findSkeleton = () => wrapper.findComponent(GlSkeletonLoader);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findUnavailable = () => wrapper.findByTestId('manifest-payload-error');
  const findNamespaceState = () =>
    wrapper.findComponentByTestId('manifest-payload-namespace-state');
  const findBlock = () => wrapper.findByTestId('manifest-payload');
  const findCannotDisplay = () => wrapper.findByTestId('manifest-payload-cannot-display');
  const findCopyButton = () => wrapper.findComponent(SimpleCopyButton);
  const lastStatus = () => wrapper.emitted('status-changed').at(-1)[0];

  const mountWithPayload = (payload) =>
    createComponent(successHandler(mockManifestPayloadRepository({ payload })));

  describe('the read', () => {
    it('asks for the payload of this manifest, under this repository and image', async () => {
      await createComponent();

      expect(handler).toHaveBeenCalledTimes(1);
      expect(handler).toHaveBeenCalledWith(VARIABLES);
    });

    it('lands the payload on the manifest entry the page reads, leaving the rest of it', async () => {
      createApollo();
      seedPageManifest();
      mountComponent();
      await resolveRead();

      expect(readPayload().organization.artifactRegistryRepository.manifest.payload).toBe(
        MOCK_MANIFEST_PAYLOAD,
      );
      expect(readPage().organization.artifactRegistryRepository.manifest.digest).toBe(
        MANIFEST_DIGEST,
      );
      expect(cachedManifestIds()).toEqual([cache().identify(MANIFEST_REF)]);
    });
  });

  describe('while the read is in flight', () => {
    beforeEach(async () => {
      createApollo();
      mountComponent();
      await waitForPromises();
    });

    it('stands a skeleton in for the payload', () => {
      expect(findSkeleton().exists()).toBe(true);
      expect(findBlock().exists()).toBe(false);
    });

    it('reports the read as in flight, for the live region', () => {
      expect(lastStatus()).toEqual({ isLoading: true, hasError: false, cannotDisplay: false });
    });
  });

  describe('when the payload resolves', () => {
    beforeEach(() => createComponent());

    it('renders the JSON re-indented two spaces deep, for display alone', () => {
      expect(findBlock().find('code').element.textContent).toBe(
        '{\n  "schemaVersion": 2,\n  "mediaType": "application/vnd.oci.image.index.v1+json",\n  "manifests": []\n}',
      );
    });

    it('bounds the block in height and makes it a named region a keyboard can scroll', () => {
      const block = findBlock();

      expect(block.element.tagName).toBe('PRE');
      expect(block.attributes()).toMatchObject({
        role: 'region',
        tabindex: '0',
        'aria-label': 'Manifest payload',
      });
      expect(block.element.style.maxHeight).toBe('32rem');
      expect(block.element.style.overflowY).toBe('auto');
    });

    it('offers the payload to the clipboard', () => {
      expect(findCopyButton().props()).toMatchObject({
        text: MOCK_MANIFEST_PAYLOAD,
        title: 'Copy manifest',
      });
    });

    it('announces a completed copy', async () => {
      copyToClipboard.mockResolvedValue();

      findCopyButton().find('button').trigger('click');
      await waitForPromises();

      expect(copyToClipboard).toHaveBeenCalledWith(MOCK_MANIFEST_PAYLOAD, expect.anything());
      expect(findCopyButton().element.ariaNotify).toHaveBeenCalledWith('Copied to clipboard.');
    });

    it('reports a settled, displayable read', () => {
      expect(lastStatus()).toEqual({ isLoading: false, hasError: false, cannotDisplay: false });
    });
  });

  describe('a compact payload, as oras writes a referrer', () => {
    const compact = '{"schemaVersion":2,"mediaType":"application/vnd.oci.image.manifest.v1+json"}';

    beforeEach(() => mountWithPayload(compact));

    it('renders it across lines, two spaces deep', () => {
      expect(findBlock().find('code').element.textContent).toBe(
        '{\n  "schemaVersion": 2,\n  "mediaType": "application/vnd.oci.image.manifest.v1+json"\n}',
      );
    });

    it('copies it as the one line it is', () => {
      expect(findCopyButton().props('text')).toBe(compact);
    });
  });

  describe('a payload carrying markup', () => {
    const markup = '{"title":"<b>bold</b><img src=x onerror=alert(1)>&amp;"}';

    beforeEach(() => mountWithPayload(markup));

    it('renders the markup as literal characters, never as elements', () => {
      const code = findBlock().find('code').element;

      expect(code.textContent).toBe(
        '{\n  "title": "<b>bold</b><img src=x onerror=alert(1)>&amp;"\n}',
      );
      expect(code.querySelector('b, img')).toBeNull();
    });
  });

  describe('a payload carrying bidirectional controls and invisible characters', () => {
    const payload = '{"a":"x\u202Ey","b":"\u200B\u200B","c":"\u2066z\u2069","d":"\uFEFF"}';

    beforeEach(() => mountWithPayload(payload));

    it('displays every occurrence as its code-point label, so none reaches the screen', () => {
      expect(findBlock().find('code').element.textContent).toBe(
        '{\n  "a": "x⟨U+202E⟩y",\n  "b": "⟨U+200B⟩⟨U+200B⟩",\n  "c": "⟨U+2066⟩z⟨U+2069⟩",\n  "d": "⟨U+FEFF⟩"\n}',
      );
    });

    it('copies the characters as served, not their labels', () => {
      expect(findCopyButton().props('text')).toBe(payload);
    });
  });

  describe('a payload that writes a bidirectional control as a JSON escape', () => {
    const payload = '{"t":"a\\u202Eb"}';

    beforeEach(() => mountWithPayload(payload));

    it('labels the control the formatting decodes, so it never reaches the screen', () => {
      expect(findBlock().find('code').element.textContent).toBe('{\n  "t": "a⟨U+202E⟩b"\n}');
    });

    it('copies the escape as served', () => {
      expect(findCopyButton().props('text')).toBe(payload);
    });
  });

  describe('a payload that is not valid JSON', () => {
    const payload = '{"a":"x\u202Ey",}';

    beforeEach(() => mountWithPayload(payload));

    it('renders it as stored, its controls still labelled', () => {
      expect(findBlock().find('code').element.textContent).toBe('{"a":"x⟨U+202E⟩y",}');
    });
  });

  // U+200B is three bytes in UTF-8, so the second row is 4,000,002 bytes, past AR's default cap.
  describe.each([
    ['one invisible character', 1],
    ['4,000,002 bytes of one invisible character', 1333334],
  ])('a payload of %s', (_case, count) => {
    beforeEach(() => mountWithPayload('\u200B'.repeat(count)));

    it('renders as the one code element and one text node a payload holding one renders', () => {
      const code = findBlock().find('code').element;

      expect(findBlock().element.querySelectorAll('*')).toHaveLength(1);
      expect(code.childNodes).toHaveLength(1);
      expect(code.textContent).toHaveLength(count * '⟨U+200B⟩'.length);
    });
  });

  describe('when the payload resolves null', () => {
    beforeEach(() => mountWithPayload(null));

    it('says the payload cannot be displayed, with no block and no alert', () => {
      expect(findCannotDisplay().text()).toBe("This manifest's payload cannot be displayed.");
      expect(findBlock().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });

    it('reports the cannot-display state, for the live region', () => {
      expect(lastStatus()).toEqual({ isLoading: false, hasError: false, cannotDisplay: true });
    });
  });

  describe('when the manifest resolves null with no error', () => {
    beforeEach(() =>
      createComponent(successHandler(mockManifestPayloadRepository({ manifest: null }))),
    );

    it('renders no state of its own, since the page turns not-found', () => {
      expect(findCannotDisplay().exists()).toBe(false);
      expect(findBlock().exists()).toBe(false);
      expect(findAlert().exists()).toBe(false);
    });
  });

  describe('when the request itself fails', () => {
    beforeEach(async () => {
      createApollo();
      mountComponent();
      await waitForPromises();
      await mockApollo.rejectQuery(getManifestPayloadQuery, new Error('Unavailable'));
    });

    it('renders the payload error alert and reports the failure', () => {
      expect(findUnavailable().text()).toBe('Failed to load the manifest payload.');
      expect(findBlock().exists()).toBe(false);
      expect(lastStatus()).toEqual({ isLoading: false, hasError: true, cannotDisplay: false });
    });
  });

  describe.each`
    read                   | response
    ${'the raw read'}      | ${mockManifestPayloadReadFailure}
    ${'the manifest read'} | ${mockManifestReadFailure}
  `('when $read fails, so the result carries an error', ({ response }) => {
    beforeEach(async () => {
      createApollo(jest.fn().mockResolvedValue(response()));
      seedPageManifest();
      mountComponent();
      await resolveRead();
    });

    it('renders the payload error alert in place of the payload', () => {
      expect(findUnavailable().text()).toBe('Failed to load the manifest payload.');
      expect(findNamespaceState().exists()).toBe(false);
      expect(findBlock().exists()).toBe(false);
      expect(findCannotDisplay().exists()).toBe(false);
    });

    it('reports the failure, so the live region leaves it to the alert', () => {
      expect(lastStatus()).toEqual({ isLoading: false, hasError: true, cannotDisplay: false });
    });

    it('changes neither the cached manifest the page reads nor any cached payload', () => {
      expect(readPage().organization.artifactRegistryRepository.manifest.digest).toBe(
        MANIFEST_DIGEST,
      );
      expect(readPayload()).toBeNull();
    });
  });
  describe('when the namespace state refuses the read', () => {
    beforeEach(async () => {
      createApollo(jest.fn().mockResolvedValue(mockManifestNamespaceStateFailure()));
      seedPageManifest();
      mountComponent();
      await resolveRead();
    });

    it("shows AR's message in an informational alert, never the payload error alert", () => {
      expect(findNamespaceState().props('variant')).toBe('info');
      expect(findNamespaceState().text()).toBe('The namespace is disabled.');
      expect(findUnavailable().exists()).toBe(false);
      expect(findBlock().exists()).toBe(false);
      expect(findCannotDisplay().exists()).toBe(false);
    });

    it('reports it as a failure, so the live region leaves it to the alert', () => {
      expect(lastStatus()).toEqual({ isLoading: false, hasError: true, cannotDisplay: false });
    });

    it('changes neither the cached manifest the page reads nor any cached payload', () => {
      expect(readPage().organization.artifactRegistryRepository.manifest.digest).toBe(
        MANIFEST_DIGEST,
      );
      expect(readPayload()).toBeNull();
    });
  });
});
