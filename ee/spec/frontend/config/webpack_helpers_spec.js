import { generateEntries } from '../../../../config/webpack.helpers';

describe('generateEntries - EE Admin Data Management', () => {
  it('keeps the list app out of the record page bundle', () => {
    const { entries } = generateEntries();

    expect(entries).not.toHaveProperty(['pages.admin.data_management']);
    expect(entries['pages.admin.data_management.index']).toContainEqual(
      expect.stringContaining('ee/pages/admin/data_management/index/index.js'),
    );
    expect(entries['pages.admin.data_management.show']).toContainEqual(
      expect.stringContaining('ee/pages/admin/data_management/show/index.js'),
    );
    expect(entries['pages.admin.data_management.show']).not.toContainEqual(
      expect.stringContaining('ee/pages/admin/data_management/index/index.js'),
    );
  });
});
