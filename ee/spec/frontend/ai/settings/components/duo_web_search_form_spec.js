import { shallowMount } from '@vue/test-utils';
import { GlFormCheckbox, GlFormGroup, GlLink, GlSprintf } from '@gitlab/ui';
import DuoWebSearchForm from 'ee/ai/settings/components/duo_web_search_form.vue';
import DomainListCard from 'ee/ai/settings/components/domain_list_card.vue';

describe('DuoWebSearchForm', () => {
  let wrapper;

  const createComponent = ({ props = {} } = {}) => {
    wrapper = shallowMount(DuoWebSearchForm, {
      propsData: {
        webSearchEnabled: false,
        ...props,
      },
      stubs: {
        GlFormCheckbox,
        GlFormGroup,
        GlSprintf,
      },
    });
  };

  const findFormGroup = () => wrapper.findComponent(GlFormGroup);
  const findCheckbox = () => wrapper.findComponent(GlFormCheckbox);
  const findCheckboxLabel = () => findCheckbox().find('span');
  const findHelpLink = () => wrapper.findComponent(GlLink);
  const findDenylistCard = () => wrapper.findComponent(DomainListCard);

  beforeEach(() => {
    createComponent();
  });

  it('renders the section title', () => {
    expect(findFormGroup().props('label')).toBe('Web search');
  });

  it('renders the checkbox label', () => {
    expect(findCheckboxLabel().text()).toBe('Allow web search');
  });

  it('renders the help text', () => {
    expect(findCheckbox().text()).toContain(
      'Make web search available in GitLab Duo Chat for this group and its subgroups and projects. Users can then turn it on in a conversation. Learn more about web search.',
    );
  });

  it('links the help text to the web search docs', () => {
    expect(findHelpLink().text()).toBe('Learn more about web search');
    expect(findHelpLink().attributes('href')).toBe(
      '/help/user/gitlab_duo_chat/agentic_chat#allow-web-search-for-a-group',
    );
    expect(findHelpLink().attributes('target')).toBe('_blank');
  });

  it('exposes the checkbox under a stable test id', () => {
    expect(wrapper.find('[data-testid="web-search-enabled-checkbox"]').exists()).toBe(true);
  });

  describe('when instanceLevel is true', () => {
    beforeEach(() => {
      createComponent({ props: { instanceLevel: true } });
    });

    it('renders the instance help text', () => {
      expect(findCheckbox().text()).toContain(
        'Make web search available in GitLab Duo Chat for all groups and projects on this instance. Users can then turn it on in a conversation. Learn more about web search.',
      );
    });

    it('links the help text to the instance web search docs', () => {
      expect(findHelpLink().attributes('href')).toBe(
        '/help/user/gitlab_duo_chat/agentic_chat#allow-web-search-for-an-instance',
      );
    });
  });

  it.each`
    webSearchEnabled | description
    ${true}          | ${'checked'}
    ${false}         | ${'unchecked'}
  `(
    'renders the checkbox as $description when webSearchEnabled is $webSearchEnabled',
    ({ webSearchEnabled }) => {
      createComponent({ props: { webSearchEnabled } });

      expect(findCheckbox().props('checked')).toBe(webSearchEnabled);
    },
  );

  it.each([[true], [false]])('sets the checkbox disabled state to %p', (disabledCheckbox) => {
    createComponent({ props: { disabledCheckbox } });

    expect(findCheckbox().props('disabled')).toBe(disabledCheckbox);
  });

  it.each([[true], [false]])('emits change with %p when the checkbox is toggled', (value) => {
    findCheckbox().vm.$emit('change', value);

    expect(wrapper.emitted('change')).toEqual([[value]]);
  });

  describe('blocked websites', () => {
    it('renders the web search denylist card for the instance', () => {
      expect(findDenylistCard().props()).toMatchObject({
        domainType: 'WEB_SEARCH_DENIED',
        title: 'Blocked websites',
        emptyStateText: 'No blocked websites.',
        errorText: 'Failed to load blocked websites.',
        groupFullPath: null,
      });
    });

    it('passes the group path to the card', () => {
      createComponent({ props: { groupFullPath: 'my-group' } });

      expect(findDenylistCard().props('groupFullPath')).toBe('my-group');
    });

    it('renders the description', () => {
      expect(wrapper.text()).toContain(
        "GitLab Duo won't search or read these websites when web search is on. Subdomains are included. You can add up to 100 domains.",
      );
    });
  });
});
