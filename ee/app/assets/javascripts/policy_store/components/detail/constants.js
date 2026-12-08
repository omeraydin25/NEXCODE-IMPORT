import { s__ } from '~/locale';
import { ENFORCEMENT_AUDIT, ENFORCEMENT_ENFORCE, ENFORCEMENT_WARN } from '../editor/constants';

// Moving to Audit is always a demotion, so only it carries the note that nothing
// already corrected is undone; Warn's body already says it.
export const MODE_CONFIRMATION = {
  [ENFORCEMENT_ENFORCE]: {
    title: s__('PolicyStore|Switch this policy to Enforce?'),
    body: s__(
      'PolicyStore|Changes that break this policy will be refused, and settings changed elsewhere are put back on the next check.',
    ),
    primaryText: s__('PolicyStore|Switch to Enforce'),
  },
  [ENFORCEMENT_WARN]: {
    title: s__('PolicyStore|Switch this policy to Warn?'),
    body: s__(
      'PolicyStore|People see a warning when they break this policy. Nothing is blocked or changed, and nothing already corrected is undone.',
    ),
    primaryText: s__('PolicyStore|Switch to Warn'),
  },
  [ENFORCEMENT_AUDIT]: {
    title: s__('PolicyStore|Switch this policy to Audit?'),
    body: s__(
      'PolicyStore|Matches are recorded only. Nothing is blocked, changed, or shown to anyone.',
    ),
    demotionNote: s__('PolicyStore|Nothing already corrected is undone.'),
    primaryText: s__('PolicyStore|Switch to Audit'),
  },
};
