import $ from 'jquery';
import 'vendor/bootstrap/js/src/collapse';
import '~/commons/bootstrap';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import { createMirrorForm } from 'jest/mirrors/mock_data';
import MirrorRepos from '~/mirrors/mirror_repos';
import SSHMirror from '~/mirrors/ssh_mirror';

describe('SSHMirror', () => {
  let sshMirror;

  const findRepositoryUrlInput = () => document.querySelector('.js-repo-url');
  const findHostKeysSection = () => document.querySelector('.js-ssh-host-keys-section');
  const findKnownHostsInput = () => document.querySelector('.js-known-hosts');
  const findFingerprintsList = () => document.querySelector('.js-fingerprints-list');

  beforeEach(() => {
    setHTMLFixture(`
      <form class="js-mirror-form">
        <input class="js-repo-url" required pattern="(ssh|http|https|git)://.+" />
        <select class="js-mirror-auth-type">
          <option value="password">Password</option>
          <option value="ssh_public_key">SSH public key</option>
        </select>
        <input class="js-hidden-mirror-auth-type" />
        <div class="js-well-password-auth collapse"></div>
        <div class="js-ssh-host-keys-section collapse">
          <button class="js-detect-host-keys" type="button">Detect host keys</button>
          <button class="btn-show-advanced" type="button">Input host keys manually</button>
          <div class="js-fingerprint-ssh-info">
            <div class="js-fingerprint-verification"></div>
            <div class="js-fingerprints-list"></div>
          </div>
          <textarea class="js-known-hosts"></textarea>
        </div>
      </form>
    `);

    sshMirror = new SSHMirror('.js-mirror-form');
    sshMirror.init();
    jest.runAllTimers();
  });

  afterEach(() => {
    sshMirror.destroy();
    resetHTMLFixture();
  });

  it('shows the host key buttons when an SSH URL is entered without a keystroke', () => {
    expect(findHostKeysSection().classList).not.toContain('show');

    findRepositoryUrlInput().value = 'ssh://git@example.com/group/project.git';
    $(findRepositoryUrlInput()).trigger('input');
    jest.runAllTimers();

    expect(findHostKeysSection().classList).toContain('show');
  });

  it('invalidates fingerprints when known hosts change without a keystroke', () => {
    findKnownHostsInput().value = 'example.com ssh-ed25519 AAAA';
    $(findKnownHostsInput()).trigger('input');

    expect(findFingerprintsList().classList).toContain('invalidate');
  });
});

describe('SSHMirror with MirrorRepos', () => {
  afterEach(() => {
    resetHTMLFixture();
  });

  it('keeps the MirrorRepos URL listener after destroy', () => {
    setHTMLFixture(`<div class="js-mirror-settings">${createMirrorForm()}</div>`);
    const mirrorRepos = new MirrorRepos(document.querySelector('.js-mirror-settings'));
    mirrorRepos.init();

    mirrorRepos.sshMirror.destroy();

    const urlInput = document.querySelector('.js-mirror-url');
    urlInput.value = 'https://example.com/updated.git';
    $(urlInput).trigger('input');
    jest.runOnlyPendingTimers();

    expect(document.querySelector('.js-mirror-url-hidden').value).toBe(
      'https://example.com/updated.git',
    );
  });
});
