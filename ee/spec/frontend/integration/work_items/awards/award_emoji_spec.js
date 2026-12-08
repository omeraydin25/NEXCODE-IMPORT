import Vue from 'vue';
import VueApollo from 'vue-apollo';
import { GlIntersectionObserver } from '@gitlab/ui';
import { initEmojiMock, clearEmojiMock } from 'helpers/emoji';
import WorkItemsRoot from '~/work_items/components/app.vue';
import { createRouter } from '~/work_items/router';
import { apolloProvider } from '~/graphql_shared/issuable_client';
import {
  findIssueToEdit,
  selectIssue,
  createPortalElement,
} from 'ee_jest/integration/work_items/test_helpers';
import { resetAwardState } from 'ee_jest/integration/work_items/handlers';
import { setQueryVariant, setUserSession } from 'ee_jest/integration/helpers/setup_utils';
import {
  namespaceWorkItemFeatures,
  workItemNotesByIidFeatures,
} from 'ee_jest/integration/work_items/fixture_variants';
import {
  assignRouter,
  fullMount,
  waitAndSetValue,
  waitForAssertion,
  waitForElement,
} from 'ee_jest/integration/helpers/test_helpers';

// The emoji picker renders its emoji only once a category emits
// gl-intersection-observer @appear, which never fires in jsdom. The picker search
// example swaps in an observer that reports every element as visible. Examples that
// select an emoji from the picker stay in the Capybara spec; this suite covers
// toggling existing/default reactions, picker search and the permission-driven
// states (archived, locked, logged out).

Vue.use(VueApollo);

const FULL_PATH = 'gitlab-org/gitlab';

// Emoji data seeded via initEmojiMock so the picker can render/search the
// reactions the migrated examples exercise (defaults + the fixture reactions).
const AWARD_EMOJI_DATA = [
  { n: 'thumbsup', e: '👍', u: '6.0', c: 'people', d: 'thumbs up' },
  { n: 'thumbsdown', e: '👎', u: '6.0', c: 'people', d: 'thumbs down' },
  { n: '100', e: '💯', u: '6.0', c: 'symbols', d: 'hundred points' },
  { n: 'grinning', e: '😀', u: '6.1', c: 'people', d: 'grinning face' },
  { n: 'laughing', e: '😆', u: '6.0', c: 'people', d: 'grinning squinting face' },
  { n: 'raised_hand', e: '✋', u: '6.0', c: 'people', d: 'raised hand' },
];

// The work item opens in the drawer, which renders into the contextual panel
// portal, so all reaction lookups are scoped to that portal.
const drawer = () => document.getElementById('contextual-panel-portal');

const bodyAwardsBlock = () =>
  [...(drawer()?.querySelectorAll('.awards') ?? [])].find(
    (el) => !el.closest('[data-testid="note-wrapper"]'),
  ) ?? null;

const findNoteWrapper = () => drawer()?.querySelector('[data-testid="note-wrapper"]') ?? null;

const noteAwardsBlock = () => findNoteWrapper()?.querySelector('.awards') ?? null;

const awardButtonIn = (container, name) =>
  container?.querySelector(`[data-testid="award-button"][data-emoji-name="${name}"]`) ?? null;

const findBodyAwardButton = (name) => awardButtonIn(bodyAwardsBlock(), name);
const findNoteAwardButton = (name) => awardButtonIn(noteAwardsBlock(), name);

const awardCount = (button) => Number(button?.querySelector('.js-counter')?.textContent ?? 0);

const findBodyAddReactionButton = () =>
  bodyAwardsBlock()?.querySelector('[data-testid="add-reaction-button"]') ?? null;

const findNoteAddReactionButton = () =>
  noteAwardsBlock()?.querySelector('[data-testid="add-reaction-button"]') ?? null;

const findEmojiSearchInput = () =>
  bodyAwardsBlock()?.querySelector('input[aria-label="Search for an emoji"]') ?? null;

const findPickerEmoji = (name) =>
  bodyAwardsBlock()?.querySelector(`[data-testid="emoji-button"][aria-label="${name}"]`) ?? null;

