# frozen_string_literal: true

module StubCurrentOrganization
  def stub_current_organization(organization)
    # Preload isolation state: this mimics behaviour of Gitlab::Current::Organization class
    organization&.isolated?

    allow(::Current).to receive_messages(organization: organization, organization_assigned: true)
  end

  def stub_current_data_context(organization: nil, user: nil)
    allow(::Current).to receive(:data_context)
      .and_return(Gitlab::Current::DataContext.new(organization: organization, user: user))
  end
end
