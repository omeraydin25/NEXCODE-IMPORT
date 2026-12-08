import { generateEntries } from '../../../config/webpack.helpers';

describe('generateEntries', () => {
  const entryName = 'pages.admin.jobs.index';

  const generate = () => generateEntries().entries;

  it('leaves main out of page entries, because main is an entry of its own', () => {
    expect(generate()[entryName]).not.toContain('./main');
  });

  it('adds no query and no sibling entry', () => {
    const entries = generate();

    expect(entries[entryName]).not.toContainEqual(expect.stringContaining('?'));
    expect(entries).not.toHaveProperty(`${entryName}.vue3`);
  });
});
