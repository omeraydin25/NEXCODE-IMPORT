# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IssueEmailParticipants::CreateService, :saas_gitlab_com_subscriptions,
  :clean_gitlab_redis_rate_limiting, :request_store, feature_category: :service_desk do
  let_it_be(:group) { create(:group_with_plan, plan: :free_plan) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:filled_issues) { create_list(:issue, 2, project: project) }
  let_it_be_with_reload(:other_issue) { create(:issue, project: project) }

  let(:counted_emails) { Array.new(20) { |i| "user#{i}@example.com" } }

  before_all do
    project.add_reporter(user)
  end

  # The Free plan allows 20 new email participants per day. A call adds at most
  # 6 emails and a ticket holds at most 10, so the cap is filled across tickets.
  before do
    allow(::ServiceDesk).to receive(:enabled?).with(project).and_return(true)

    counted_emails.each_slice(5).with_index do |emails, index|
      add_emails(filled_issues[index / 2], emails)
    end
  end

  def add_emails(issue, emails)
    described_class.new(target: issue, current_user: user, emails: emails).execute
  end

  def participant_emails(issue)
    issue.reset.email_participants_emails_downcase
  end

  it 'fills the cap across tickets' do
    expect(filled_issues.flat_map { |issue| participant_emails(issue) }).to match_array(counted_emails)
  end

  it 'refuses a new email once the cap is reached', :aggregate_failures do
    response = add_emails(other_issue, ['new@example.com'])

    expect(response).to be_error
    expect(response.reason).to eq(:participant_limit_reached)
    expect(participant_emails(other_issue)).to be_empty
  end

  it 'still adds an email already counted today to another ticket after refusing a new one', :aggregate_failures do
    add_emails(other_issue, ['new@example.com'])

    response = add_emails(other_issue, ['user0@example.com'])

    expect(response).to be_success
    expect(participant_emails(other_issue)).to eq(['user0@example.com'])
  end

  it 'refuses the new email and adds the counted one in the same request', :aggregate_failures do
    response = add_emails(other_issue, ['new@example.com', 'user1@example.com'])

    expect(response).to be_success
    expect(response.payload).to eq(limited_emails: ['new@example.com'])
    expect(participant_emails(other_issue)).to eq(['user1@example.com'])
  end
end
