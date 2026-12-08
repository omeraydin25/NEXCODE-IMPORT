# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Issuables::ResourceIterationEventFinder, feature_category: :team_planning do
  let_it_be(:user) { create(:user) }
  let_it_be(:public_group) { create(:group, :public) }
  let_it_be(:private_group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :public, group: public_group) }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:public_iteration) { create(:iteration, group: public_group) }
  let_it_be(:private_iteration) { create(:iteration, group: private_group) }
  let_it_be(:public_iteration_event) { create_event(public_iteration) }
  let_it_be(:private_iteration_event) { create_event(private_iteration) }

  describe '#execute' do
    subject(:events) { described_class.new(user, issue).execute }

    before do
      stub_licensed_features(iterations: true)
    end

    it 'returns only events with iterations accessible by the user' do
      expect(events).to contain_exactly(public_iteration_event)
    end

    context 'when the user can read the iteration group' do
      before_all do
        private_group.add_guest(user)
      end

      it 'returns all events' do
        expect(events).to contain_exactly(public_iteration_event, private_iteration_event)
      end
    end

    context 'when the iterations feature is not available' do
      before do
        stub_licensed_features(iterations: false)
      end

      it 'returns no events' do
        expect(events).to be_empty
      end
    end

    context 'when the user is anonymous' do
      let(:user) { nil }

      it 'returns only events with iterations in public groups' do
        expect(events).to contain_exactly(public_iteration_event)
      end
    end

    context 'when the user is an admin' do
      let_it_be(:admin) { create(:admin) }

      let(:user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it 'returns all events' do
          expect(events).to contain_exactly(public_iteration_event, private_iteration_event)
        end
      end

      context 'when admin mode is disabled' do
        it 'returns only events with iterations in public groups' do
          expect(events).to contain_exactly(public_iteration_event)
        end
      end
    end

    it 'avoids N+1 queries when events reference more iterations of the same groups', :request_store,
      :use_sql_query_cache do
      described_class.new(user, issue).execute.to_a # warm-up

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { described_class.new(user, issue).execute.to_a }

      create_event(create(:iteration, group: public_group))
      create_event(create(:iteration, group: private_group))

      expect { described_class.new(user, issue).execute.to_a }.to issue_same_number_of_queries_as(control)
    end
  end

  def create_event(iteration)
    create(:resource_iteration_event, issue: issue, iteration: iteration)
  end
end
