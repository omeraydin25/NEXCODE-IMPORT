#!/bin/sh

# Prints a hash of the inputs of the database that the db:setup jobs dump, to key the
# cache of that dump. Inputs that vary per job (PG_VERSION, job name, FOSS_ONLY, the
# DECOMPOSED_DB variables, BUNDLE_GEMFILE, the image) are in the cache key instead.
#
# app/models is left out on purpose, as it changes in about 1 of 7 merges. Models only
# affect the dump through dynamic partitions, and every consumer syncs those when Rails
# boots (config/initializers/postgres_partitioning.rb). The ISO week bounds how old a
# cached dump's time-based partitions can be, well within the strategies' headroom.

set -eu

ref="${1:-HEAD}"

inputs="$(git ls-tree --full-tree "${ref}" -- \
  db \
  ee/db \
  lib/gitlab/database \
  lib/gitlab/database.rb \
  ee/lib/gitlab/database \
  ee/lib/ee/gitlab/database \
  ee/lib/ee/gitlab/database.rb \
  lib/gitlab/patch \
  lib/tasks \
  ee/lib/tasks \
  config/application.rb \
  config/boot.rb \
  config/environment.rb \
  config/environments/test.rb \
  config/initializers \
  config/initializers_before_autoloader \
  ee/config/initializers \
  config/database.yml.postgresql \
  config/database.yml.decomposed-postgresql \
  config/database.yml.decomposed-sec-postgresql \
  config/gitlab.yml.example \
  Gemfile \
  Gemfile.lock \
  Gemfile.next.lock \
  gems \
  vendor/gems \
  scripts/utils.sh \
  scripts/prepare_build.sh \
  scripts/create_postgres_user.sh \
  scripts/remove-ee-only-paths.sh \
  .gitlab/ci/database.gitlab-ci.yml)"

if [ -z "${inputs}" ]; then
  echo "No db:setup dump inputs found at ${ref}" >&2
  exit 1
fi

inputs="$(printf '%s\n%s' "${inputs}" "$(date -u +%G-W%V)")"
echo "${inputs}" >&2
echo "${inputs}" | sha256sum | cut -d' ' -f1
