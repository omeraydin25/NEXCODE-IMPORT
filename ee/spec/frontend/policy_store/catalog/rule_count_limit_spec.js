import fs from 'fs';
import path from 'path';
import { MAX_POLICY_RULES } from 'ee/policy_store/catalog/validation';

const POLICY_REPOSITORY = path.join(
  __dirname,
  '../../../../../gems/gitlab-policy-store/lib/gitlab/policy_store/ports/policy_repository.rb',
);

describe('MAX_POLICY_RULES', () => {
  it('matches the rule limit the store enforces', () => {
    const source = fs.readFileSync(POLICY_REPOSITORY, 'utf8');
    const limits = source.match(/\bENTRY_COUNT_LIMITS = \{(.*?)\}\.freeze/s)?.[1];
    const rules = limits?.match(/\brules: (\d+)/)?.[1];

    expect(Number(rules)).toBe(MAX_POLICY_RULES);
  });
});
