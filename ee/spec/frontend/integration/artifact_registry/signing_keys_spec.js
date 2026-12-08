import { waitFor } from '@testing-library/vue';
import { expectGraphQLCalls, snapshotRequests } from 'ee_jest/integration/core/operation_helpers';
import { setFeatureFlags } from 'ee_jest/integration/helpers/setup_utils';
import {
  findButtonContainingText,
  findToastMessages,
  getText,
  screen,
  setInputValue,
  waitAndClick,
  waitForElement,
  within,
} from 'ee_jest/integration/helpers/test_helpers';
import { mountArtifactRegistryApp } from './test_setup';

const findHeaderActions = () => screen.queryByTestId('header-actions');
const findPanel = () => screen.queryByTestId('signing-keys-panel');
const withinPanel = (testId) => {
  const panel = findPanel();
  return panel ? within(panel).queryByTestId(testId) : null;
};
const keyNames = () =>
  Array.from(findPanel()?.querySelectorAll('[data-testid="signing-key-name"]') ?? [], getText);

describe('Artifact Registry RPM signing keys', () => {
  setupBeforeEach(async () => {
    const portal = document.createElement('div');
    portal.id = 'contextual-panel-portal';
    document.body.appendChild(portal);

    setFeatureFlags({ artifactRegistryRpmUi: true });
    mountArtifactRegistryApp('/');

    await waitAndClick(() => findHeaderActions()?.querySelector('button') ?? null);
    // GlDisclosureDropdownItem replaces the item's data-testid with its own.
    await waitAndClick(() => {
      const actions = findHeaderActions();
      return actions ? findButtonContainingText('Signing keys', actions) : null;
    });
    await waitForElement(() => (keyNames().length ? findPanel() : null));
  });

  afterEach(() => {
    document.getElementById('contextual-panel-portal')?.remove();
  });

  it('lists the keys of the organization', () => {
    expect(keyNames()).toEqual(['release-key']);
  });

  it('adds a key, announces it, and lists it', async () => {
    const baseline = snapshotRequests();

    await waitAndClick(() => withinPanel('crud-form-toggle'));
    setInputValue(await waitForElement(() => withinPanel('rpm-signing-key-name')), 'new-key');
    await waitAndClick(() => withinPanel('rpm-signing-key-submit'));

    await waitFor(() => {
      expect(findToastMessages()).toContain('Signing key new-key added.');
      expect(keyNames()).toEqual(['release-key', 'new-key']);
      expect(withinPanel('rpm-signing-key-form')).toBeNull();
      expectGraphQLCalls(baseline, {
        expect: ['createArtifactRegistryRpmSigningKey', 'getArtifactRegistryRpmSigningKeys'],
        forbid: ['getArtifactRegistryRepositories'],
      });
    });
  });
});
