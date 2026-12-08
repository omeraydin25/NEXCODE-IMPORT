import { GlAvatar, GlAvatarLink, GlIcon } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AiCatalogItemAuthor from 'ee/ai/catalog/components/ai_catalog_item_author.vue';
import { mockAgent, mockCreatedByUser } from '../mock_data';

describe('AiCatalogItemAuthor', () => {
  let wrapper;

  const createComponent = ({ item = mockAgent, version = mockAgent.latestVersion } = {}) => {
    wrapper = shallowMountExtended(AiCatalogItemAuthor, {
      propsData: { item, version },
      stubs: { GlAvatarLink },
    });
  };

  const findLink = () => wrapper.findComponent(GlAvatarLink);
  const findAvatar = () => wrapper.findComponent(GlAvatar);
  const findIcon = () => wrapper.findComponent(GlIcon);

  describe('when the version has a GitLab user', () => {
    beforeEach(() => {
      createComponent();
    });

    it('links the name to their profile with the user popover data', () => {
      expect(findLink().text()).toBe(mockCreatedByUser.name);
      expect(findLink().attributes()).toMatchObject({
        href: mockCreatedByUser.webPath,
        'data-user-id': '1',
        'data-username': mockCreatedByUser.username,
      });
      expect(findLink().classes()).toContain('js-user-link');
    });

    it('shows their avatar next to the name', () => {
      expect(findAvatar().props()).toMatchObject({
        src: mockCreatedByUser.avatarUrl,
        entityName: mockCreatedByUser.name,
        size: 16,
      });
    });

    it('aligns the avatar with the first line when the name wraps', () => {
      expect(findLink().classes()).toContain('gl-items-start');
      expect(findAvatar().classes()).toEqual(expect.arrayContaining(['gl-mt-1', 'gl-shrink-0']));
    });
  });

  describe('when the item is GitLab-maintained', () => {
    beforeEach(() => {
      createComponent({ item: { ...mockAgent, verificationLevel: 'GITLAB_MAINTAINED' } });
    });

    it('shows GitLab with the verified tanuki instead of the version author', () => {
      expect(wrapper.text()).toBe('GitLab');
      expect(findIcon().props('name')).toBe('tanuki-verified');
      expect(findLink().exists()).toBe(false);
    });

    it('aligns the icon with the first line', () => {
      expect(findIcon().classes()).toEqual(expect.arrayContaining(['gl-mt-1', 'gl-shrink-0']));
    });
  });

  it('shows the git author name without a link when the version has no GitLab user', () => {
    createComponent({
      version: { ...mockAgent.latestVersion, createdBy: null, authorName: 'Jane Git' },
    });

    expect(wrapper.text()).toBe('Jane Git');
    expect(findLink().exists()).toBe(false);
  });

  it('shows "Unknown" when the version has no author', () => {
    createComponent({ version: { ...mockAgent.latestVersion, createdBy: null } });

    expect(wrapper.text()).toBe('Unknown');
  });

  it('shows "Unknown" when there is no version', () => {
    createComponent({ version: null });

    expect(wrapper.text()).toBe('Unknown');
  });
});
