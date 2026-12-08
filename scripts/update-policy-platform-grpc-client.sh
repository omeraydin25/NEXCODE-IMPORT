#!/usr/bin/env bash
# Regenerates the vendored policy-platform gRPC client stubs from the v1 protos
# of one policy-platform commit, records that commit in REVISION, and commits
# the result (see vendor/gems/gitlab-policy-platform-grpc/README.md).
#
# Usage: scripts/update-policy-platform-grpc-client.sh <branch|tag|sha>

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <branch|tag|sha>" >&2
  exit 1
fi

repo="${REPO:-https://gitlab.com/gitlab-org/primitives/policy-platform.git}"
ref="$1"
gem_dir="vendor/gems/gitlab-policy-platform-grpc"
proto_dir="$gem_dir/proto"
out_dir="$gem_dir/lib"
revision_file="$gem_dir/REVISION"
package_dir="gitlab/policy_platform/v1"

# REVISION claims that every vendored proto comes from that commit, which is
# false while policy.proto is the one written in Rails.
if grep -q '^// PROVISIONAL' "$proto_dir/$package_dir/policy.proto"; then
  echo "policy.proto is still provisional. Replace it with upstream's once the platform publishes it" >&2
  echo "(policy-platform#12), as the README describes, then run this again." >&2
  exit 1
fi

if [[ -n "$(git status --porcelain)" ]]; then
  echo "Working tree is not clean. Commit, stash or remove your changes first." >&2
  exit 1
fi

if ! command -v grpc_tools_ruby_protoc >/dev/null 2>&1; then
  echo "grpc_tools_ruby_protoc is required but not on PATH." >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

checkout="$tmp/policy-platform"
git init --quiet "$checkout"
git -C "$checkout" fetch --quiet --depth 1 "$repo" "$ref"
git -C "$checkout" checkout --quiet FETCH_HEAD
rev="$(git -C "$checkout" rev-parse HEAD)"
short_rev="${rev:0:12}"

# Generate outside the tree, so a failed run leaves the vendored gem untouched.
generated="$tmp/generated"
mkdir "$generated"
grpc_tools_ruby_protoc -I "$checkout/proto" --ruby_out="$generated" --grpc_out="$generated" \
  "$checkout/proto/$package_dir"/*.proto

rm -rf "${proto_dir:?}/$package_dir" "${out_dir:?}/gitlab"
mkdir -p "$proto_dir/$package_dir"
cp "$checkout/proto/$package_dir"/*.proto "$proto_dir/$package_dir/"
cp -R "$generated/gitlab" "$out_dir/gitlab"

previous_rev="$(cat "$revision_file" 2>/dev/null || true)"
echo "$rev" > "$revision_file"

if [[ -z "$(git status --porcelain -- "$gem_dir")" ]]; then
  echo "Stubs already match $short_rev; nothing to commit."
  exit 0
fi

changelog="Protos from https://gitlab.com/gitlab-org/primitives/policy-platform/-/commit/$rev"
if [[ -n "$previous_rev" ]]; then
  changelog="$changelog

Previous revision: $previous_rev"
fi

git add "$gem_dir"
git commit --quiet -m "Update policy-platform gRPC client gem to $short_rev" -m "$changelog" -m 'Changelog: other'
echo "Committed policy-platform stubs at $short_rev."
