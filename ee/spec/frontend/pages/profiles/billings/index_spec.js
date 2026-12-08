import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';

const mockLoadPricingApp = jest.fn();

jest.mock('~/lib/graphql', () => jest.fn());
jest.mock('~/lib/utils/vue3compat/init_vue_app', () => ({
  initVueApp: jest.fn(),
}));
// Exposes the loader so the spec can check that the app is a lazy-loaded
// component, the same way under Vue 2 and Vue 3.
jest.mock('vue', () => ({
  ...jest.requireActual('vue'),
  defineAsyncComponent: jest.fn((loader) => ({ loader })),
}));
jest.mock('ee/billings/pricing_information/components/app.vue', () => {
  mockLoadPricingApp();
  return {
    __esModule: true,
    default: { name: 'PricingInformationApp' },
  };
});

describe('Profile billings page', () => {
  const loadPage = async () => {
    await import('ee/pages/profiles/billings');
    const { initVueApp } = await import('~/lib/utils/vue3compat/init_vue_app');

    return initVueApp;
  };

  beforeEach(() => {
    jest.resetModules();
    mockLoadPricingApp.mockClear();
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it('mounts the pricing information app with an async component', async () => {
    setHTMLFixture('<div id="js-pricing-information"></div>');

    const initVueApp = await loadPage();

    expect(initVueApp).toHaveBeenCalledTimes(1);

    const [{ el, component }] = initVueApp.mock.calls[0];

    expect(el.id).toBe('js-pricing-information');
    expect(component).toEqual({ loader: expect.any(Function) });

    expect(mockLoadPricingApp).not.toHaveBeenCalled();
    const { default: loadedComponent } = await component.loader();
    const { default: expectedComponent } =
      await import('ee/billings/pricing_information/components/app.vue');

    expect(loadedComponent).toBe(expectedComponent);
    expect(mockLoadPricingApp).toHaveBeenCalledTimes(1);
  });

  it('does not mount the pricing app without its mount point', async () => {
    setHTMLFixture('<div></div>');

    const initVueApp = await loadPage();

    expect(initVueApp).not.toHaveBeenCalled();
    expect(mockLoadPricingApp).not.toHaveBeenCalled();
  });
});
