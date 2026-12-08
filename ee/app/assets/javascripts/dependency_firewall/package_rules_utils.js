import { SOURCE_RELATIONSHIP_DIRECT } from './constants';

export const sourcePath = (source) =>
  source?.project?.fullPath ?? source?.namespace?.fullPath ?? null;

export const isDefinedHere = (rule) => rule?.sourceRelationship === SOURCE_RELATIONSHIP_DIRECT;

/**
 * The API returns one row per rule; the Package rules tab lists one row per entry.
 * Only enabled policies are in effect, so disabled ones are left out.
 */
export const toPackageRules = (ruleActivity) =>
  (ruleActivity || [])
    .filter((rule) => rule.enabled && rule.packageVersionEntries?.length)
    .flatMap((rule) =>
      rule.packageVersionEntries.map((entry, index) => ({
        id: `${rule.id}:${index}`,
        name: entry.name,
        version: entry.version,
        reason: entry.reason,
        referenceLink: entry.referenceLink,
        policyName: rule.policyName,
        source: rule.source,
        sourceRelationship: rule.sourceRelationship,
      })),
    )
    .sort(
      (a, b) =>
        a.name.localeCompare(b.name) ||
        a.version.localeCompare(b.version, undefined, { numeric: true }),
    );
