# frozen_string_literal: true

# Seeds merge_request_agent_attributions so migrations touching the table are exercised by
# db:migrate:multi-version-upgrade (tables without seed data are never covered).
Gitlab::Seeder.quiet do
  if MergeRequests::AgentAttribution.exists?
    print '.'
    next
  end

  merge_requests = MergeRequest.order(:id).limit(3).to_a
  next warn "\nSkipping merge_request_agent_attributions seeds: no merge requests available" if merge_requests.empty?

  agent = FactoryBot.create(
    :user,
    :service_account,
    username: "merge_request_agent_#{SecureRandom.hex(4)}",
    organization: merge_requests.first.project.organization
  )

  merge_requests.each do |merge_request|
    MergeRequests::AgentAttribution.record(merge_request: merge_request, agent: agent)

    print '.'
  end
end
