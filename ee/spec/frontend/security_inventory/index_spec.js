import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import initSecurityInventory from 'ee/security_inventory';
import App from 'ee/security_inventory/components/app.vue';

jest.mock('~/lib/utils/vue3compat/init_vue_app');

describe('initSecurityInventory', () => {
  afterEach(() => {
    document.body.innerHTML = '';
  });

  it('returns null when el is not provided', () => {
    expect(initSecurityInventory()).toBe(null);
    expect(initVueApp).not.toHaveBeenCalled();
  });

  it('passes rootGroupId to the app', () => {
    const el = document.createElement('div');
    el.id = 'js-group-security-inventory';
    el.dataset.rootGroupId = '42';
    document.body.appendChild(el);

    initSecurityInventory();

    expect(initVueApp).toHaveBeenCalledWith(
      expect.objectContaining({
        el,
        component: App,
        provide: expect.objectContaining({ rootGroupId: '42' }),
      }),
    );
  });
});
