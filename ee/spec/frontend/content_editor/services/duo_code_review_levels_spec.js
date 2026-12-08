import {
  findDuoCodeReviewLevelQuery,
  getDuoCodeReviewLevels,
  isDuoCodeReviewLevelEnabled,
} from 'ee/content_editor/services/duo_code_review_levels';

describe('ee/content_editor/services/duo_code_review_levels', () => {
  describe('getDuoCodeReviewLevels', () => {
    describe('when duo_code_review_standard_flow is enabled', () => {
      beforeEach(() => {
        window.gon = { features: { duoCodeReviewStandardFlow: true } };
      });

      it.each(['/request_review', '/assign_reviewer', '/reviewer'])(
        'returns Lite and Standard after %s',
        (command) => {
          expect(getDuoCodeReviewLevels(command).map(({ name }) => name)).toEqual([
            'lite',
            'standard',
          ]);
        },
      );

      it.each(['/assign', '/unassign_reviewer', undefined])(
        'returns nothing after %s',
        (command) => {
          expect(getDuoCodeReviewLevels(command)).toEqual([]);
        },
      );
    });

    describe('when duo_code_review_standard_flow is disabled', () => {
      beforeEach(() => {
        window.gon = { features: { duoCodeReviewStandardFlow: false } };
      });

      it('returns nothing after /request_review', () => {
        expect(getDuoCodeReviewLevels('/request_review')).toEqual([]);
      });
    });
  });

  describe('isDuoCodeReviewLevelEnabled', () => {
    it.each([true, false])('follows the flag when it is %s', (enabled) => {
      window.gon = { features: { duoCodeReviewStandardFlow: enabled } };

      expect(isDuoCodeReviewLevelEnabled()).toBe(enabled);
    });
  });

  describe('findDuoCodeReviewLevelQuery', () => {
    describe('when duo_code_review_standard_flow is enabled', () => {
      beforeEach(() => {
        window.gon = { features: { duoCodeReviewStandardFlow: true } };
      });

      it.each`
        line                                       | query
        ${'/request_review @GitLabDuo -'}          | ${''}
        ${'/assign_reviewer @gitlabduo -de'}       | ${'de'}
        ${'/reviewer @alice @GitLabDuo -standard'} | ${'standard'}
      `('returns "$query" for "$line"', ({ line, query }) => {
        expect(findDuoCodeReviewLevelQuery(line)).toBe(query);
      });

      it.each([
        '/request_review @alice -',
        '/request_review @GitLabDuoBot -',
        '/assign @GitLabDuo -',
        '- a list item',
        'Some text -',
      ])('returns null for "%s"', (line) => {
        expect(findDuoCodeReviewLevelQuery(line)).toBeNull();
      });
    });

    describe('when duo_code_review_standard_flow is disabled', () => {
      it('returns null', () => {
        window.gon = { features: { duoCodeReviewStandardFlow: false } };

        expect(findDuoCodeReviewLevelQuery('/request_review @GitLabDuo -')).toBeNull();
      });
    });
  });
});
