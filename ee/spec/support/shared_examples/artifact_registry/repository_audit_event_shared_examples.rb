# frozen_string_literal: true

# Needs `mutation`, `current_user`, a client stubbed to succeed, and `expected_audit_details`.
# The spec organization has no top-level group, so the event lands at instance scope.
RSpec.shared_examples 'writes an Artifact Registry repository audit event' do |event_name|
  it "writes a #{event_name} audit event", :aggregate_failures do
    stub_licensed_features(admin_audit_log: true)

    expect { post_graphql_mutation(mutation, current_user: current_user) }
      .to change { AuditEvents::InstanceAuditEvent.count }.by(1)

    event = AuditEvents::InstanceAuditEvent.last
    expect(event.author_id).to eq(current_user.id)
    expect(event.details).to include(event_name: event_name, **expected_audit_details)
  end
end
