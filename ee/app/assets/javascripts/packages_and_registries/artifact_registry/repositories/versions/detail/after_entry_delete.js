import { fetchPolicies } from '~/lib/graphql';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import { ARTIFACT_VERSIONS_ROUTE_NAME, REPOSITORY_DETAIL_ROUTE_NAME } from '../../../constants';
import getArtifactQuery from '../../../graphql/queries/get_artifact.query.graphql';
import { artifactRemovedMessage, isContainerFormat } from '../../../utils';

export async function navigateAfterEntryDelete({ apollo, router, toast, variables, format }) {
  const { name, artifactId } = variables;
  const { path } = router.currentRoute;
  const repositoryRoute = { name: REPOSITORY_DETAIL_ROUTE_NAME, params: { id: name } };
  let artifact;

  try {
    const { data } = await apollo.query({
      query: getArtifactQuery,
      variables,
      fetchPolicy: fetchPolicies.NETWORK_ONLY,
    });
    const repository = data.organization?.artifactRegistryRepository;
    artifact = isContainerFormat(format) ? repository?.image : repository?.package;
  } catch (error) {
    Sentry.captureException(error);
  }

  if (router.currentRoute.path !== path) return;

  const destination = artifact
    ? { name: ARTIFACT_VERSIONS_ROUTE_NAME, params: { id: name, artifactId } }
    : repositoryRoute;

  try {
    // Router 3 rejects an aborted navigation; Router 4 resolves with a failure.
    const result = await router.push(destination);
    if (result instanceof Error) return;
  } catch {
    return;
  }

  if (artifact === null) toast.show(artifactRemovedMessage(format));
}
