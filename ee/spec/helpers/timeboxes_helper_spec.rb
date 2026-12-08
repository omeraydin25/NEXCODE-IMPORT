# frozen_string_literal: true

require 'spec_helper'

RSpec.describe TimeboxesHelper, feature_category: :team_planning do
  describe '#can_generate_chart?' do
    using RSpec::Parameterized::TableSyntax

    where(:supports_milestone_charts, :start_date, :due_date, :can_generate_chart) do
      false | nil        | nil        | false
      true  | Date.today | Date.today | true
      true  | Date.today | nil        | false
      true  | nil        | Date.today | false
      true  | nil        | nil        | false
    end

    subject { helper.can_generate_chart?(milestone) }

    let(:milestone) { double('Milestone', supports_milestone_charts?: supports_milestone_charts, start_date: start_date, due_date: due_date) }

    with_them do
      it { is_expected.to eq(can_generate_chart) }
    end
  end

  describe '#show_burndown_alert?' do
    let(:user) { build_stubbed(:user) }
    let(:project) { build_stubbed(:project) }
    let(:milestone) { build_stubbed(:milestone, project: project, start_date: nil, due_date: nil) }

    subject { helper.show_burndown_alert?(milestone) }

    before do
      allow(helper).to receive_messages(current_user: user, can?: false)
      allow(milestone).to receive(:supports_milestone_charts?).and_return(true)
    end

    it 'shows the alert to a user who can update the milestone' do
      allow(helper).to receive(:can?).with(user, :update_milestone, project).and_return(true)

      is_expected.to be(true)
    end

    it 'hides the alert from a user who cannot update the milestone' do
      allow(helper).to receive(:can?).with(user, :update_milestone, project).and_return(false)

      is_expected.to be(false)
    end
  end

  describe '#timebox_date_range' do
    let(:yesterday) { Date.yesterday }
    let(:tomorrow) { yesterday + 2 }
    let(:format) { '%b %-d, %Y' }
    let(:yesterday_formatted) { yesterday.strftime(format) }
    let(:tomorrow_formatted) { tomorrow.strftime(format) }

    context 'with iteration' do
      # Iterations always have start and due dates, so only A-B format is expected
      it 'formats properly' do
        group = build_stubbed(:group)
        cadence = build_stubbed(:iterations_cadence, group: group)
        iteration = build_stubbed(:iteration, group: group, iterations_cadence: cadence,
          start_date: yesterday, due_date: tomorrow)

        expect(timebox_date_range(iteration)).to eq("#{yesterday_formatted}–#{tomorrow_formatted}")
      end
    end
  end

  describe '#legacy_milestone?' do
    let_it_be(:issue) { create(:issue) }

    subject { legacy_milestone?(milestone) }

    describe 'without any ResourceStateEvents' do
      let(:milestone) { double('Milestone', created_at: Date.current) }

      it { is_expected.to be_nil }
    end

    describe 'with ResourceStateEvent created before milestone' do
      let(:milestone) { double('Milestone', created_at: Date.current) }

      before do
        create_resource_state_event(issue, Date.yesterday)
      end

      it { is_expected.to be(false) }
    end

    describe 'with ResourceStateEvent created same day as milestone' do
      let(:milestone) { double('Milestone', created_at: Date.current) }

      before do
        create_resource_state_event(issue)
      end

      it { is_expected.to be(false) }
    end

    describe 'with ResourceStateEvent created after milestone' do
      let(:milestone) { double('Milestone', created_at: Date.yesterday) }

      before do
        create_resource_state_event(issue)
      end

      it { is_expected.to be(true) }
    end
  end

  describe "#recent_releases_with_counts" do
    before do
      stub_licensed_features(group_milestone_project_releases: true)
    end

    let_it_be(:group) { create(:group, :public) }
    let_it_be(:milestone) { create(:milestone, group: group) }
    let_it_be_with_reload(:public_project) { create(:project, :public, namespace: group) }
    let_it_be_with_reload(:private_project) { create(:project, namespace: group) }
    let_it_be(:user) { create(:user) }

    # can't use let_it_be because can't stub group_milestone_project_releases outside of example
    let!(:public_release) { create(:release, project: public_project, milestones: [milestone]) }
    let!(:private_release) { create(:release, project: private_project, milestones: [milestone]) }

    subject { helper.recent_releases_with_counts(milestone, user) }

    it "hides private release" do
      is_expected.to eq([[public_release], 2, 1])
    end

    context "when user is nil" do
      let(:user) { nil }

      it "hides private release" do
        is_expected.to eq([[public_release], 2, 1])
      end
    end

    context "when user has access to the project" do
      before_all do
        private_project.add_developer(user)
      end

      it "returns both releases" do
        is_expected.to match([match_array([public_release, private_release]), 2, 0])
      end
    end
  end

  def create_resource_state_event(issue, created_at = Date.current)
    create(:resource_state_event, issue: issue, created_at: created_at)
  end
end
