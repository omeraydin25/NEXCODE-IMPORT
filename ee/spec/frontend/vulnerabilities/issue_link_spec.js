import jiraLogo from '@gitlab/svgs/dist/illustrations/logos/jira.svg?url';
import { GlIcon, GlLink, GlSprintf } from '@gitlab/ui';
import { shallowMount } from '@vue/test-utils';
import IssueLink from 'ee/vulnerabilities/components/issue_link.vue';
import { getBinding, createMockDirective } from 'helpers/vue_mock_directive';
import { extendedWrapper } from 'helpers/vue_test_utils_helper';

describe('IssueLink component', () => {
  let wrapper;

  const createIssue = (options) => ({
    title: 'my-issue',
    iid: 12,
    webUrl: 'http://localhost/issues/~/12',
    webPath: '/issues/~/12',
    ...options,
  });

  const createWrapper = ({ propsData }) => {
    return extendedWrapper(
      shallowMount(IssueLink, {
        propsData,
        directives: {
          GlTooltip: createMockDirective('gl-tooltip'),
        },
        // this allows us to retrieve the rendered text
        stubs: { GlSprintf },
      }),
    );
  };

  const findIssueLink = () => wrapper.findComponent(GlLink);
  const findIcon = () => wrapper.findComponent(GlIcon);

  describe.each`
    isJira   | href
    ${true}  | ${'http://localhost/issues/~/12'}
    ${false} | ${'/issues/~/12'}
  `('internal and Jira issues with "isJira" set to "$isJira"', ({ isJira, href }) => {
    const issue = createIssue();

    beforeEach(() => {
      wrapper = createWrapper({ propsData: { issue, isJira } });
    });

    it('should contain a link to the issue', () => {
      expect(findIssueLink().attributes('href')).toBe(href);
    });

    it('opens the link in a new tab', () => {
      expect(findIssueLink().attributes('target')).toBe('_blank');
    });

    it('should contain the title', () => {
      const tooltip = getBinding(findIssueLink().element, 'gl-tooltip');
      expect(tooltip).toBeDefined();
      expect(tooltip.value).toBe(issue.title);
    });
  });

  describe('internal issues', () => {
    describe.each`
      state       | icon                 | shouldContainClosedText
      ${'opened'} | ${'work-item-issue'} | ${false}
      ${'closed'} | ${'issue-close'}     | ${true}
    `('with state "$state"', ({ state, icon, shouldContainClosedText }) => {
      beforeEach(() => {
        wrapper = createWrapper({ propsData: { issue: createIssue({ state }) } });
      });

      it('should contain the correct issue icon', () => {
        expect(findIcon().exists()).toBe(true);
        expect(findIcon().attributes('name')).toBe(icon);
      });

      it(`${
        shouldContainClosedText ? 'should' : 'should not'
      } contain a text that marks it as closed`, () => {
        expect(findIssueLink().text().includes('closed')).toBe(shouldContainClosedText);
      });
    });
  });

  describe('Jira issues', () => {
    beforeEach(() => {
      wrapper = createWrapper({
        propsData: { issue: createIssue(), isJira: true },
      });
    });

    it('should contain a Jira logo image', () => {
      const logo = wrapper.findByTestId('jira-logo');

      expect(logo.element.src).toBe(jiraLogo);
      expect(logo.attributes('alt')).toBe('');
    });

    it('should contain an external-link icon', () => {
      expect(findIcon().attributes('name')).toBe('external-link');
    });
  });
});
