import { nextTick } from 'vue';
import { shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import Title from '~/issues/show/components/title.vue';

describe('Title component', () => {
  let wrapper;

  const getTitleHeader = () => wrapper.findByTestId('issue-title');

  const createWrapper = (props) => {
    setHTMLFixture(`<title />`);

    wrapper = shallowMountExtended(Title, {
      propsData: {
        issuableRef: '#1',
        titleHtml: 'Testing <img />',
        titleText: 'Testing',
        ...props,
      },
    });
  };

  afterEach(() => {
    resetHTMLFixture();
  });

  it('renders title HTML', () => {
    createWrapper();

    expect(getTitleHeader().element.innerHTML.trim()).toBe('Testing <img>');
  });

  it('renders an h1 with the actions slot by default', () => {
    createWrapper();

    expect(getTitleHeader().element.tagName).toBe('H1');
  });

  describe('when inHeading is true', () => {
    beforeEach(() => {
      createWrapper({ inHeading: true });
    });

    it('renders the title HTML in a span for the surrounding page heading', () => {
      expect(getTitleHeader().element.tagName).toBe('SPAN');
      expect(getTitleHeader().element.innerHTML.trim()).toBe('Testing <img>');
    });

    it('animates title changes', async () => {
      await wrapper.setProps({ titleHtml: 'test' });

      expect(getTitleHeader().classes('issue-realtime-pre-pulse')).toBe(true);
    });
  });

  it('animates title changes', async () => {
    createWrapper();

    await wrapper.setProps({
      titleHtml: 'test',
    });

    expect(getTitleHeader().classes('issue-realtime-pre-pulse')).toBe(true);

    jest.runAllTimers();
    await nextTick();

    expect(getTitleHeader().classes('issue-realtime-trigger-pulse')).toBe(true);
  });

  it('updates page title after changing title', async () => {
    createWrapper();

    await wrapper.setProps({
      titleHtml: 'changed',
      titleText: 'changed',
    });

    expect(document.querySelector('title').textContent.trim()).toContain('changed');
  });
});
