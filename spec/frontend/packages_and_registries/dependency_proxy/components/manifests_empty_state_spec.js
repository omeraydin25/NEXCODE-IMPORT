import { GlEmptyState, GlFormGroup, GlFormInputGroup, GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import ManifestsEmptyState from '~/packages_and_registries/dependency_proxy/components/manifests_empty_state.vue';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';

describe('manifests empty state', () => {
  let wrapper;

  const provideDefaults = {
    noManifestsIllustration: 'noManifestsIllustration',
  };

  const createComponent = ({ stubs = {} } = {}) => {
    wrapper = shallowMountExtended(ManifestsEmptyState, {
      provide: provideDefaults,
      stubs: {
        GlEmptyState,
        GlFormInputGroup,
        ...stubs,
      },
    });
  };

  const findDocsLink = () => wrapper.findComponent(GlLink);
  const findEmptyTextDescription = () => wrapper.findAllComponents(GlSprintf).at(0);
  const findDocumentationTextDescription = () => wrapper.findAllComponents(GlSprintf).at(1);
  const findClipBoardButton = () => wrapper.findComponent(ClipboardButton);
  const findFormGroup = () => wrapper.findComponent(GlFormGroup);
  const findFormInputGroup = () => wrapper.findComponent(GlFormInputGroup);
  const findEmptyState = () => wrapper.findComponent(GlEmptyState);

  beforeEach(() => {
    createComponent();
  });

  it('shows the empty state message', () => {
    expect(findEmptyState().props()).toMatchObject({
      svgPath: provideDefaults.noManifestsIllustration,
      title: 'There are no images in the cache',
    });
  });

  it('renders correct description', () => {
    expect(findEmptyTextDescription().attributes('message')).toBe(
      'To store docker images in Dependency Proxy cache, pull an image by tag in your %{codeStart}.gitlab-ci.yml%{codeEnd} file. In this example, the image is %{codeStart}alpine:latest%{codeEnd}',
    );
    expect(findDocumentationTextDescription().attributes('message')).toBe(
      '%{docLinkStart}See the documentation%{docLinkEnd} for other ways to store Docker images in Dependency Proxy cache.',
    );
  });

  it('renders a form group with a label', () => {
    expect(findFormGroup().attributes('label')).toBe('Pull image by digest example');
    expect(findFormGroup().props('labelSrOnly')).toBe(true);
    expect(findFormGroup().props('labelFor')).toBe('code-example');
  });

  it('renders a form input group', () => {
    createComponent({ stubs: { GlFormInputGroup: true } });

    expect(findFormInputGroup().exists()).toBe(true);
    expect(findFormInputGroup().attributes('id')).toBe('code-example');
    expect(findFormInputGroup().props('value')).toBe(ManifestsEmptyState.codeExample);
    expect(findFormInputGroup().attributes('readonly')).toBeDefined();
    expect(findFormInputGroup().props('selectOnClick')).toBe(true);
  });

  it('form input group has a clipboard button', () => {
    expect(findClipBoardButton().exists()).toBe(true);
    expect(findClipBoardButton().props()).toMatchObject({
      text: ManifestsEmptyState.codeExample,
      title: 'Copy example',
    });
  });

  it('shows link to docs', () => {
    createComponent({ stubs: { GlSprintf } });

    expect(findDocsLink().attributes('href')).toBe(
      ManifestsEmptyState.links.DEPENDENCY_PROXY_HELP_PAGE_PATH,
    );
  });
});
