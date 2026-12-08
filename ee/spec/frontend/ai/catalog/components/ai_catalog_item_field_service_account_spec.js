import { nextTick } from 'vue';
import { GlAvatarLabeled, GlLink, GlSprintf, GlButton } from '@gitlab/ui';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import AiCatalogItemField from 'ee/ai/catalog/components/ai_catalog_item_field.vue';
import AiCatalogItemFieldServiceAccount from 'ee/ai/catalog/components/ai_catalog_item_field_service_account.vue';
import ServiceAccountProjectMemberships from 'ee/ai/catalog/components/service_account_project_memberships.vue';
import ClipboardButton from '~/vue_shared/components/clipboard_button.vue';
import { mockServiceAccount } from '../mock_data';

describe('AiCatalogItemFieldServiceAccount', () => {
  let wrapper;

  const createComponent = ({ props = {}, attachTo } = {}) => {
    wrapper = shallowMountExtended(AiCatalogItemFieldServiceAccount, {
      propsData: {
        serviceAccount: mockServiceAccount,
        itemType: 'FLOW',
        ...props,
      },
      stubs: {
        GlSprintf,
        GlButton,
      },
      attachTo,
    });
  };

  const findServiceAccountField = () => wrapper.findComponent(AiCatalogItemField);
  const findAvatarLabeled = () => wrapper.findComponent(GlAvatarLabeled);
  const findCopyUsernameButton = () => wrapper.findComponent(ClipboardButton);
  const findViewPermissionsButton = () =>
    wrapper.findByRole('button', { name: 'View projects and permissions' });
  const findServiceAccountProjectMemberships = () =>
    wrapper.findComponent(ServiceAccountProjectMemberships);

  beforeEach(() => {
    createComponent();
  });

  it('renders the field title', () => {
    expect(findServiceAccountField().props('title')).toBe('Service account');
  });

  it('renders help text with full phrase', () => {
    expect(findServiceAccountField().text()).toContain('This service account runs the flow.');
  });

  it('renders service account docs link in help text', () => {
    const link = findServiceAccountField().findComponent(GlLink);
    expect(link.attributes('href')).toBe('/help/user/profile/service_accounts');
  });

  describe('when item is the Code Review foundational flow', () => {
    beforeEach(() => {
      createComponent({ props: { foundationalFlowReference: 'code_review/v1' } });
    });

    it('renders Code Review specific guidance', () => {
      const helpText = findServiceAccountField().text();
      expect(helpText).toContain(
        'is created automatically and used internally by the Code Review flow',
      );
      expect(helpText).toContain('assign @GitLabDuo as a reviewer on a merge request');
      expect(helpText).toContain('do not assign or mention this account');
    });

    it('renders service account docs link in help text', () => {
      const link = findServiceAccountField().findComponent(GlLink);
      expect(link.attributes('href')).toBe('/help/user/profile/service_accounts');
    });

    it('does not render the generic trigger message', () => {
      expect(findServiceAccountField().text()).not.toContain('This service account runs the flow.');
    });
  });

  it('renders the service account name and username linked to the user profile', () => {
    expect(findAvatarLabeled().props()).toMatchObject({
      label: 'Fix pipeline/v1',
      subLabel: '@ai-fix-pipeline-v1-group-1',
      labelLink: '/ai-fix-pipeline-v1-group-1',
      subLabelLink: '/ai-fix-pipeline-v1-group-1',
    });
    expect(findAvatarLabeled().attributes('src')).toBe('https://example.com/avatar.png');
  });

  it('adds user popover attributes to the name link', () => {
    expect(findAvatarLabeled().props('labelLinkAttrs')).toEqual({
      class: 'js-user-link',
      'data-user-id': 100,
      'data-username': 'ai-fix-pipeline-v1-group-1',
    });
  });

  it('renders a button that copies the username', () => {
    expect(findCopyUsernameButton().props()).toMatchObject({
      text: '@ai-fix-pipeline-v1-group-1',
      title: 'Copy username',
      category: 'tertiary',
      size: 'small',
    });
  });

  it('renders a small button to view projects and permissions', () => {
    const button = wrapper.findComponent(GlButton);

    expect(button.text()).toBe('View projects and permissions');
    expect(button.props('size')).toBe('small');
  });

  it('opens drawer when button is clicked', async () => {
    expect(findServiceAccountProjectMemberships().props('isOpen')).toBe(false);

    await findViewPermissionsButton().trigger('click');

    expect(findServiceAccountProjectMemberships().props('isOpen')).toBe(true);
  });

  describe('when the drawer is closed', () => {
    beforeEach(async () => {
      createComponent({ attachTo: document.body });

      await findViewPermissionsButton().trigger('click');
      findServiceAccountProjectMemberships().vm.$emit('close');
      await nextTick();
    });

    it('closes the drawer', () => {
      expect(findServiceAccountProjectMemberships().props('isOpen')).toBe(false);
    });

    it('returns focus to the view projects and permissions button', () => {
      expect(document.activeElement).toBe(findViewPermissionsButton().element);
    });
  });
});
