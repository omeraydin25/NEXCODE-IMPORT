import {
  getFormattedIssue,
  getAddRelatedIssueRequestParams,
  normalizeGraphQLVulnerability,
  normalizeGraphQLLastStateTransition,
  formatIdentifierExternalIds,
  isSupportedIdentifier,
  getRefFromBlobPath,
} from 'ee/vulnerabilities/helpers';

describe('Vulnerabilities helpers', () => {
  describe('getFormattedIssue', () => {
    it.each([
      { iid: 135, web_url: 'some/url' },
      { iid: undefined, web_url: undefined },
    ])('returns formatted issue with expected properties for issue %s', (issue) => {
      const formattedIssue = getFormattedIssue(issue);

      expect(formattedIssue).toMatchObject({
        ...issue,
        reference: `#${issue.iid}`,
        path: issue.web_url,
      });
    });
  });

  describe('getAddRelatedIssueRequestParams', () => {
    const defaultPath = 'default/path';

    it.each`
      reference                                              | target_issue_iid                              | target_project_id
      ${'135'}                                               | ${'135'}                                      | ${defaultPath}
      ${'#246'}                                              | ${'246'}                                      | ${defaultPath}
      ${'https://localhost:3000/root/test/-/issues/357'}     | ${'357'}                                      | ${'root/test'}
      ${'https://localhost:3000/root/test/-/work_items/468'} | ${'468'}                                      | ${'root/test'}
      ${'/root/test/-/issues/357'}                           | ${'/root/test/-/issues/357'}                  | ${defaultPath}
      ${'invalidReference'}                                  | ${'invalidReference'}                         | ${defaultPath}
      ${'/?something/@#$%/@#$%/-/issues/1234'}               | ${'/?something/@#$%/@#$%/-/issues/1234'}      | ${defaultPath}
      ${'http://something/@#$%/@#$%/-/issues/1234'}          | ${'http://something/@#$%/@#$%/-/issues/1234'} | ${defaultPath}
    `(
      'gets correct request params for the reference "$reference"',
      ({ reference, target_issue_iid, target_project_id }) => {
        const params = getAddRelatedIssueRequestParams(reference, defaultPath);

        expect(params).toMatchObject({ target_issue_iid, target_project_id });
      },
    );
  });

  describe('normalizeGraphQLVulnerability', () => {
    it('returns null when vulnerability is null', () => {
      expect(normalizeGraphQLVulnerability(null)).toBe(null);
    });

    it('normalizes the GraphQL response when the vulnerability is not null', () => {
      expect(
        normalizeGraphQLVulnerability({
          confirmedBy: { id: 'gid://gitlab/User/16' },
          resolvedBy: { id: 'gid://gitlab/User/16' },
          dismissedBy: { id: 'gid://gitlab/User/16' },
          state: 'DISMISSED',
          id: 'gid://gitlab/Vulnerability/54',
        }),
      ).toEqual({
        confirmedById: 16,
        resolvedById: 16,
        dismissedById: 16,
        state: 'dismissed',
        id: 54,
      });
    });
  });

  describe('normalizeGraphQLLastStateTransition', () => {
    const vulnerability = {
      stateTransitions: [
        {
          author: { id: 'gid://gitlab/User/16' },
          comment: 'test',
          createdAt: '2023-03-07T09:20:31.852Z',
          fromState: 'detected',
          toState: 'confirmed',
          dismissalReason: null,
        },
      ],
    };

    const graphQLVulnerability = {
      stateTransitions: {
        nodes: [
          {
            dismissalReason: 'USED_IN_TESTS',
          },
        ],
      },
    };

    const normalizedLastStateTransition = {
      dismissalReason: 'used_in_tests',
    };

    it(`returns object with only normalized graphQLVulnerability last stateTransition when initial vulnerability doesn't have stateTransitions`, () => {
      expect(
        normalizeGraphQLLastStateTransition(graphQLVulnerability, { stateTransitions: [] }),
      ).toEqual({
        stateTransitions: [normalizedLastStateTransition],
      });
    });

    it('concatenates initial vulnerability stateTransitions with normalized graphQLVulnerability last stateTransition', () => {
      expect(normalizeGraphQLLastStateTransition(graphQLVulnerability, vulnerability)).toEqual({
        stateTransitions: [...vulnerability.stateTransitions, normalizedLastStateTransition],
      });
    });
  });

  describe('formatIdentifierExternalIds', () => {
    const identifiers = {
      externalType: 'external type',
      externalId: 'external id',
      name: 'name',
    };

    it('returns the correct format', () => {
      const { externalType, externalId, name } = identifiers;

      expect(formatIdentifierExternalIds(identifiers)).toEqual(
        `[${externalType}]-[${externalId}]-[${name}]`,
      );
    });
  });

  describe('isSupportedIdentifier', () => {
    it.each`
      type       | expected
      ${'cwe'}   | ${true}
      ${'CWE'}   | ${true}
      ${'owasp'} | ${true}
      ${'OWASP'} | ${false}
      ${'cve'}   | ${false}
      ${'CVE'}   | ${false}
    `('renders $expected for $type', ({ type, expected }) => {
      expect(isSupportedIdentifier(type)).toBe(expected);
    });
  });

  describe('getRefFromBlobPath', () => {
    const sha1 = 'cdeda7ae724a332e008d17245209d5edd9ba6499';
    const sha256 = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

    it.each([sha1, sha256])('should extract the Git SHA from a valid blob path', (sha) => {
      const path = `/group/project/-/blob/${sha}/src/file.js`;
      expect(getRefFromBlobPath(path)).toBe(sha);
    });

    it('should return an empty string for a path without a valid Git SHA', () => {
      const path = '/group/project/-/blob/master/src/file.js';
      expect(getRefFromBlobPath(path)).toBe('');
    });

    it.each([
      ['39-character', sha1.slice(0, -1)],
      ['41-character', `${sha1}a`],
      ['63-character', sha256.slice(0, -1)],
      ['65-character', `${sha256}a`],
    ])('should return an empty string for a %s hexadecimal string', (_, ref) => {
      const path = `/group/project/-/blob/${ref}/src/file.js`;
      expect(getRefFromBlobPath(path)).toBe('');
    });

    it('should return an empty string for a path without "blob/"', () => {
      const path = `/group/project/-/tree/${sha1}/src/file.js`;
      expect(getRefFromBlobPath(path)).toBe('');
    });

    it('should return an empty string for an empty path', () => {
      expect(getRefFromBlobPath('')).toBe('');
    });

    it('should return an empty string for a non-string input', () => {
      expect(getRefFromBlobPath(null)).toBe('');
      expect(getRefFromBlobPath(undefined)).toBe('');
      expect(getRefFromBlobPath(123)).toBe('');
      expect(getRefFromBlobPath({})).toBe('');
    });

    it.each([sha1, sha256])(
      "should extract the Git SHA even if it's not at the end of the path",
      (sha) => {
        const path = `/group/project/-/blob/${sha}/src/file.js?ref_type=heads`;
        expect(getRefFromBlobPath(path)).toBe(sha);
      },
    );

    it.each([sha1, sha256])(
      'should extract the Git SHA when it is the last segment of the path',
      (sha) => {
        expect(getRefFromBlobPath(`/group/project/-/blob/${sha}`)).toBe(sha);
      },
    );
  });
});
