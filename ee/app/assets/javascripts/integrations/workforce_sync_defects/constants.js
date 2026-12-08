import { s__ } from '~/locale';

export const PAGE_SIZE = 20;

export const SUBJECT_KIND_MEMBERSHIP = 'MEMBERSHIP';

export const SUBJECT_KIND_LABELS = {
  PERSON: s__('WorkforceSyncDefects|Person'),
  WORKFORCE_UNIT: s__('WorkforceSyncDefects|Workforce unit'),
  MEMBERSHIP: s__('WorkforceSyncDefects|Membership'),
};

export const SUBJECT_KIND_ALL = 'ALL';

export const SUBJECT_KIND_FILTER_ITEMS = [
  { value: SUBJECT_KIND_ALL, text: s__('WorkforceSyncDefects|All types') },
  { value: 'PERSON', text: s__('WorkforceSyncDefects|People') },
  { value: 'WORKFORCE_UNIT', text: s__('WorkforceSyncDefects|Workforce units') },
  { value: 'MEMBERSHIP', text: s__('WorkforceSyncDefects|Memberships') },
];

export const REASON_LABELS = {
  MISSING_IDENTIFIER: s__('WorkforceSyncDefects|No ID'),
  DUPLICATE_IDENTIFIER: s__('WorkforceSyncDefects|Duplicate ID'),
  DUPLICATE_EMAIL: s__('WorkforceSyncDefects|Duplicate email'),
  MISSING_NAME: s__('WorkforceSyncDefects|No name'),
  VALUE_TOO_LONG: s__('WorkforceSyncDefects|Value too long'),
  PARENT_NOT_FOUND: s__('WorkforceSyncDefects|Parent unit not found'),
  PARENT_CYCLE: s__('WorkforceSyncDefects|Unit is its own ancestor'),
  MANAGER_NOT_FOUND: s__('WorkforceSyncDefects|Manager not found'),
  MISSING_UNIT: s__('WorkforceSyncDefects|No unit'),
  UNIT_NOT_FOUND: s__('WorkforceSyncDefects|Unit not found'),
};
