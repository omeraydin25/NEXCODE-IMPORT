import { GlFilteredSearchToken } from '@gitlab/ui';
import { mountExtended, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { stubComponent } from 'helpers/stub_component';
import PublishedToken from 'ee/packages_and_registries/artifact_registry/repositories/versions/published_token.vue';

const CONFIG = {
  type: 'published',
  title: 'Published',
  operators: [
    { value: '>', description: 'more than' },
    { value: '<', description: 'less than' },
  ],
};

describe('ArtifactRegistryPublishedToken', () => {
  let wrapper;

  const onComplete = jest.fn();

  const findToken = () => wrapper.findComponent(GlFilteredSearchToken);
  const renderedText = () => wrapper.text().replace(/\s+/g, ' ');

  // The bar hands each token the friendly-text flag and its listeners.
  const createComponent = ({ data = '30', active = false } = {}) => {
    wrapper = mountExtended(PublishedToken, {
      propsData: { config: CONFIG, value: { operator: '>', data }, active },
      attrs: { showFriendlyText: true },
      listeners: { complete: onComplete },
      provide: {
        portalName: 'fake target',
        alignSuggestions: () => {},
        termsAsTokens: () => true,
      },
    });
  };

  describe('the rendered value', () => {
    it.each`
      data       | text
      ${'1'}     | ${'1 day ago'}
      ${'30'}    | ${'30 days ago'}
      ${'36500'} | ${'36,500 days ago'}
    `('reads $data as "$text"', ({ data, text }) => {
      createComponent({ data });

      expect(renderedText()).toContain(`Published more than ${text}`);
    });

    it.each(['0', '1.5', 'abc'])('renders %s as typed, since it names no days', (data) => {
      createComponent({ data });

      expect(renderedText()).toContain(`Published more than ${data}`);
      expect(renderedText()).not.toContain('ago');
    });
  });

  it('passes its config, value and state to the token', () => {
    createComponent({ active: true });

    expect(findToken().props()).toMatchObject({
      config: CONFIG,
      value: { operator: '>', data: '30' },
      active: true,
    });
  });

  it('forwards what the token emits to the bar', () => {
    createComponent();

    findToken().vm.$emit('complete', '30');

    expect(onComplete).toHaveBeenCalledWith('30');
  });

  describe('the suggestions', () => {
    beforeEach(() => {
      wrapper = shallowMountExtended(PublishedToken, {
        propsData: { config: CONFIG, value: { operator: '>', data: '' }, active: true },
        stubs: {
          GlFilteredSearchToken: stubComponent(GlFilteredSearchToken, {
            template: '<div><slot name="suggestions" /></div>',
          }),
        },
      });
    });

    it('asks for a number of days', () => {
      expect(wrapper.text()).toBe('Enter a number of days');
    });
  });
});
