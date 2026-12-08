import { GlAlert } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import { stubComponent } from 'helpers/stub_component';
import waitForPromises from 'helpers/wait_for_promises';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import RpmSigningKeyForm from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/rpm_signing_key_form.vue';
import SigningKeysCard from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/signing_keys_card.vue';
import SigningKeysPanel from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/signing_keys_panel.vue';
import getRpmSigningKeysQuery from 'ee/packages_and_registries/artifact_registry/graphql/queries/get_rpm_signing_keys.query.graphql';
import createRpmSigningKeyMutation from 'ee/packages_and_registries/artifact_registry/graphql/mutations/create_rpm_signing_key.mutation.graphql';
import {
  ORGANIZATION_GID,
  REGISTRY_ID,
  mockArtifactRegistryResponse,
  mockCreateRpmSigningKeyResponse,
  mockDeniedNamespacePermissions,
  mockNamespacePermissions,
  mockRpmSigningKey,
  mockRpmSigningKeysResponse,
} from '../../mock_data';

Vue.use(VueApollo);

const FIRST_PAGE = { organizationId: ORGANIZATION_GID, first: 10 };

describe('ArtifactRegistrySigningKeysPanel', () => {
  let wrapper;
  let signingKeysHandler;
  let mockApollo;
  const toast = { show: jest.fn() };

  const createComponent = ({
    open = true,
    permissions = null,
    provide = {},
    handler = jest.fn().mockResolvedValue(mockRpmSigningKeysResponse()),
  } = {}) => {
    signingKeysHandler = handler;
    mockApollo = createControlledMockApollo([
      [getRpmSigningKeysQuery, signingKeysHandler],
      [createRpmSigningKeyMutation, mockCreateRpmSigningKeyResponse()],
    ]);

    wrapper = mountExtended(SigningKeysPanel, {
      propsData: { open, permissions },
      apolloProvider: mockApollo.apolloProvider,
      provide: { organizationGid: ORGANIZATION_GID, ...provide },
      mocks: { $toast: toast },
      stubs: { MountingPortal: stubComponent(MountingPortal, { name: 'MountingPortal' }) },
      attachTo: document.body,
    });
  };

  const findDynamicPanel = () => wrapper.findComponent(DynamicPanel);
  const findPanel = () => wrapper.findByTestId('signing-keys-panel');
  const findHeading = () => findPanel().find('h2');
  const findDescription = () => wrapper.findByTestId('signing-keys-description');
  const findCard = () => wrapper.findComponent(SigningKeysCard);
  const findAlert = () => wrapper.findComponent(GlAlert);
  const findCloseButton = () => wrapper.findByTestId('panel-close-button');
  const findPrevButton = () => wrapper.findByTestId('prevButton');
  const findNextButton = () => wrapper.findByTestId('nextButton');
  const findKeyNames = () =>
    wrapper.findAllByTestId('signing-key-name').wrappers.map((w) => w.text());

  const answerPendingRead = async (data) => {
    await waitForPromises();
    await mockApollo.resolveQuery(getRpmSigningKeysQuery, data);
  };
  const failPendingRead = async (error) => {
    await waitForPromises();
    await mockApollo.rejectQuery(getRpmSigningKeysQuery, error);
  };
  const reopen = async () => {
    await wrapper.setProps({ open: false });
    await wrapper.setProps({ open: true });
  };
  const findAddButton = () => wrapper.findByRole('button', { name: 'Add key' });
  const findForm = () => wrapper.findComponent(RpmSigningKeyForm);
  const pressEscape = () =>
    document.dispatchEvent(
      new KeyboardEvent('keydown', { key: 'Escape', keyCode: 27, bubbles: true }),
    );

  describe('when closed', () => {
    beforeEach(async () => {
      createComponent({ open: false });
      await waitForPromises();
    });

    it('renders no panel', () => {
      expect(findDynamicPanel().exists()).toBe(false);
    });

    it('does not query the keys', () => {
      expect(signingKeysHandler).not.toHaveBeenCalled();
    });

    it('ignores Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();
    });
  });

  describe('while the keys load', () => {
    beforeEach(async () => {
      createComponent();
      await waitForPromises();
    });

    it('renders the RPM card in its loading state', () => {
      expect(signingKeysHandler).toHaveBeenCalledTimes(1);
      expect(findCard().props()).toMatchObject({ title: 'RPM', isLoading: true });
      expect(findAlert().exists()).toBe(false);
    });
  });

  describe('when open with signing keys', () => {
    beforeEach(async () => {
      createComponent();
      await answerPendingRead();
    });

    it('is a region named by its heading', () => {
      expect(findHeading().text()).toBe('Signing keys');
      expect(findPanel().attributes('role')).toBe('region');
      expect(findPanel().attributes('aria-labelledby')).toBe(findHeading().attributes('id'));
    });

    it('queries the first page of keys of the organization', () => {
      expect(signingKeysHandler).toHaveBeenCalledWith(FIRST_PAGE);
    });

    it('describes what the keys are for', () => {
      expect(findDescription().text()).toBe(
        'Hosted RPM repositories sign their metadata with a signing key. New hosted RPM repositories use the default key.',
      );
    });

    it('hands the keys to the RPM card', () => {
      expect(findCard().props()).toMatchObject({
        title: 'RPM',
        caption: 'RPM signing keys',
        emptyText: 'There are no RPM signing keys yet. Hosted RPM repositories need a signing key.',
        isLoading: false,
        signingKeys: mockRpmSigningKeysResponse().data.organization.artifactRegistry.rpmSigningKeys,
      });
      expect(wrapper.findAllByTestId('signing-key-name')).toHaveLength(2);
    });

    it('emits close when its Close button is pressed', async () => {
      await findCloseButton().trigger('click');

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('emits close on Escape', () => {
      pressEscape();

      expect(wrapper.emitted('close')).toEqual([[]]);
    });

    it('leaves other keys alone', () => {
      document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' }));

      expect(wrapper.emitted('close')).toBeUndefined();
    });

    it.each(['input', 'textarea', 'select'])('leaves Escape to a focused %s', (tag) => {
      const field = document.createElement(tag);
      document.body.appendChild(field);
      field.focus();

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      field.remove();
    });

    it('leaves Escape to an open modal', () => {
      document.body.classList.add('modal-open');

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      document.body.classList.remove('modal-open');
    });

    it('leaves Escape to an open drawer', () => {
      const drawer = document.createElement('aside');
      drawer.classList.add('gl-drawer');
      document.body.appendChild(drawer);

      pressEscape();

      expect(wrapper.emitted('close')).toBeUndefined();

      drawer.remove();
    });
  });

  it('reads the keys again each time it opens', async () => {
    const renamedKeys = mockRpmSigningKeysResponse({
      nodes: [mockRpmSigningKey({ name: 'renamed-key' })],
    });
    createComponent({
      handler: jest
        .fn()
        .mockResolvedValueOnce(mockRpmSigningKeysResponse())
        .mockResolvedValueOnce(renamedKeys),
    });
    await answerPendingRead();

    await reopen();

    expect(findCard().props('isLoading')).toBe(false);

    await answerPendingRead();

    expect(signingKeysHandler).toHaveBeenCalledTimes(2);
    expect(findKeyNames()).toEqual(['renamed-key']);
  });

  describe('pagination', () => {
    const secondPage = mockRpmSigningKeysResponse({
      nodes: [mockRpmSigningKey({ name: 'second-page-key' })],
      hasPreviousPage: true,
    });

    beforeEach(async () => {
      createComponent({
        handler: jest
          .fn()
          .mockResolvedValueOnce(mockRpmSigningKeysResponse({ hasNextPage: true }))
          .mockResolvedValue(secondPage),
      });
      await answerPendingRead();
    });

    it('fetches the next page after the end cursor', async () => {
      await findNextButton().trigger('click');
      await answerPendingRead();

      expect(signingKeysHandler).toHaveBeenLastCalledWith({
        ...FIRST_PAGE,
        after: 'end-cursor',
      });
      expect(findKeyNames()).toEqual(['second-page-key']);
    });

    it('disables the pagination while a page loads', async () => {
      await findNextButton().trigger('click');
      await waitForPromises();

      expect(findCard().props('paginationDisabled')).toBe(true);
    });

    it('fetches the previous page before the start cursor', async () => {
      await findNextButton().trigger('click');
      await answerPendingRead();

      await findPrevButton().trigger('click');
      await answerPendingRead();

      expect(signingKeysHandler).toHaveBeenLastCalledWith({
        organizationId: ORGANIZATION_GID,
        last: 10,
        before: 'start-cursor',
      });
    });

    it('returns to the first page when it reopens', async () => {
      await findNextButton().trigger('click');
      await answerPendingRead();

      await reopen();
      await answerPendingRead();

      expect(signingKeysHandler).toHaveBeenCalledTimes(3);
      expect(signingKeysHandler).toHaveBeenLastCalledWith(FIRST_PAGE);
    });
  });

  describe('when there are no keys', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mockRpmSigningKeysResponse({ nodes: [] })),
      });
      await answerPendingRead();
    });

    it('renders the empty state of the card', () => {
      expect(wrapper.findByTestId('crud-empty').text()).toBe(
        'There are no RPM signing keys yet. Hosted RPM repositories need a signing key.',
      );
    });
  });

  describe('when the keys cannot be read', () => {
    it.each`
      case                      | settle
      ${'the field is null'}    | ${() => answerPendingRead(mockArtifactRegistryResponse({ __typename: 'ArtifactRegistry', id: REGISTRY_ID, rpmSigningKeys: null }))}
      ${'the registry is null'} | ${() => answerPendingRead(mockArtifactRegistryResponse(null))}
      ${'the query fails'}      | ${() => failPendingRead(new Error('GraphQL error'))}
    `('shows an alert instead of the card when $case', async ({ settle }) => {
      createComponent();
      await settle();

      expect(findCard().exists()).toBe(false);
      expect(findAlert().props()).toMatchObject({ variant: 'danger', dismissible: false });
      expect(findAlert().text()).toBe('Signing keys could not be loaded. Please try again.');
    });
  });

  describe('when a read fails after the keys loaded once', () => {
    beforeEach(async () => {
      createComponent();
      await answerPendingRead();
    });

    it('shows the alert instead of the old keys on reopen', async () => {
      await reopen();
      await failPendingRead(new Error('Artifact Registry is down'));

      expect(findAlert().text()).toBe('Signing keys could not be loaded. Please try again.');
      expect(findCard().exists()).toBe(false);
    });
  });

  describe('when the next page cannot be read', () => {
    beforeEach(async () => {
      createComponent({
        handler: jest.fn().mockResolvedValue(mockRpmSigningKeysResponse({ hasNextPage: true })),
      });
      await answerPendingRead();
      findNextButton().element.focus();
      await findNextButton().trigger('click');
      await failPendingRead(new Error('Artifact Registry is down'));
      await nextTick();
    });

    it('moves focus to the panel', () => {
      expect(findAlert().text()).toBe('Signing keys could not be loaded. Please try again.');
      expect(document.activeElement).toBe(findPanel().element);
    });
  });

  describe('when a read fails while focus is outside the panel', () => {
    let outside;

    beforeEach(async () => {
      outside = document.createElement('button');
      document.body.appendChild(outside);
      createComponent();
      await nextTick();
      outside.focus();
      await failPendingRead(new Error('Artifact Registry is down'));
      await nextTick();
    });

    afterEach(() => {
      outside.remove();
    });

    it('leaves focus where it is', () => {
      expect(document.activeElement).toBe(outside);
    });
  });

  it('stops listening for Escape when it unmounts', () => {
    const addEventListenerSpy = jest.spyOn(document, 'addEventListener');
    const removeEventListenerSpy = jest.spyOn(document, 'removeEventListener');
    createComponent();
    const [, keydownListener] = addEventListenerSpy.mock.calls.find(([type]) => type === 'keydown');

    wrapper.destroy();

    expect(removeEventListenerSpy).toHaveBeenCalledWith('keydown', keydownListener);
  });

  it('moves focus into the panel when it opens', async () => {
    createComponent({ open: false });

    await wrapper.setProps({ open: true });
    await nextTick();

    expect(document.activeElement).toBe(findPanel().element);
  });

  describe('adding an RPM key', () => {
    const createWithForm = async (options = {}) => {
      createComponent({ permissions: mockNamespacePermissions(), ...options });
      await answerPendingRead();
      await findAddButton().trigger('click');
    };
    const createKey = () => findForm().vm.$emit('created', mockRpmSigningKey({ name: 'new-key' }));

    it.each`
      case                                    | permissions                         | isRegistryReadOnly | canAdd
      ${'the viewer can create repositories'} | ${mockNamespacePermissions()}       | ${false}           | ${true}
      ${'the viewer cannot'}                  | ${mockDeniedNamespacePermissions()} | ${false}           | ${false}
      ${'permissions are unknown'}            | ${null}                             | ${false}           | ${false}
      ${'the registry is read-only'}          | ${mockNamespacePermissions()}       | ${true}            | ${false}
    `('is offered: $canAdd, when $case', async ({ permissions, isRegistryReadOnly, canAdd }) => {
      createComponent({ permissions, provide: { isRegistryReadOnly } });
      await answerPendingRead();

      expect(findCard().props('canAdd')).toBe(canAdd);
    });

    describe('when a key is created', () => {
      beforeEach(async () => {
        await createWithForm();
        createKey();
        await answerPendingRead();
      });

      it('closes the form', () => {
        expect(findForm().exists()).toBe(false);
      });

      it('leaves announcing the key to the form', () => {
        expect(toast.show).not.toHaveBeenCalled();
      });

      it('refreshes the keys', () => {
        expect(signingKeysHandler).toHaveBeenCalledTimes(2);
      });
    });

    it('refreshes the page it is on', async () => {
      createComponent({
        permissions: mockNamespacePermissions(),
        handler: jest.fn().mockResolvedValue(mockRpmSigningKeysResponse({ hasNextPage: true })),
      });
      await answerPendingRead();
      await findNextButton().trigger('click');
      await answerPendingRead();

      await findAddButton().trigger('click');
      createKey();
      await answerPendingRead();

      expect(signingKeysHandler).toHaveBeenCalledTimes(3);
      expect(signingKeysHandler).toHaveBeenLastCalledWith({ ...FIRST_PAGE, after: 'end-cursor' });
    });

    it('announces the key when the panel closes before the key is saved', async () => {
      await createWithForm();
      await findForm().find('input').setValue('new-key');
      await wrapper.findByTestId('rpm-signing-key-form').trigger('submit');
      await waitForPromises();

      await wrapper.setProps({ open: false });
      await mockApollo.resolveMutation(createRpmSigningKeyMutation);
      await waitForPromises();

      expect(findForm().exists()).toBe(false);
      expect(toast.show).toHaveBeenCalledWith('Signing key release-key added.');
    });

    it('shows the load error when the refresh fails', async () => {
      await createWithForm();
      createKey();
      await failPendingRead(new Error('GraphQL error'));

      expect(findCard().exists()).toBe(false);
      expect(findAlert().text()).toBe('Signing keys could not be loaded. Please try again.');
    });

    it('closes the form when it is cancelled', async () => {
      await createWithForm();
      await findForm().vm.$emit('cancel');

      expect(findForm().exists()).toBe(false);
      expect(signingKeysHandler).toHaveBeenCalledTimes(1);
    });
  });
});
