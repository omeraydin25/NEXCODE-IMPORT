import { createWrapper } from '@vue/test-utils';
import { initSamlReloadModal } from 'ee/saml_sso/reload';
import SamlReloadModal from 'ee/saml_sso/components/saml_reload_modal.vue';
import { unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';

jest.mock('ee/saml_sso/saml_sessions', () => ({ getExpiringSamlSession: jest.fn() }));

describe('initSamlReloadModal', () => {
  let app;

  afterEach(() => {
    unmountVueApp(app);
    app = null;
    resetHTMLFixture();
  });

  it('returns null when the mount element is absent', () => {
    expect(initSamlReloadModal()).toBeNull();
  });

  it('mounts the reload modal with the provider ID and sessions URL from the element', () => {
    setHTMLFixture(
      '<div id="js-saml-reload" data-saml-provider-id="42" data-saml-sessions-url="/groups/example/saml/sessions"></div>',
    );

    app = initSamlReloadModal();

    expect(createWrapper(app).findComponent(SamlReloadModal).props()).toEqual({
      samlProviderId: 42,
      samlSessionsUrl: '/groups/example/saml/sessions',
    });
  });
});
