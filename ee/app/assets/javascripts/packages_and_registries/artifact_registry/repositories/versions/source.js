import { truncateSha } from '@gitlab/frontend-utils';
import { commitPath } from 'ee/packages_and_registries/artifact_registry/utils';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';

// Branch and tag refs arrive as short names. Merge request and workload refs arrive as full
// `refs/...` names, which mean nothing to a reader, so they do not show.
const shownRef = (refName) => (refName && !refName.startsWith('refs/') ? refName : null);

export const sourceOf = ({ gitCommitSha, project, createdBy, job }) => {
  const ref = shownRef(job?.refName);
  const jobId = job?.id ? getIdFromGraphQLId(job.id) : null;
  const linkedCommitPath = commitPath({ project, gitCommitSha });

  return {
    ref,
    refPath: ref && linkedCommitPath ? job.refPath : null,
    sha: gitCommitSha ? truncateSha(gitCommitSha) : null,
    commitPath: linkedCommitPath,
    project,
    job: jobId && job.webPath ? { id: jobId, webPath: job.webPath } : null,
    publisher: createdBy,
  };
};

export const hasSource = (record) => {
  const { sha, project, job, publisher } = sourceOf(record);

  return Boolean(sha || project || job || publisher);
};
