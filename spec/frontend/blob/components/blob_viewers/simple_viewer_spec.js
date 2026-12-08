import Vue, { nextTick } from 'vue';
import VueApollo from 'vue-apollo';
import { shallowMount } from '@vue/test-utils';
import createMockApollo, { createControlledMockApollo } from 'helpers/mock_apollo_helper';
import {
  HIGHLIGHT_CLASS_NAME,
  HIGHLIGHT_TOP_CLASS_NAME,
  HIGHLIGHT_BOTTOM_CLASS_NAME,
  MAX_BLAME_LINES,
} from '~/blob/components/blob_viewers/constants';
import SimpleViewer from '~/blob/components/blob_viewers/simple_viewer.vue';
import waitForPromises from 'helpers/wait_for_promises';
import * as urlUtility from '~/lib/utils/url_utility';
import { createAlert } from '~/alert';
import blameDataQuery from '~/blob/components/source_viewer/queries/blame_data.query.graphql';
import Blame from '~/blob/components/source_viewer/components/blame_info.vue';

import { BLAME_DATA_QUERY_RESPONSE_MOCK } from './mock_data';

jest.mock('~/alert');

Vue.use(VueApollo);

describe('Blob Simple Viewer component', () => {
  let wrapper;
  let fakeApollo;
  const contentMock = `<span id="LC1">First</span>\n<span id="LC2">Second</span>\n<span id="LC3">Third</span>`;
  const blobHash = 'foo-bar';

  const blameDataQueryHandlerSuccess = jest.fn().mockResolvedValue(BLAME_DATA_QUERY_RESPONSE_MOCK);
  const blameDataQueryHandlerError = jest.fn().mockRejectedValue(new Error('GraphQL error'));

  function createComponent({
    content = contentMock,
    showBlame = false,
    blamePath = '/blame/foo-bar',
    isBlameLinkHidden = false,
    isRawContent = false,
    propsData = {},
    blameQueryHandler = blameDataQueryHandlerSuccess,
    apolloProvider = createMockApollo([[blameDataQuery, blameQueryHandler]]),
  } = {}) {
    fakeApollo = apolloProvider;

    wrapper = shallowMount(SimpleViewer, {
      apolloProvider: fakeApollo,
      provide: {
        blobHash,
      },
      propsData: {
        content,
        type: 'text',
        fileName: 'test.js',
        isRawContent,
        isBlameLinkHidden,
        blamePath,
        blobPath: 'podfile',
        projectPath: 'test',
        currentRef: 'test',
        lineNumbers: 3,
        showBlame,
        ...propsData,
      },
    });
  }
  const findBlameComponents = () => wrapper.findAllComponents(Blame);
  const findBlameLinks = () => wrapper.findAll('.file-line-blame');

  it('does not fail if content is empty', () => {
    const spy = jest.spyOn(window.console, 'error');
    createComponent({ content: '' });
    expect(spy).not.toHaveBeenCalled();
  });

  describe('rendering', () => {
    beforeEach(() => {
      createComponent();
    });

    it('matches the snapshot', () => {
      expect(wrapper.element).toMatchSnapshot();
    });

    it('renders exactly three lines', () => {
      expect(wrapper.findAll('.file-line-num')).toHaveLength(3);
    });

    it('renders a blame link for each line with correct href attribute', () => {
      expect(findBlameLinks()).toHaveLength(3);
      expect(findBlameLinks().at(0).attributes('href')).toBe('/blame/foo-bar#L1');
    });

    it('does not render blame link when `isBlameLinkHidden` prop set to true', () => {
      createComponent({ isBlameLinkHidden: true });
      expect(findBlameLinks()).toHaveLength(0);
    });

    it('renders the content without transformations', () => {
      expect(wrapper.html()).toContain(contentMock);
    });

    it('does not render a Blame component when `showBlame: false`', async () => {
      await waitForPromises();
      expect(findBlameComponents()).toHaveLength(0);
    });

    describe('Blame component', () => {
      beforeEach(() => {
        jest.spyOn(urlUtility, 'getParameterByName').mockReturnValue('true');
        createComponent({ propsData: { showBlame: true } });
      });
      it('renders a Blame component with correct props', async () => {
        await waitForPromises();
        const blameInfo =
          BLAME_DATA_QUERY_RESPONSE_MOCK.data.project.repository.blobs.nodes[0].blame.groups;

        expect(findBlameComponents().at(0).exists()).toBe(true);
        expect(findBlameComponents().at(0).props()).toMatchObject({
          blameInfo,
          projectPath: 'test',
        });
      });

      it('calls the blame data query', async () => {
        await waitForPromises();
        expect(blameDataQueryHandlerSuccess).toHaveBeenCalledTimes(1);
        expect(blameDataQueryHandlerSuccess).toHaveBeenCalledWith(
          expect.objectContaining({
            filePath: 'podfile',
            fromLine: 1,
            fullPath: 'test',
            ref: 'test',
            toLine: MAX_BLAME_LINES,
            ignoreRevs: true,
          }),
        );
      });

      it('preloads blame data', async () => {
        jest.clearAllMocks();
        createComponent({ propsData: { showBlame: false, shouldPreloadBlame: true } });
        await waitForPromises();

        expect(blameDataQueryHandlerSuccess).toHaveBeenCalledWith(
          expect.objectContaining({
            filePath: 'podfile',
            fromLine: 1,
            fullPath: 'test',
            ref: 'test',
            toLine: MAX_BLAME_LINES,
          }),
        );
      });

      it('shows error alert when blame query fails', async () => {
        createAlert.mockClear();
        createComponent({
          propsData: { showBlame: true },
          blameQueryHandler: blameDataQueryHandlerError,
        });
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: 'Unable to load blame information. Please try again.',
          parent: expect.any(HTMLElement),
          dismissible: false,
          captureError: true,
          error: expect.any(Error),
        });
      });

      it('shows backend error message when GraphQL error has message', async () => {
        const backendErrorMessage = 'Error message from backend.';
        const graphQLError = {
          graphQLErrors: [{ message: backendErrorMessage }],
        };
        const blameDataQueryHandlerWithGraphQLError = jest.fn().mockRejectedValue(graphQLError);

        createAlert.mockClear();
        createComponent({
          propsData: { showBlame: true },
          blameQueryHandler: blameDataQueryHandlerWithGraphQLError,
        });
        await waitForPromises();

        expect(createAlert).toHaveBeenCalledWith({
          message: backendErrorMessage,
          parent: expect.any(HTMLElement),
          dismissible: false,
          captureError: true,
          error: graphQLError,
        });
      });
    });
  });

  describe('blame requests for a file longer than one range', () => {
    const lineNumbers = 250; // three ranges of MAX_BLAME_LINES
    let blameQueryHandler;
    let resolveAll;
    let resolveQuery;
    let rejectQuery;
    let gutterTop;
    let lineHeight;

    const scrollGutterTo = (top) => {
      gutterTop = top;
      document.dispatchEvent(new Event('scroll'));
      return waitForPromises();
    };

    const createWalkingComponent = (
      propsData,
      responseForRange = () => BLAME_DATA_QUERY_RESPONSE_MOCK,
    ) => {
      blameQueryHandler = jest.fn(({ fromLine }) => responseForRange(fromLine));
      let apolloProvider;
      ({ apolloProvider, resolveAll, resolveQuery, rejectQuery } = createControlledMockApollo([
        [blameDataQuery, blameQueryHandler],
      ]));
      createComponent({ propsData: { lineNumbers, ...propsData }, apolloProvider });
      return waitForPromises();
    };

    beforeEach(() => {
      // jsdom has no layout. With 1px lines in a 768px window, all 250 lines are in view.
      gutterTop = 0;
      lineHeight = 1;
      jest
        .spyOn(HTMLElement.prototype, 'getBoundingClientRect')
        .mockImplementation(function rect() {
          const isGutter = this.classList.contains('line-numbers');
          return { top: isGutter ? gutterTop : 0, height: isGutter ? lineHeight * lineNumbers : 0 };
        });
    });

    it('requests every range in view, one at a time, while blame is shown', async () => {
      await createWalkingComponent({ showBlame: true });

      expect(blameQueryHandler).toHaveBeenCalledTimes(1);

      await resolveAll();

      expect(blameQueryHandler).toHaveBeenCalledTimes(3);
      expect(blameQueryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ fromLine: 201, toLine: 300 }),
      );
    });

    it('preloads only the first range while blame is hidden', async () => {
      await createWalkingComponent({ shouldPreloadBlame: true });
      await resolveAll();

      expect(blameQueryHandler).toHaveBeenCalledTimes(1);
    });

    it('stops requesting once blame is turned off during a request', async () => {
      await createWalkingComponent({ shouldPreloadBlame: true, showBlame: true });
      await wrapper.setProps({ showBlame: false });
      await resolveAll();

      expect(blameQueryHandler).toHaveBeenCalledTimes(1);
    });

    it('keeps one walk when blame is toggled during a request', async () => {
      await createWalkingComponent({ shouldPreloadBlame: true, showBlame: true });
      await wrapper.setProps({ showBlame: false });
      await wrapper.setProps({ showBlame: true });
      await resolveQuery(blameDataQuery);

      expect(blameQueryHandler).toHaveBeenCalledTimes(2);
      expect(blameQueryHandler).toHaveBeenLastCalledWith(
        expect.objectContaining({ fromLine: 101, toLine: 200 }),
      );
    });

    it('stops requesting once the viewer is destroyed', async () => {
      const removeListener = jest.spyOn(document, 'removeEventListener');
      await createWalkingComponent({ showBlame: true });
      wrapper.destroy();

      expect(removeListener).toHaveBeenCalledWith('scroll', expect.any(Function), {
        capture: true,
      });

      await resolveAll();
      await scrollGutterTo(-200);

      expect(blameQueryHandler).toHaveBeenCalledTimes(1);
    });

    describe('when only part of the file is in view', () => {
      beforeEach(() => {
        lineHeight = 10; // lines 1-77 fill the 768px window
      });

      it('requests only the ranges in view', async () => {
        await createWalkingComponent({ showBlame: true });
        await resolveAll();

        expect(blameQueryHandler).toHaveBeenCalledTimes(1);
        expect(blameQueryHandler).toHaveBeenCalledWith(
          expect.objectContaining({ fromLine: 1, toLine: 100 }),
        );
      });

      it('requests the ranges that scroll into view', async () => {
        await createWalkingComponent({ showBlame: true });
        await resolveAll();

        expect(blameQueryHandler).toHaveBeenCalledTimes(1);

        await scrollGutterTo(-1500); // lines 151-227
        await resolveAll();

        expect(blameQueryHandler.mock.calls.map(([{ fromLine }]) => fromLine)).toEqual([
          1, 101, 201,
        ]);
      });

      it('does not request a range twice', async () => {
        await createWalkingComponent({ showBlame: true });
        await resolveAll();
        await scrollGutterTo(-1500);
        await resolveAll();
        blameQueryHandler.mockClear();

        await scrollGutterTo(0);

        expect(blameQueryHandler).not.toHaveBeenCalled();
      });

      it('starts from the lines in view', async () => {
        gutterTop = -1500;
        await createWalkingComponent({ showBlame: true });

        expect(blameQueryHandler).toHaveBeenCalledWith(
          expect.objectContaining({ fromLine: 101, toLine: 200 }),
        );
      });

      describe('when opened from a link to a line', () => {
        const requestedRanges = () =>
          blameQueryHandler.mock.calls.map(([{ fromLine }]) => fromLine);

        beforeEach(() => {
          // The smooth scroll to the line hasn't moved the gutter yet when the viewer mounts.
          window.location.hash = '#L200';
        });

        afterEach(() => {
          window.location.hash = '';
        });

        it("requests the linked line's range, not the top of the file", async () => {
          await createWalkingComponent({ showBlame: true });
          await resolveAll();

          expect(requestedRanges()).toEqual([101]);
        });

        it('keeps to the linked line when a scroll ends before the gutter moves', async () => {
          await createWalkingComponent({ showBlame: true });
          await scrollGutterTo(0);
          await resolveAll();

          expect(requestedRanges()).toEqual([101]);
        });

        it('requests the rest of the view once the scroll reaches the line', async () => {
          await createWalkingComponent({ showBlame: true });
          await resolveAll();
          await scrollGutterTo(-1611); // line 200 centered, lines 162-238
          await resolveAll();

          expect(requestedRanges()).toEqual([101, 201]);
        });

        it('follows the lines in view once a scroll ends somewhere else', async () => {
          await createWalkingComponent({ showBlame: true });
          await resolveAll();
          await scrollGutterTo(-200); // lines 21-97
          await resolveAll();

          expect(requestedRanges()).toEqual([101, 1]);
        });
      });

      it('does not request blame on scroll while blame is hidden', async () => {
        await createWalkingComponent({ shouldPreloadBlame: true });
        await resolveAll();
        await scrollGutterTo(-1500);

        expect(blameQueryHandler).toHaveBeenCalledTimes(1);
      });

      it('shows a group after a gap even when it has the same commit as the group before', async () => {
        const responseForRange = (fromLine) => {
          const response = JSON.parse(JSON.stringify(BLAME_DATA_QUERY_RESPONSE_MOCK));
          const [group] = response.data.project.repository.blobs.nodes[0].blame.groups;
          group.lineno = fromLine;
          group.span = MAX_BLAME_LINES;
          return response;
        };
        await createWalkingComponent({ showBlame: true }, responseForRange);
        await resolveAll();
        await scrollGutterTo(-2000); // lines 201-250
        await resolveAll();

        expect(
          findBlameComponents()
            .at(0)
            .props('blameInfo')
            .map(({ lineno }) => lineno),
        ).toEqual([1, 201]);
      });

      it('keeps blame groups in line order when an earlier range arrives later', async () => {
        const responseForRange = (fromLine) => {
          const response = JSON.parse(JSON.stringify(BLAME_DATA_QUERY_RESPONSE_MOCK));
          const [group] = response.data.project.repository.blobs.nodes[0].blame.groups;
          group.lineno = fromLine;
          group.commit.id = `gid://gitlab/CommitPresenter/${fromLine}`;
          group.commit.sha = `sha-${fromLine}`;
          return response;
        };
        gutterTop = -1500;
        await createWalkingComponent({ showBlame: true }, responseForRange);
        await resolveAll();
        await scrollGutterTo(0);
        await resolveAll();

        expect(
          findBlameComponents()
            .at(0)
            .props('blameInfo')
            .map(({ lineno }) => lineno),
        ).toEqual([1, 101, 201]);
      });
    });

    it('stops requesting after a failure until blame is turned on again', async () => {
      await createWalkingComponent({ showBlame: true });
      await rejectQuery(blameDataQuery, new Error('GraphQL error'));
      await scrollGutterTo(-100);

      expect(blameQueryHandler).toHaveBeenCalledTimes(1);

      await wrapper.setProps({ showBlame: false });
      await wrapper.setProps({ showBlame: true });
      await waitForPromises();

      expect(blameQueryHandler).toHaveBeenCalledTimes(2);
    });

    it('shows no alert when a request fails after the viewer is destroyed', async () => {
      createAlert.mockClear();
      await createWalkingComponent({ showBlame: true });
      wrapper.destroy();
      await rejectQuery(blameDataQuery, new Error('GraphQL error'));

      expect(createAlert).not.toHaveBeenCalled();
    });
  });

  describe('functionality', () => {
    const scrollIntoViewMock = jest.fn();
    HTMLElement.prototype.scrollIntoView = scrollIntoViewMock;

    beforeEach(() => {
      window.location.hash = '#LC2';
      createComponent();
    });

    afterEach(() => {
      window.location.hash = '';
    });

    it('scrolls to requested line when rendered', () => {
      const linetoBeHighlighted = wrapper.find('#LC2');
      expect(scrollIntoViewMock).toHaveBeenCalled();
      expect(wrapper.vm.highlightedLines).toContain(linetoBeHighlighted.element);
      expect(linetoBeHighlighted.classes()).toEqual(
        expect.arrayContaining([
          HIGHLIGHT_CLASS_NAME,
          HIGHLIGHT_TOP_CLASS_NAME,
          HIGHLIGHT_BOTTOM_CLASS_NAME,
        ]),
      );
    });

    it('highlights the line number gutter alongside the code line', () => {
      const gutter = wrapper.find('#L2').element.closest('.diff-line-num');
      expect(gutter.classList).toContain(HIGHLIGHT_CLASS_NAME);
    });

    it('switches highlighting when another line is selected', async () => {
      const currentlyHighlighted = wrapper.find('#LC2');
      const hash = '#LC3';
      const linetoBeHighlighted = wrapper.find(hash);

      expect(wrapper.vm.highlightedLines).toContain(currentlyHighlighted.element);

      wrapper.vm.scrollToLine(hash);

      await nextTick();
      expect(wrapper.vm.highlightedLines).toContain(linetoBeHighlighted.element);
      expect(currentlyHighlighted.classes()).not.toContain(HIGHLIGHT_CLASS_NAME);
      expect(linetoBeHighlighted.classes()).toContain(HIGHLIGHT_CLASS_NAME);
    });
  });
});
