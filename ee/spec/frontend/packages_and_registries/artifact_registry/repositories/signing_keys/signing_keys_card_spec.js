import { GlKeysetPagination } from '@gitlab/ui';
import { nextTick } from 'vue';
import { mountExtended } from 'helpers/vue_test_utils_helper';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import SigningKeysCard from 'ee/packages_and_registries/artifact_registry/repositories/signing_keys/signing_keys_card.vue';
import { mockRpmSigningKeysResponse } from '../../mock_data';

const rpmSigningKeys = (options) =>
  mockRpmSigningKeysResponse(options).data.organization.artifactRegistry.rpmSigningKeys;

describe('ArtifactRegistrySigningKeysCard', () => {
  let wrapper;

  const createComponent = (props = {}) => {
    wrapper = mountExtended(SigningKeysCard, {
      propsData: {
        title: 'RPM',
        caption: 'RPM signing keys',
        emptyText: 'There are no RPM signing keys yet.',
        signingKeys: rpmSigningKeys(),
        ...props,
      },
      scopedSlots: {
        form: `<button data-testid="form-slot" @click="props.hideForm">Done</button>`,
      },
      attachTo: document.body,
    });
  };

  const findCrud = () => wrapper.findComponent(CrudComponent);
  const findNames = () => wrapper.findAllByTestId('signing-key-name');
  const findDefaultBadges = () => wrapper.findAllByTestId('signing-key-default-badge');
  const findAlgorithms = () => wrapper.findAllByTestId('signing-key-algorithm');
  const findFingerprints = () => wrapper.findAllByTestId('signing-key-fingerprint');
  const findCopyButtons = () => wrapper.findAllComponents(ClipboardButton);
  const findEmpty = () => wrapper.findByTestId('crud-empty');
  const findPagination = () => wrapper.findByTestId('crud-pagination');
  const findKeysetPagination = () => wrapper.findComponent(GlKeysetPagination);
  const findAddButton = () => wrapper.findByRole('button', { name: 'Add key' });
  const findFormSlot = () => wrapper.findByTestId('form-slot');

  it('passes its title and loading state to the card', () => {
    createComponent({ isLoading: true });

    expect(findCrud().props()).toMatchObject({ title: 'RPM', titleTag: 'h3', isLoading: true });
  });

  describe('when there are signing keys', () => {
    beforeEach(() => {
      createComponent();
    });

    it('captions the table for screen readers', () => {
      expect(wrapper.find('caption').text()).toBe('RPM signing keys');
      expect(wrapper.find('table').classes()).toContain('[&>caption]:gl-sr-only');
    });

    it('marks each key name as its row header', () => {
      expect(
        wrapper.findAll('tbody tr').wrappers.map((row) => row.find('th[scope="row"]').text()),
      ).toEqual([expect.stringContaining('release-key'), expect.stringContaining('legacy-key')]);
    });

    it('renders a row per key', () => {
      expect(findNames().wrappers.map((name) => name.text())).toEqual([
        'release-key',
        'legacy-key',
      ]);
    });

    it('badges the default key only', () => {
      expect(findDefaultBadges()).toHaveLength(1);
      expect(findDefaultBadges().at(0).text()).toBe('Default');
      expect(findDefaultBadges().at(0).element.closest('tr').textContent).toContain('release-key');
    });

    it('labels the algorithms for people', () => {
      expect(findAlgorithms().wrappers.map((algorithm) => algorithm.text())).toEqual([
        'RSA 4096',
        'RSA 3072',
      ]);
    });

    it('renders the fingerprints in a monospace font', () => {
      expect(findFingerprints().at(0).text()).toBe('0123456789ABCDEF0123456789ABCDEF01234567');
      expect(findFingerprints().at(0).classes()).toContain('gl-font-monospace');
    });

    it('copies each fingerprint', () => {
      expect(findCopyButtons().wrappers.map((button) => button.props())).toEqual([
        expect.objectContaining({
          text: '0123456789ABCDEF0123456789ABCDEF01234567',
          title: 'Copy fingerprint of release-key',
        }),
        expect.objectContaining({
          text: 'FEDCBA9876543210FEDCBA9876543210FEDCBA98',
          title: 'Copy fingerprint of legacy-key',
        }),
      ]);
    });

    it('does not show the empty state', () => {
      expect(findEmpty().exists()).toBe(false);
    });
  });

  describe('the pagination', () => {
    it('is hidden on a single page', () => {
      createComponent();

      expect(findPagination().exists()).toBe(false);
      expect(findKeysetPagination().exists()).toBe(false);
    });

    it.each`
      hasNextPage | hasPreviousPage
      ${true}     | ${false}
      ${false}    | ${true}
      ${true}     | ${true}
    `(
      'is shown with the page info when hasNextPage is $hasNextPage and hasPreviousPage is $hasPreviousPage',
      ({ hasNextPage, hasPreviousPage }) => {
        createComponent({ signingKeys: rpmSigningKeys({ hasNextPage, hasPreviousPage }) });

        expect(findPagination().exists()).toBe(true);
        expect(findKeysetPagination().props()).toMatchObject({
          hasNextPage,
          hasPreviousPage,
          startCursor: 'start-cursor',
          endCursor: 'end-cursor',
          disabled: false,
        });
      },
    );

    it('is disabled while a page loads', () => {
      createComponent({
        signingKeys: rpmSigningKeys({ hasNextPage: true }),
        paginationDisabled: true,
      });

      expect(findKeysetPagination().props('disabled')).toBe(true);
    });

    it.each(['prev', 'next'])('re-emits %s with the cursor', (event) => {
      createComponent({
        signingKeys: rpmSigningKeys({ hasNextPage: true, hasPreviousPage: true }),
      });

      findKeysetPagination().vm.$emit(event, 'cursor');

      expect(wrapper.emitted(event)).toEqual([['cursor']]);
    });
  });

  describe('when there are no keys', () => {
    beforeEach(() => {
      createComponent({ signingKeys: rpmSigningKeys({ nodes: [] }) });
    });

    it('shows the empty text', () => {
      expect(findEmpty().text()).toBe('There are no RPM signing keys yet.');
      expect(findNames()).toHaveLength(0);
    });
  });

  describe('the Add key action', () => {
    it('is hidden by default', () => {
      createComponent();

      expect(findAddButton().exists()).toBe(false);
    });

    describe('when the viewer can add keys', () => {
      beforeEach(() => {
        createComponent({ canAdd: true });
      });

      it('is shown as the card toggle', () => {
        expect(findAddButton().text()).toBe('Add key');
        expect(findFormSlot().exists()).toBe(false);
      });

      it('opens the form in place of the button', async () => {
        await findAddButton().trigger('click');

        expect(findFormSlot().exists()).toBe(true);
        expect(findAddButton().exists()).toBe(false);
      });

      it('returns focus to the button when the form hides', async () => {
        await findAddButton().trigger('click');
        await findFormSlot().trigger('click');
        await nextTick();

        expect(findFormSlot().exists()).toBe(false);
        expect(document.activeElement).toBe(findAddButton().element);
      });
    });
  });
});
