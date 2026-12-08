# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::IdentityMatching::Matcher, feature_category: :value_stream_management do
  let_it_be(:root_group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_group) }
  let_it_be(:project) { create(:project, group: subgroup) }

  let_it_be(:group_member) { create(:user, developer_of: root_group) }
  let_it_be(:subgroup_member) { create(:user, developer_of: subgroup) }
  let_it_be(:project_member) { create(:user, developer_of: project) }
  let_it_be(:outsider) { create(:user) }

  def person(external_xid, row_number: 1)
    Workforce::Sync::Normalizer::Person.new(
      row_number: row_number, external_xid: external_xid, email: "#{external_xid}@example.com"
    )
  end

  def strategy(proposals)
    ->(people, _tenant_users) { proposals.slice(*people.map(&:external_xid)) }
  end

  describe '.default_strategies' do
    it 'matches by confirmed email' do
      expect(described_class.default_strategies).to contain_exactly(
        an_instance_of(Workforce::IdentityMatching::ConfirmedEmailStrategy)
      )
    end
  end

  describe '#call' do
    subject(:result) { described_class.new(root_group, strategies: strategies).call(people) }

    let(:matches) { result.first }
    let(:defects) { result.last }

    context 'with members of the root group, a subgroup or a project' do
      let(:people) { [person('1'), person('2'), person('3')] }
      let(:strategies) do
        [strategy('1' => group_member.id, '2' => subgroup_member.id, '3' => project_member.id)]
      end

      it 'links them', :aggregate_failures do
        expect(matches).to eq('1' => group_member.id, '2' => subgroup_member.id, '3' => project_member.id)
        expect(defects).to be_empty
      end
    end

    context 'with users who are not members of the tenant' do
      let_it_be(:other_group_member) { create(:user, developer_of: create(:group)) }
      let_it_be(:requester) { create(:user).tap { |user| root_group.request_access(user) } }
      let_it_be(:bot) { create(:user, :project_bot, developer_of: root_group) }
      let_it_be(:invitee) do
        create(:user).tap do |user|
          create(:group_member, source: root_group, user: user).update_column(:invite_token, 'token')
        end
      end

      let_it_be(:awaiting_member) do
        create(:user).tap { |user| create(:group_member, :awaiting, source: root_group, user: user) }
      end

      let(:people) { (1..6).map { |xid| person(xid.to_s) } }
      let(:strategies) do
        [strategy('1' => outsider.id, '2' => other_group_member.id, '3' => requester.id, '4' => bot.id,
          '5' => invitee.id, '6' => awaiting_member.id)]
      end

      it 'links none of them' do
        expect(matches).to be_empty
      end
    end

    context 'with blocked or deactivated members' do
      let_it_be(:blocked_member) { create(:user, :blocked, developer_of: root_group) }
      let_it_be(:deactivated_member) { create(:user, :deactivated, developer_of: root_group) }

      let(:people) { [person('1'), person('2')] }
      let(:strategies) { [strategy('1' => blocked_member.id, '2' => deactivated_member.id)] }

      it 'links them, because a link grants no access' do
        expect(matches).to eq('1' => blocked_member.id, '2' => deactivated_member.id)
      end
    end

    context 'with the default strategies and two people sharing an email' do
      subject(:result) { described_class.new(root_group).call(people) }

      let(:people) do
        %w[9 10].each_with_index.map do |xid, index|
          Workforce::Sync::Normalizer::Person.new(row_number: index + 1, external_xid: xid, email: group_member.email)
        end
      end

      it 'links the highest worker identifier and records a defect for the other', :aggregate_failures do
        expect(matches).to eq('10' => group_member.id)
        expect(defects).to contain_exactly(
          { subject_kind: :person, reason: :duplicate_email, row_number: 1, external_xid: '9' }
        )
      end
    end

    context 'with several strategies' do
      let(:people) { [person('1'), person('2')] }
      let(:second_strategy) { strategy('1' => subgroup_member.id, '2' => project_member.id) }
      let(:strategies) { [strategy('1' => group_member.id, '2' => outsider.id), second_strategy] }

      it 'offers later strategies only the people still unmatched' do
        expect(second_strategy).to receive(:call)
          .with([people.last], an_instance_of(Workforce::IdentityMatching::TenantUsers)).and_call_original

        expect(matches).to eq('1' => group_member.id, '2' => project_member.id)
      end
    end

    context 'with a strategy that proposes users for people it was not given' do
      let(:people) { [person('1')] }
      let(:strategies) { [->(_people, _tenant_users) { { '1' => group_member.id, 'other' => subgroup_member.id } }] }

      it 'keeps only the people it was given' do
        expect(matches).to eq('1' => group_member.id)
      end
    end

    context 'when several people claim the same user' do
      let(:people) { [person('100016', row_number: 1), person('100015', row_number: 2), person('9', row_number: 3)] }
      let(:strategies) { [strategy('100016' => group_member.id, '100015' => group_member.id, '9' => group_member.id)] }

      it 'links the highest worker identifier and records a defect for the others', :aggregate_failures do
        expect(matches).to eq('100016' => group_member.id)
        expect(defects).to contain_exactly(
          { subject_kind: :person, reason: :duplicate_email, row_number: 2, external_xid: '100015' },
          { subject_kind: :person, reason: :duplicate_email, row_number: 3, external_xid: '9' }
        )
      end
    end

    context 'with more namespaces and members than one batch' do
      let_it_be(:other_subgroup) { create(:group, parent: root_group) }
      let_it_be(:other_project) { create(:project, group: other_subgroup) }
      let_it_be(:other_project_member) { create(:user, developer_of: other_project) }

      let(:people) { (1..5).map { |xid| person(xid.to_s) } }
      let(:strategies) do
        [strategy('1' => group_member.id, '2' => subgroup_member.id, '3' => project_member.id,
          '4' => other_project_member.id, '5' => outsider.id)]
      end

      before_all do
        subgroup.add_developer(project_member)
      end

      before do
        stub_const('Workforce::UserLookup::BATCH_SIZE', 1)
        stub_const('Workforce::IdentityMatching::TenantUsers::BATCH_SIZE', 1)
      end

      it 'reads every namespace and user batch, including a member of several namespaces' do
        expect(matches).to eq(
          '1' => group_member.id, '2' => subgroup_member.id, '3' => project_member.id, '4' => other_project_member.id
        )
      end
    end
  end
end
