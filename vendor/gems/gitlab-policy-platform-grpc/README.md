# gitlab-policy-platform-grpc

Vendored gRPC client stubs for the policy-platform service
([gitlab-org/primitives/policy-platform](https://gitlab.com/gitlab-org/primitives/policy-platform)),
which stores Policy Store policies. The files under `lib/` are generated from
the protos under `proto/`. Do not edit the generated files by hand.

## Where the protos come from

| File | Source |
|------|--------|
| `proto/gitlab/policy_platform/v1/catalog.proto` | Upstream, at the commit in `REVISION`. |
| `proto/gitlab/policy_platform/v1/vocabulary.proto` | Upstream, at the commit in `REVISION`. |
| `proto/gitlab/policy_platform/v1/policy.proto` | **Provisional.** Written here from upstream's `docs/specs/S02-policy-semantics.md`, because upstream's `policy.proto` is still a placeholder. Its field numbers are ours. |

## Updating

From the root of the Rails monolith, run the script with the policy-platform
branch, tag, or commit to copy from:

```shell
scripts/update-policy-platform-grpc-client.sh <ref>
```

It copies every `gitlab/policy_platform/v1` proto from that commit, regenerates
the stubs, records the commit in `REVISION`, and commits the result. It needs a
clean working tree. If upstream adds a proto, require its stubs in
`lib/gitlab-policy-platform-grpc.rb`.

The script refuses to run while `policy.proto` starts with its `// PROVISIONAL`
header, because `REVISION` would then name a commit that one of the protos does
not come from. Once the platform publishes its `policy.proto` (store-and-read
plan Step 1,
[policy-platform#12](https://gitlab.com/gitlab-org/primitives/policy-platform/-/work_items/12)),
replace `policy.proto` with upstream's by hand, adapt the Rails callers to its
field numbers and names, commit, and then run the script. If upstream's protos
import files from outside the repository (`buf.validate`, `google.api`), the
script also has to fetch those before it can generate.

Requirements: `git` and the `grpc-tools` gem (which provides
`grpc_tools_ruby_protoc`) on your `PATH`.