describe('Work item award emoji reactions', () => {
  const router = assignRouter(createRouter, { fullPath: FULL_PATH, routerPath: 'work_items' });

  // We mount the work item list and open the work item by clicking its card
  // (which opens the drawer), rather than pushing a route, to exercise the real
  // navigation path. Per-test states come from variants activated via their .set helpers.
  const mountWorkItemDrawer = async () => {
    fullMount(WorkItemsRoot, {
      router,
      propsData: { rootPageFullPath: FULL_PATH },
      apolloProvider,
      provide: {
        isGroup: false,
        fullPath: FULL_PATH,
        groupPath: 'gitlab-org',
        workItemType: 'Issue',
        isSignedIn: true,
        initialSort: 'created_desc',
        isServiceDeskSupported: false,
      },
    });

    await waitForElement(findIssueToEdit);
    await selectIssue();
  };

  let originalGon;

  beforeAll(() => {
    createPortalElement();
    originalGon = window.gon;
  });

  beforeEach(async () => {
    resetAwardState();
    window.gon = {
      ...window.gon,
      api_version: 'v4',
      current_user_fullname: 'Test User',
    };
    await initEmojiMock(AWARD_EMOJI_DATA);
    await apolloProvider.defaultClient.cache.reset();
  });

  afterEach(() => {
    clearEmojiMock();
    window.gon = originalGon;
  });

  describe('reactions on the work item body', () => {
    // The default fixture carries a 💯 reaction; waiting for its button signals the
    // query resolved before we interact (the optimistic cache update needs the query
    // cached first, otherwise it reads an empty cache and rolls back).
    setupBeforeEach(async () => {
      await mountWorkItemDrawer();
      await waitForElement(() => findBodyAwardButton('100'));
    });

    it('toggles the thumbsup reaction on and off', async () => {
      const thumbsup = () => findBodyAwardButton('thumbsup');
      expect(awardCount(thumbsup())).toBe(0);

      thumbsup().click();
      await waitForAssertion(() => expect(awardCount(thumbsup())).toBe(1));

      thumbsup().click();
      await waitForAssertion(() => expect(awardCount(thumbsup())).toBe(0));

      thumbsup().click();
      await waitForAssertion(() => expect(awardCount(thumbsup())).toBe(1));
    });
  });

  describe('searching the emoji picker', () => {
    let originalIntersectionObserver;

    // getObserver is memoized, so clear it for the swapped observer to be used.
    beforeEach(() => {
      originalIntersectionObserver = global.IntersectionObserver;
      global.IntersectionObserver = jest.fn((callback) => ({
        observe: (target) => callback([{ target, isIntersecting: true }]),
        unobserve: () => {},
        disconnect: () => {},
      }));
      GlIntersectionObserver.getObserver.cache.clear();
    });

    setupBeforeEach(async () => {
      await mountWorkItemDrawer();
      await waitForElement(() => findBodyAwardButton('100'));
      findBodyAddReactionButton().click();
      await waitForElement(findEmojiSearchInput);
    });

    afterEach(() => {
      global.IntersectionObserver = originalIntersectionObserver;
      GlIntersectionObserver.getObserver.cache.clear();
    });

    it('filters the picker to emoji matching the search term', async () => {
      await waitAndSetValue(findEmojiSearchInput, 'thumbs');
      await waitForAssertion(() => {
        expect(findPickerEmoji('thumbsup')).not.toBeNull();
        expect(findPickerEmoji('raised_hand')).toBeNull();
      });

      await waitAndSetValue(findEmojiSearchInput, 'hand');

      await waitForAssertion(() => {
        expect(findPickerEmoji('thumbsup')).toBeNull();
        expect(findPickerEmoji('raised_hand')).not.toBeNull();
      });
    });
  });

  describe('reactions on a note', () => {
    setupBeforeEach(async () => {
      await mountWorkItemDrawer();
      await waitForElement(() => findNoteAwardButton('grinning'));
    });

    it('shows an existing reaction on the note', () => {
      expect(awardCount(findNoteAwardButton('grinning'))).toBe(1);
    });

    it('adds the current user vote to an existing note reaction', async () => {
      findNoteAwardButton('grinning').click();

      await waitForAssertion(() => expect(awardCount(findNoteAwardButton('grinning'))).toBe(2));
    });
  });

  describe('when reactions are not permitted', () => {
    describe('in an archived project', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).archived();
        await mountWorkItemDrawer();
        await waitForElement(() => findBodyAwardButton('100'));
      });

      it('hides reaction controls and blocks toggling', async () => {
        await waitForAssertion(() => {
          expect(findBodyAddReactionButton()).toBe(null);
          expect(findNoteAddReactionButton()).toBe(null);
        });

        findBodyAwardButton('100').click();
        await waitForAssertion(() => expect(awardCount(findBodyAwardButton('100'))).toBe(1));
      });
    });

    describe('on a locked issue', () => {
      setupBeforeEach(async () => {
        setQueryVariant(namespaceWorkItemFeatures).locked();
        await mountWorkItemDrawer();
        await waitForElement(() => findBodyAwardButton('100'));
      });

      it('hides reaction controls and blocks toggling', async () => {
        await waitForAssertion(() => expect(findBodyAddReactionButton()).toBe(null));

        findBodyAwardButton('100').click();
        await waitForAssertion(() => expect(awardCount(findBodyAwardButton('100'))).toBe(1));
      });
    });

    describe('when the note award permission is denied', () => {
      // The work item is NOT archived and NOT locked; only the note's own
      // userPermissions.awardEmoji is false, so it is the sole cause of the
      // hidden note control.
      setupBeforeEach(async () => {
        setQueryVariant(workItemNotesByIidFeatures).noAwardPermission();
        await mountWorkItemDrawer();
        await waitForElement(() => findNoteAwardButton('grinning'));
      });

      it('shows the existing note reaction but blocks adding or toggling it', async () => {
        expect(awardCount(findNoteAwardButton('grinning'))).toBe(1);

        // The note cannot be reacted to, while the body still can — proving the
        // denied permission is scoped to the note, not a global page state.
        await waitForAssertion(() => {
          expect(findNoteAddReactionButton()).toBe(null);
          expect(findBodyAddReactionButton()).not.toBe(null);
        });

        findNoteAwardButton('grinning').click();
        await waitForAssertion(() => expect(awardCount(findNoteAwardButton('grinning'))).toBe(1));
      });
    });

    describe('for a logged-out user', () => {
      setupBeforeEach(async () => {
        setUserSession(false);
        await mountWorkItemDrawer();
        await waitForElement(() => findBodyAwardButton('100'));
      });

      it('hides the reaction control and disables the award button', async () => {
        await waitForAssertion(() => expect(findBodyAddReactionButton()).toBe(null));
        expect(findBodyAwardButton('100').classList).toContain('disabled');
      });
    });
  });
});
