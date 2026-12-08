import { GlLoadingIcon, GlBadge } from '@gitlab/ui';
import TimeAgoTooltip from '~/vue_shared/components/time_ago_tooltip.vue';
import NoteHeader from '~/wikis/wiki_notes/components/note_header.vue';
import wikiPageQuery from '~/wikis/graphql/wiki_page.query.graphql';
import { extendedWrapper, shallowMountExtended } from 'helpers/vue_test_utils_helper';
import { createMockClient } from 'helpers/mock_apollo_helper';
import { discussion, note, queryVariables, wikiPageQueryMockData } from '../mock_data';

describe('NoteHeader', () => {
  let wrapper;

  const author = {
    id: 'gid://gitlab/User/1',
    name: 'John Doe',
    username: 'johndoe',
    webPath: '/johndoe',
  };

  const createWrapper = (propsData = {}) =>
    shallowMountExtended(NoteHeader, {
      propsData,
    });

  const findAuthorNameLink = () => wrapper.findByTestId('wiki-note-author-name-link');
  const findAuthorUsernameLink = () => wrapper.findByTestId('wiki-note-author-username-link');
  const findTimestampLink = () => wrapper.findByTestId('wiki-note-timestamp-link');

  describe('renders correctly', () => {
    const shouldNotDisplayExternalParticipantText = () => {
      expect(wrapper.findByText('(external participant)').exists()).toBe(false);
    };

    describe('when author prop is not passed', () => {
      beforeEach(() => {
        wrapper = createWrapper();
      });

      it('should display "A deleted user" text', () => {
        expect(wrapper.findByText('A deleted user').exists()).toBe(true);
      });

      it('should not display author name', () => {
        expect(wrapper.findByTestId('wiki-note-author-name').exists()).toBe(false);
      });

      it('should not display author username', () => {
        expect(wrapper.findByTestId('wiki-note-author-name').exists()).toBe(false);
      });

      it('should not display external participant text', () => {
        shouldNotDisplayExternalParticipantText();
      });
    });

    describe('when author prop is passed', () => {
      beforeEach(() => {
        wrapper = createWrapper({ author });
      });

      it('should not display "A deleted user"', () => {
        expect(wrapper.findByText('A deleted user').exists()).toBe(false);
      });

      describe('email participant is set', () => {
        beforeEach(() => {
          wrapper = createWrapper({ author, emailParticipant: 'john@example.com' });
        });

        it('should not render author name link', () => {
          expect(findAuthorNameLink().exists()).toBe(false);
        });

        it('should render author name correctly', () => {
          const authorName = wrapper.findByTestId('wiki-note-author-name').text();
          expect(authorName).toBe('John Doe');
        });

        it('should not render author username', () => {
          expect(wrapper.findByTestId('wiki-note-username').exists()).toBe(false);
        });

        it('should display external participant text', () => {
          expect(wrapper.findByText('(external participant)').exists()).toBe(true);
        });
      });

      describe('email participant is not set', () => {
        it('should render author name in link', () => {
          const authorNameLink = findAuthorNameLink();
          const authorName = extendedWrapper(authorNameLink).findByTestId('wiki-note-author-name');

          expect(authorName.text()).toBe('John Doe');
        });

        it('links the author name to the author `webPath`', () => {
          expect(findAuthorNameLink().attributes('href')).toBe('/johndoe');
        });

        it('should render author username correctly', () => {
          const authorUsernameLink = findAuthorUsernameLink();
          const authorUsername = extendedWrapper(authorUsernameLink)
            .findByTestId('wiki-note-username')
            .text();
          expect(authorUsername).toBe('@johndoe');
        });

        it('links the author username to the author `webPath`', () => {
          expect(findAuthorUsernameLink().attributes('href')).toBe('/johndoe');
        });

        it('links the author with the `webPath` that `wikiPageQuery` returns', async () => {
          const client = createMockClient([
            [
              wikiPageQuery,
              jest.fn().mockResolvedValue({
                data: {
                  wikiPage: {
                    __typename: 'WikiPage',
                    ...wikiPageQueryMockData,
                    discussions: {
                      __typename: 'DiscussionConnection',
                      nodes: [
                        {
                          ...discussion,
                          replyId: discussion.id,
                          notes: {
                            nodes: [
                              {
                                ...note,
                                lastEditedBy: null,
                                author: { ...note.author, emails: { nodes: [] } },
                              },
                            ],
                          },
                        },
                      ],
                    },
                  },
                },
              }),
            ],
          ]);
          const { data } = await client.query({ query: wikiPageQuery, variables: queryVariables });
          const [{ author: queryAuthor }] = data.wikiPage.discussions.nodes[0].notes.nodes;

          wrapper = createWrapper({ author: queryAuthor });

          expect(findAuthorNameLink().attributes('href')).toBe('/root');
          expect(findAuthorUsernameLink().attributes('href')).toBe('/root');
        });

        it('should not display external participant text', () => {
          shouldNotDisplayExternalParticipantText();
        });
      });
    });
    describe('created at', () => {
      beforeEach(() => {
        wrapper = createWrapper();
      });

      it('should not render time ago tooltip when createdAt prop is not passed', () => {
        expect(wrapper.findComponent(TimeAgoTooltip).exists()).toBe(false);
      });

      it('should render time ago tooltip when createdAt prop is passed', () => {
        wrapper = createWrapper({ createdAt: '2021-01-01T00:00:00.000Z' });
        const toolTip = wrapper.findComponent(TimeAgoTooltip);

        expect(toolTip.exists()).toBe(true);
      });

      it('has an anchor href link', () => {
        wrapper = createWrapper({
          createdAt: '2017-08-02T10:51:58.559Z',
          noteId: '123',
        });

        expect(findTimestampLink().attributes('href')).toBe('#note_123');
      });
    });

    describe('internal note', () => {
      beforeEach(() => {
        wrapper = createWrapper();
      });

      it('should not render internal note badge when isInternalNote prop is not passed', () => {
        expect(wrapper.findComponent(GlBadge).exists()).toBe(false);
      });

      it('should render internal note badge correctly when isInternalNote prop is true', () => {
        wrapper = createWrapper({ isInternalNote: true });
        const glBadge = wrapper.findComponent(GlBadge);

        expect(glBadge.element.getAttribute('title')).toBe(
          'This internal note will always remain confidential',
        );
        expect(glBadge.text()).toBe('Internal note');
      });
    });

    describe('showSpinner', () => {
      beforeEach(() => {
        wrapper = createWrapper();
      });

      it('should not render loading icon when showSpinner prop is not passed', () => {
        expect(wrapper.findComponent(GlLoadingIcon).exists()).toBe(false);
      });

      it('should render loading icon when showSpinner prop is true', () => {
        wrapper = createWrapper({ showSpinner: true });
        const loadingIconLabel = wrapper.findComponent(GlLoadingIcon);
        expect(loadingIconLabel.exists()).toBe(true);
      });
    });
  });

  describe('when author username link is hovered', () => {
    const hoverUserNameLink = () => {
      findAuthorUsernameLink().trigger('mouseenter');
    };

    const leaveUserNameLink = () => {
      findAuthorUsernameLink().trigger('mouseleave');
    };

    beforeEach(() => {
      wrapper = createWrapper({ author });
    });

    it('should underline author Name link', async () => {
      await hoverUserNameLink();
      const { classList } = findAuthorNameLink().element;

      expect(classList.contains('text-underline')).toBe(true);
    });

    it('should remove underline from author name link when the cursor leaves the username link', async () => {
      await hoverUserNameLink();
      await leaveUserNameLink();

      const { classList } = findAuthorNameLink().element;
      expect(classList.contains('text-underline')).toBe(false);
    });
  });
});
