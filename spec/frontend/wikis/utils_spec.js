import {
  draftMatchesPage,
  flattenHeadings,
  getUpstreamTitle,
  sidebarEntriesToTree,
  withBackUrl,
} from '~/wikis/utils';
import setWindowLocation from 'helpers/set_window_location_helper';

describe('sidebarEntriesToTree', () => {
  it('marks folders that only exist as a path as having no page', () => {
    const entries = [
      { slug: 'foo/bar', path: '/foo/bar', title: 'Bar' },
      { slug: 'baz', path: '/baz', title: 'Baz' },
    ];

    expect(sidebarEntriesToTree(entries)).toMatchObject([
      { slug: 'baz', hasPage: true },
      { slug: 'foo', hasPage: false, children: [{ slug: 'foo/bar', hasPage: true }] },
    ]);
  });

  it.each([
    ['AI/セットアップ', '/wikis/AI/%E3%82%BB%E3%83%83%E3%83%88%E3%82%A2%E3%83%83%E3%83%97'],
    ['AI/Q&A-セットアップ', '/wikis/AI/Q&A-%E3%82%BB%E3%83%83%E3%83%88%E3%82%A2%E3%83%83%E3%83%97'],
  ])('builds encoded folder paths when the first page slug is %s', (slug, path) => {
    const entries = [
      { slug, path, title: slug },
      {
        slug: 'Docs/ガイド/Page',
        path: '/wikis/Docs/%E3%82%AC%E3%82%A4%E3%83%89/Page',
        title: 'Page',
      },
    ];

    expect(sidebarEntriesToTree(entries)).toMatchObject([
      { slug: 'AI', path: '/wikis/AI' },
      {
        slug: 'Docs',
        path: '/wikis/Docs',
        hasPage: false,
        children: [{ slug: 'Docs/ガイド', path: '/wikis/Docs/%E3%82%AC%E3%82%A4%E3%83%89' }],
      },
    ]);
  });

  it('checks for pages in all entries when given a filtered list', () => {
    const allEntries = [
      { slug: 'foo', path: '/foo', title: 'Foo' },
      { slug: 'foo/bar', path: '/foo/bar', title: 'Bar' },
    ];

    expect(sidebarEntriesToTree([allEntries[1]], { allEntries })).toMatchObject([
      { slug: 'foo', hasPage: true, children: [{ slug: 'foo/bar', hasPage: true }] },
    ]);
  });

  it('returns an empty array if entries are empty', () => {
    expect(sidebarEntriesToTree([])).toEqual([]);
  });

  it('keeps the given order when sort is false', () => {
    const entries = [
      { slug: 'page-10', path: '/page-10', title: 'page 10' },
      { slug: 'page-2', path: '/page-2', title: 'page 2' },
    ];

    expect(sidebarEntriesToTree(entries, { sort: false }).map(({ slug }) => slug)).toEqual([
      'page-10',
      'page-2',
    ]);
  });

  it('sorts in descending order when descending is true', () => {
    const entries = [
      { slug: 'page-2', path: '/page-2', title: 'page 2' },
      { slug: 'page-10', path: '/page-10', title: 'page 10' },
      { slug: 'page-10/sub', path: '/page-10/sub', title: 'sub' },
      { slug: 'page-1', path: '/page-1', title: 'page 1' },
    ];

    expect(sidebarEntriesToTree(entries, { descending: true })).toMatchObject([
      { slug: 'page-10', children: [{ slug: 'page-10/sub' }] },
      { slug: 'page-2', children: [] },
      { slug: 'page-1', children: [] },
    ]);
  });

  it.each`
    descending | expected
    ${false}   | ${['docs', 'docs-old', 'folder', 'folder-old']}
    ${true}    | ${['folder-old', 'folder', 'docs-old', 'docs']}
  `(
    'compares siblings by slug segment when descending is $descending',
    ({ descending, expected }) => {
      const entries = [
        { slug: 'docs-old', path: '/docs-old', title: 'docs old' },
        { slug: 'docs/x', path: '/docs/x', title: 'x' },
        { slug: 'docs', path: '/docs', title: 'docs' },
        { slug: 'folder/z', path: '/folder/z', title: 'z' },
        { slug: 'folder-old', path: '/folder-old', title: 'folder old' },
      ];

      expect(sidebarEntriesToTree(entries, { descending }).map(({ slug }) => slug)).toEqual(
        expected,
      );
    },
  );

  it('builds paths of directories without a page with getPath', () => {
    const entries = [{ slug: 'ñandú/setup', path: '/wikis/%C3%B1and%C3%BA/setup', title: 'setup' }];
    const getPath = (slug) => `/wikis/${encodeURIComponent(slug)}`;

    expect(sidebarEntriesToTree(entries, { getPath })[0]).toMatchObject({
      slug: 'ñandú',
      path: '/wikis/%C3%B1and%C3%BA',
    });
  });

  it('returns a tree structure from sidebar entries', () => {
    const entries = [
      { slug: 'foo/bak', path: '/foo/bak', title: 'Bak' },
      { slug: 'foo', path: '/foo', title: 'Foo' },
      { slug: 'foo/bar', path: '/foo/bar', title: 'Bar' },
      { slug: 'foo/baz', path: '/foo/baz', title: 'Baz' },
      { slug: 'bar', path: '/bar', title: 'Bar' },
      { slug: 'bar/foo/baz', path: '/bar/foo/baz', title: 'Baz' },
      { slug: 'foo-bar-baz/baz', path: '/foo-bar-baz/baz', title: 'Baz' },
      { slug: 'foo/bat', path: '/foo/bat', title: 'Bat' },
      { slug: 'a/b/c/d/e/f/g', path: '/a/b/c/d/e/f/g', title: 'G' },
    ];

    expect(sidebarEntriesToTree(entries)).toMatchObject([
      {
        slug: 'a',
        path: '/a',
        title: 'a',
        children: [
          {
            slug: 'a/b',
            path: '/a/b',
            title: 'b',
            children: [
              {
                slug: 'a/b/c',
                path: '/a/b/c',
                title: 'c',
                children: [
                  {
                    slug: 'a/b/c/d',
                    path: '/a/b/c/d',
                    title: 'd',
                    children: [
                      {
                        slug: 'a/b/c/d/e',
                        path: '/a/b/c/d/e',
                        title: 'e',
                        children: [
                          {
                            slug: 'a/b/c/d/e/f',
                            path: '/a/b/c/d/e/f',
                            title: 'f',
                            children: [
                              { slug: 'a/b/c/d/e/f/g', path: '/a/b/c/d/e/f/g', title: 'G' },
                            ],
                          },
                        ],
                      },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
      {
        slug: 'bar',
        path: '/bar',
        title: 'Bar',
        children: [
          {
            slug: 'bar/foo',
            path: '/bar/foo',
            title: 'foo',
            children: [{ slug: 'bar/foo/baz', path: '/bar/foo/baz', title: 'Baz' }],
          },
        ],
      },
      {
        slug: 'foo',
        path: '/foo',
        title: 'Foo',
        children: [
          { slug: 'foo/bak', path: '/foo/bak', title: 'Bak' },
          { slug: 'foo/bar', path: '/foo/bar', title: 'Bar' },
          { slug: 'foo/bat', path: '/foo/bat', title: 'Bat' },
          { slug: 'foo/baz', path: '/foo/baz', title: 'Baz' },
        ],
      },
      {
        slug: 'foo-bar-baz',
        path: '/foo-bar-baz',
        title: 'foo bar baz',
        children: [{ slug: 'foo-bar-baz/baz', path: '/foo-bar-baz/baz', title: 'Baz' }],
      },
    ]);
  });

  it('works properly even if the slugs contain special characters and emojis', () => {
    const entries = [
      { path: '/00-START-HERE-:-)', slug: '00-START-HERE-:-)', title: '00 START HERE : )' },
      {
        path: '/Page-that-should-break-the-sidebar-)',
        slug: 'Page-that-should-break-the-sidebar-)',
        title: 'Page that should break the sidebar )',
      },
      {
        path: '/What-about-this-/-new-subpage',
        slug: 'What-about-this-/-new-subpage',
        title: 'these subpages seems working just fine',
      },
      {
        path: '/What-about-utf-%F0%9F%A4%AC',
        slug: 'What-about-utf-🤬',
        title: 'What about utf 🤬',
      },
      { path: '/home', slug: 'home', title: 'Home' },
      { path: '/-not-trimmed-', slug: '-not-trimmed-', title: ' Not trimmed ' },
    ];

    expect(sidebarEntriesToTree(entries)).toMatchObject([
      { path: '/-not-trimmed-', slug: '-not-trimmed-', title: ' Not trimmed ' },
      { slug: '00-START-HERE-:-)', path: '/00-START-HERE-:-)', title: '00 START HERE : )' },
      { slug: 'home', path: '/home', title: 'Home' },
      {
        slug: 'Page-that-should-break-the-sidebar-)',
        path: '/Page-that-should-break-the-sidebar-)',
        title: 'Page that should break the sidebar )',
      },
      {
        slug: 'What-about-this-',
        path: '/What-about-this-',
        title: 'What about this ',
        children: [
          {
            slug: 'What-about-this-/-new-subpage',
            path: '/What-about-this-/-new-subpage',
            title: 'these subpages seems working just fine',
          },
        ],
      },
      {
        slug: 'What-about-utf-🤬',
        path: '/What-about-utf-%F0%9F%A4%AC',
        title: 'What about utf 🤬',
      },
    ]);
  });
});

describe('draftMatchesPage', () => {
  const path = '/project/path/-/wikis/home';
  const pageInfo = {
    title: 'My page',
    content: 'First line\r\n\r\nSecond line\r\n',
    format: 'markdown',
  };

  const seedDraft = ({ title = 'My page', content, format = 'markdown' }) => {
    localStorage.setItem(`autosave/${path}/title`, title);
    localStorage.setItem(`autosave/${path}/content`, content);
    localStorage.setItem(`autosave/${path}/format`, format);
  };

  afterEach(() => {
    localStorage.clear();
  });

  it('matches when there are no drafts', () => {
    expect(draftMatchesPage(path, pageInfo)).toBe(true);
  });

  it('matches an LF draft against a CRLF page with the same content', () => {
    seedDraft({ content: 'First line\n\nSecond line\n' });

    expect(draftMatchesPage(path, pageInfo)).toBe(true);
  });

  it('matches a draft that differs only in leading or trailing whitespace', () => {
    seedDraft({ title: ' My page ', content: '\nFirst line\n\nSecond line' });

    expect(draftMatchesPage(path, pageInfo)).toBe(true);
  });

  it('does not match a draft with different content', () => {
    seedDraft({ content: 'First line\n\nChanged second line\n' });

    expect(draftMatchesPage(path, pageInfo)).toBe(false);
  });

  it('does not match a draft with a different title', () => {
    seedDraft({ title: 'Other title', content: 'First line\n\nSecond line\n' });

    expect(draftMatchesPage(path, pageInfo)).toBe(false);
  });

  it('compares the title with the front matter title when there is one', () => {
    seedDraft({ title: 'Their title', content: 'First line\n\nSecond line\n' });

    expect(draftMatchesPage(path, { ...pageInfo, frontMatter: { title: 'Their title' } })).toBe(
      true,
    );
  });
});

describe('getUpstreamTitle', () => {
  const pageInfo = { title: ' page-slug ' };

  it.each`
    title               | expected
    ${' Their title '}  | ${'Their title'}
    ${42}               | ${'42'}
    ${true}             | ${'page-slug'}
    ${['one', 'two']}   | ${'page-slug'}
    ${{ key: 'value' }} | ${'page-slug'}
    ${null}             | ${'page-slug'}
    ${'  '}             | ${'page-slug'}
  `('returns $expected when the front matter title is $title', ({ title, expected }) => {
    expect(getUpstreamTitle(pageInfo, { title })).toBe(expected);
  });

  it('falls back to the page title without front matter', () => {
    expect(getUpstreamTitle(pageInfo)).toBe('page-slug');
  });
});

describe('withBackUrl', () => {
  beforeEach(() => {
    setWindowLocation('http://test.host/project/-/wikis/pages?page=2');
  });

  it('adds the current location as back_url', () => {
    expect(withBackUrl('/project/-/wikis/new')).toBe(
      `/project/-/wikis/new?back_url=${encodeURIComponent(window.location.href)}`,
    );
  });

  it('keeps existing query params', () => {
    expect(withBackUrl('/project/-/wikis/foo?view=create')).toBe(
      `/project/-/wikis/foo?view=create&back_url=${encodeURIComponent(window.location.href)}`,
    );
  });

  it('returns a missing url as is', () => {
    expect(withBackUrl(null)).toBeNull();
  });
});

describe('flattenHeadings', () => {
  const heading = (text, subHeadings = []) => ({
    text,
    href: `#${text.toLowerCase()}`,
    subHeadings,
  });

  it('lists nested headings in document order with their depth', () => {
    expect(flattenHeadings([heading('Intro', [heading('Setup')]), heading('Usage')])).toEqual([
      { id: 'intro', text: 'Intro', href: '#intro', depth: 0 },
      { id: 'setup', text: 'Setup', href: '#setup', depth: 1 },
      { id: 'usage', text: 'Usage', href: '#usage', depth: 0 },
    ]);
  });

  it('leaves out placeholders for skipped heading levels and keeps the depth of their sub-headings', () => {
    const placeholder = { text: '', href: '#', subHeadings: [heading('Details')] };

    expect(flattenHeadings([placeholder])).toEqual([
      { id: 'details', text: 'Details', href: '#details', depth: 1 },
    ]);
  });

  it('handles headings without sub-headings', () => {
    expect(flattenHeadings([{ text: 'Only', href: '#only' }])).toEqual([
      { id: 'only', text: 'Only', href: '#only', depth: 0 },
    ]);
  });
});
