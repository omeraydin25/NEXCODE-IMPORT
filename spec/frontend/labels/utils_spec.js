import { filterLabelsByTitle, foldAccents, splitAtFoldedMatch } from '~/labels/utils';

const toLabels = (titles) => titles.map((title) => ({ title }));
const titlesFor = (titles, query) =>
  filterLabelsByTitle(toLabels(titles), query).map((l) => l.title);

describe('filterLabelsByTitle', () => {
  it.each`
    query           | titles                                                        | expected
    ${'ux'}         | ${['UX debt', 'ux::research', 'UX']}                          | ${['UX', 'ux::research', 'UX debt']}
    ${'enterprise'} | ${['enterprise readiness', 'Enterprise']}                     | ${['Enterprise', 'enterprise readiness']}
    ${'toast'}      | ${['S_TOAST_1', 'S_TOAST_2', 'Toast']}                        | ${['Toast', 'S_TOAST_1', 'S_TOAST_2']}
    ${'Customer'}   | ${['Customer Success::Impact Check', 'customer', 'Customer']} | ${['Customer', 'customer', 'Customer Success::Impact Check']}
    ${'ux '}        | ${['ux::research', 'UX']}                                     | ${['UX', 'ux::research']}
  `(
    'ranks exact title matches for "$query" first, ignoring case',
    ({ query, titles, expected }) => {
      expect(titlesFor(titles, query)).toEqual(expected);
    },
  );

  it('keeps the fuzzy ranking when nothing matches exactly', () => {
    expect(titlesFor(['ux::research', 'UX debt', 'Frontend'], 'ux')).toEqual([
      'ux::research',
      'UX debt',
    ]);
  });

  it('drops labels that do not match', () => {
    expect(titlesFor(['Backend', 'Frontend'], 'docs')).toEqual([]);
  });

  it.each`
    query    | titles                        | expected
    ${'eco'} | ${['Économie', 'Éco', 'Eco']} | ${['Eco', 'Éco', 'Économie']}
    ${'éco'} | ${['Eco', 'Éco']}             | ${['Éco', 'Eco']}
  `(
    'matches "$query" ignoring accents, with the same accents first',
    ({ query, titles, expected }) => {
      expect(titlesFor(titles, query)).toEqual(expected);
    },
  );

  it.each`
    query   | titles
    ${'か'} | ${['が']}
    ${'и'}  | ${['й']}
    ${'е'}  | ${['ё']}
    ${'하'} | ${['한글']}
  `(
    'does not match $titles for "$query", as only Latin accents are ignored',
    ({ query, titles }) => {
      expect(titlesFor(titles, query)).toEqual([]);
    },
  );
});

describe('foldAccents', () => {
  it.each`
    text                      | expected
    ${'Éco'}                  | ${'Eco'}
    ${'Ação São'}             | ${'Acao Sao'}
    ${'señal'}                | ${'senal'}
    ${'Tiếng Việt'}           | ${'Tieng Viet'}
    ${'Éco'.normalize('NFD')} | ${'Eco'}
  `('folds "$text" to "$expected"', ({ text, expected }) => {
    expect(foldAccents(text)).toBe(expected);
  });

  it.each(['बिक्री', 'が', 'й', 'ё', '한글', 'Ελλάδα'])('leaves "%s" as it is', (text) => {
    expect(foldAccents(text)).toBe(text);
  });
});

describe('splitAtFoldedMatch', () => {
  it.each`
    text                      | query         | expected
    ${'Éco'}                  | ${'eco'}      | ${['', 'Éco', '']}
    ${'Aeco'}                 | ${'éco'}      | ${['A', 'eco', '']}
    ${'Équipe produit'}       | ${'EQUIPE P'} | ${['', 'Équipe p', 'roduit']}
    ${'R&D Équipe'}           | ${'equipe'}   | ${['R&D ', 'Équipe', '']}
    ${'Éco'.normalize('NFD')} | ${'eco'}      | ${['', 'Éco'.normalize('NFD'), '']}
  `('splits "$text" around "$query"', ({ text, query, expected }) => {
    expect(splitAtFoldedMatch(text, query)).toEqual(expected);
  });

  it.each`
    text      | query
    ${'한글'} | ${'하'}
    ${'が'}   | ${'か'}
    ${'Eco'}  | ${'docs'}
    ${'Eco'}  | ${''}
  `('returns null for "$text" and "$query"', ({ text, query }) => {
    expect(splitAtFoldedMatch(text, query)).toBeNull();
  });
});
