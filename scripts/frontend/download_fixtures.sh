#!/usr/bin/env bash

#
# Downloads the most recent frontend fixtures for the current commit, going up the commit parent
# chain up to max-commits commits (defaults to 50 commits).
#
# Can also download the fixtures a pipeline published (including unmerged branches).
#
# A shim around `frontend-tests fixtures download` from @gitlab/frontend-tests, which MFEs use
# too: this script only turns the local git history into the commits to try.
#

print_help() {
  echo "Usage: scripts/frontend/download_fixtures.sh [--branch <branch-name>] [--max-commits <number>] [--pipeline <id>]"
  echo
  echo "Looks for a frontend fixture package in the package registry."
  echo
  echo "Local strategy (walk the local git history and probe by commit SHA):"
  echo "  --branch <branch-name>   Use the given branch as the commit reference (default: current branch)."
  echo "                           Fetch a remote branch first (git fetch <remote> <branch>) to use it, e.g."
  echo "                           --branch <remote>/<branch-name>."
  echo "  --max-commits <number>   How many commits to walk (default: 50)."
  echo
  echo "Remote strategy (resolve a SHA through the public GitLab API):"
  echo "  --pipeline <id>          Fetch fixtures published by the given pipeline ID."
  echo
  echo "The pipeline strategy is useful for unmerged branches: run the manual 'upload-frontend-fixtures-on-demand'"
  echo "CI job on the branch pipeline first, then download its fixtures here."

  return
}

branch="HEAD"
max_commits_count=50
pipeline_id=""

while [ $# -gt 0 ]; do
  case "$1" in
    --branch)
      shift
      branch="$1"
      ;;
    --max-commits)
      shift
      max_commits_count="$1"
      ;;
    --pipeline)
      shift
      pipeline_id="$1"
      ;;
     *)
      print_help
      exit
      ;;
  esac
  shift
done

# The archive holds tmp/tests/frontend/fixtures-ee/. Extract over it, like `tar -x` did, so
# fixtures generated locally stay.
args=(--out tmp/tests/frontend --keep-existing)

if [ -n "${pipeline_id}" ]; then
  args+=(--pipeline "${pipeline_id}")
else
  # With no --sha the CLI falls back to the newest master package, so stop instead.
  commits="$(git rev-list "${branch}" --max-count="${max_commits_count}")" || exit 1
  if [ -z "${commits}" ]; then
    echo "No commits found for ${branch}." >&2
    exit 1
  fi
  for commit_sha in ${commits}; do
    args+=(--sha "${commit_sha}")
  done
fi

exec yarn frontend-tests fixtures download "${args[@]}"
