# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::BillingStateDriverService, :freeze_time, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be_with_reload(:mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }

  let(:client) { instance_double(ArtifactRegistry::Client) }
  let(:resolver) { instance_double(ArtifactRegistry::UsageLimitResolver) }
  let(:logger) { instance_double(ArtifactRegistry::Logger, info: nil, warn: nil, error: nil) }
  let(:run_counter) { instance_double(Prometheus::Client::Counter, increment: nil) }
  let(:unknown_counter) { instance_double(Prometheus::Client::Counter, increment: nil) }
  let(:resolve_verdict) { verdict(:allowed, status: 200) }
  let(:client_options) { [] }
  let(:calls) { [] }

  before do
    allow(ArtifactRegistry::Client).to receive(:new) do |**options|
      client_options << options
      client
    end

    %i[suspend unsuspend limit_block unlimit_block].each do |action|
      allow(client).to receive(action) do |uuid:|
        calls << [action, uuid]
        ArtifactRegistry::Namespace.new('id' => uuid, 'status' => 'active')
      end
    end

    allow(ArtifactRegistry::UsageLimitResolver).to receive(:new).and_return(resolver)
    allow(resolver).to receive(:resolve) do |root_namespace_id:|
      calls << [:resolve, root_namespace_id]
      resolve_verdict
    end

    allow(ArtifactRegistry::Logger).to receive(:build).and_return(logger)

    allow(Gitlab::Metrics).to receive(:counter).and_call_original
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:artifact_registry_billing_driver_resolve_unknown_total, any_args).and_return(unknown_counter)
    allow(Gitlab::Metrics).to receive(:counter)
      .with(:artifact_registry_billing_driver_runs_total, any_args).and_return(run_counter)
  end

  def verdict(kind, status: nil, block_reason: nil, alerting: false)
    instance_double(ArtifactRegistry::UsageLimitResolver::Verdict,
      allowed?: kind == :allowed, blocked?: kind == :blocked, unknown?: kind == :unknown,
      alerting?: alerting, status: status, block_reason: block_reason)
  end

  def execute(mode = :run, **options)
    described_class.new(mode: mode, **options).execute
  end

  # @note Each example already runs in the travel_to block of :freeze_time, and travel_to refuses a nested block.
  def at_time(time)
    frozen_at = Time.current
    travel_to(time)
    yield
  ensure
    travel_to(frozen_at)
  end

  def condition_calls(action)
    calls.select { |call| call.first == action }.map(&:last)
  end

  def suspension_calls
    actions = %i[suspend unsuspend]
    calls.select { |call| actions.include?(call.first) }
  end

  def limit_calls
    actions = %i[limit_block unlimit_block]
    calls.select { |call| actions.include?(call.first) }
  end

  def stub_read(target, status:, billing_entity_id:, billing_entity_type: 'top_level_group')
    attributes = { 'id' => target.ar_namespace_id, 'slug' => 'acme', 'status' => status }
    attributes['billing_entity_type'] = billing_entity_type if billing_entity_type
    attributes['billing_entity_id'] = billing_entity_id.to_s if billing_entity_id

    allow(client).to receive(:namespace).with(uuid: target.ar_namespace_id)
      .and_return(ArtifactRegistry::Namespace.new(attributes))
  end

  def renewal_mappings
    ArtifactRegistry::NamespaceMapping.for_organization_id(organization.id)
  end

  describe 'the mode' do
    it 'refuses a mode it does not know' do
      expect { described_class.new(mode: :unknown) }.to raise_error(ArgumentError, 'unknown mode: :unknown')
    end

    # @note The constructor refuses an unknown mode, so the dispatch reaches its unmatched branch
    #   only through the mode it reads.
    it 'runs nothing for a mode it does not know' do
      service = described_class.new(mode: :run)
      service.instance_variable_set(:@mode, :unknown)

      service.execute

      expect(calls).to be_empty
    end
  end

  describe 'the condition call' do
    it 'makes no call for an action it does not know' do
      entry = described_class::Entry.new(mapping: mapping, namespace: nil, payer: nil, anchor_usable: true)

      described_class.new(mode: :run).send(:condition_call, entry, :unknown)

      expect(calls).to be_empty
    end
  end

  context 'on GitLab.com', :saas_gitlab_com_subscriptions do
    let_it_be(:premium_plan) { create(:premium_plan) }
    let_it_be(:free_plan) { create(:free_plan) }
    let_it_be(:bronze_plan) { create(:bronze_plan) }
    let_it_be(:premium_trial_plan) { create(:premium_trial_plan) }
    let_it_be(:ultimate_trial_plan) { create(:ultimate_trial_plan) }

    let(:current_payer) { create(:group_with_plan, plan: :premium_plan, organization: organization) }
    let(:lapsed_payer) { lapse(changed_at: 30.days.ago) }
    let(:renewed_payer) { renew(lapse(changed_at: 30.days.ago)) }
    let(:unreadable_payer) { create(:group, organization: organization) }

    def lapse(changed_at:, term_ends_on: 6.months.from_now.to_date, group: nil, plan: free_plan)
      group ||= create(:group, organization: organization)
      subscription = at_time(changed_at - 2.months) do
        create(:gitlab_subscription, :premium, namespace: group, start_date: Date.current, end_date: term_ends_on)
      end

      at_time(changed_at) { subscription.update!(hosted_plan: plan) }

      group
    end

    def renew(group)
      group.gitlab_subscription.update!(hosted_plan: premium_plan)

      group
    end

    def make_due(target = mapping)
      target.update!(suspension_date: 16.days.ago.to_date)
    end

    describe 'the suspension arm of a run' do
      context 'when the namespace is due for suspension' do
        before do
          make_due
        end

        it 'suspends an active namespace by its UUID' do
          stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)

          execute

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end

        it 'makes no second suspend call for a suspended namespace' do
          stub_read(mapping, status: 'suspended', billing_entity_id: lapsed_payer.id)

          execute

          expect(suspension_calls).to be_empty
        end

        context 'when another status masks the suspension' do
          where(:status) { %w[limit_blocked disabled blocked deleted purged] }

          with_them do
            it 'suspends anyway' do
              stub_read(mapping, status: status, billing_entity_id: lapsed_payer.id)

              execute

              expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
            end
          end
        end

        it 'still suspends a namespace whose status it does not recognize, and counts the value',
          :aggregate_failures do
          stub_read(mapping, status: 'quarantined', billing_entity_id: lapsed_payer.id)

          response = execute

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
          expect(condition_calls(:unsuspend)).to be_empty
          expect(response.payload[:counts]).to include(unrecognized_status: 1)
        end
      end

      context 'when the namespace is not due for suspension' do
        it 'unsuspends a suspended namespace by its UUID' do
          stub_read(mapping, status: 'suspended', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:unsuspend)).to eq([mapping.ar_namespace_id])
        end

        it 'leaves an active namespace alone' do
          stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

          execute

          expect(suspension_calls).to be_empty
        end

        it 'makes no suspension call for a limit-blocked namespace' do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

          execute

          expect(suspension_calls).to be_empty
        end

        context 'when a higher-precedence status masks the suspension' do
          where(:status) { %w[disabled blocked deleted purged] }

          with_them do
            it 'unsuspends anyway' do
              stub_read(mapping, status: status, billing_entity_id: current_payer.id)

              execute

              expect(condition_calls(:unsuspend)).to eq([mapping.ar_namespace_id])
            end
          end
        end

        it 'never unsuspends a namespace whose status it does not recognize, and counts the value',
          :aggregate_failures do
          stub_read(mapping, status: 'quarantined', billing_entity_id: current_payer.id)

          response = execute

          expect(suspension_calls).to be_empty
          expect(response.payload[:counts]).to include(unrecognized_status: 1)
        end

        it 'unsuspends a renewed namespace and clears the recorded suspension date', :aggregate_failures do
          make_due
          stub_read(mapping, status: 'suspended', billing_entity_id: renewed_payer.id)

          execute

          expect(condition_calls(:unsuspend)).to eq([mapping.ar_namespace_id])
          expect(mapping.reload.suspension_date).to be_nil
        end
      end

      context 'when the payer is on ultimate_trial_paid_customer' do
        it 'is not due for suspension' do
          payer = create(:group_with_plan, plan: :ultimate_trial_paid_customer_plan, organization: organization)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(suspension_calls).to be_empty
        end

        it 'is not due for suspension once the trial ends and the payer is back on Premium', :aggregate_failures do
          payer = create(:group_with_plan, plan: :ultimate_trial_paid_customer_plan, organization: organization)
          at_time(1.day.ago) { payer.gitlab_subscription.update!(hosted_plan: premium_plan) }
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(suspension_calls).to be_empty
          expect(mapping.reload.suspension_date).to be_nil
        end
      end

      context 'when the payer moved from a registry plan to the ultimate trial plan' do
        it 'suspends the namespace, because the trial plan is not a registry plan', :aggregate_failures do
          payer = lapse(changed_at: 30.days.ago, plan: ultimate_trial_plan)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq((30.days.ago + 14.days).to_date)
          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when the payer moved from a registry plan to the premium trial plan' do
        it 'suspends the namespace, because the trial plan is not a registry plan', :aggregate_failures do
          payer = lapse(changed_at: 30.days.ago, plan: premium_trial_plan)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq((30.days.ago + 14.days).to_date)
          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when the payer is on a registry plan that has ended' do
        it 'reads the lapse date from the term end and keeps full access for the grace period', :aggregate_failures do
          payer = current_payer
          term_ended_on = 10.days.ago.to_date
          payer.gitlab_subscription.update!(end_date: term_ended_on)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq(term_ended_on + 14.days)
          expect(suspension_calls).to be_empty
        end
      end

      describe 'reading the lapse date from the subscription history' do
        it 'records the suspension date 14 days after a plan change that came before the term end',
          :aggregate_failures do
          payer = lapse(changed_at: 3.days.ago, term_ends_on: 5.months.from_now.to_date)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq((3.days.ago + 14.days).to_date)
          expect(suspension_calls).to be_empty
        end

        it 'reads the lapse date from the history of a group that moved to Bronze and suspends it after ' \
          'the grace period', :aggregate_failures do
          payer = lapse(changed_at: 3.days.ago, term_ends_on: 5.months.from_now.to_date, plan: bronze_plan)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq((3.days.ago + 14.days).to_date)
          expect(suspension_calls).to be_empty

          at_time(14.days.from_now) { execute }

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end

        it 'records the suspension date 14 days after a term end that came before the plan change',
          :aggregate_failures do
          term_ends_on = 10.days.ago.to_date
          payer = lapse(changed_at: 3.days.ago, term_ends_on: term_ends_on)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          execute

          expect(mapping.reload.suspension_date).to eq(term_ends_on + 14.days)
          expect(suspension_calls).to be_empty
        end

        it 'keeps full access for 14 days after the lapse and suspends once the suspension date is reached',
          :aggregate_failures do
          payer = lapse(changed_at: Time.current, term_ends_on: 5.months.from_now.to_date)
          stub_read(mapping, status: 'active', billing_entity_id: payer.id)

          at_time(13.days.from_now) { execute }

          expect(suspension_calls).to be_empty

          at_time(14.days.from_now) { execute }

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end

        it 'keeps a suspension date already recorded for the lapse' do
          recorded = 20.days.from_now.to_date
          mapping.update!(suspension_date: recorded)
          stub_read(mapping, status: 'active', billing_entity_id: lapse(changed_at: 3.days.ago).id)

          execute

          expect(mapping.reload.suspension_date).to eq(recorded)
        end
      end

      context 'when the plan cannot be read' do
        it 'makes no suspension call, so it never lifts a suspension, and counts the namespace',
          :aggregate_failures do
          stub_read(mapping, status: 'suspended', billing_entity_id: unreadable_payer.id)

          response = execute

          expect(suspension_calls).to be_empty
          expect(mapping.reload.suspension_date).to be_nil
          expect(response.payload[:counts]).to include(unreadable_plan: 1)
        end

        it 'counts a root group on a free plan that has no history row', :aggregate_failures do
          payer = create(:group_with_plan, plan: :free_plan, organization: organization)
          expect(payer.gitlab_subscription_histories).to be_empty
          stub_read(mapping, status: 'suspended', billing_entity_id: payer.id)

          response = execute

          expect(suspension_calls).to be_empty
          expect(mapping.reload.suspension_date).to be_nil
          expect(response.payload[:counts]).to include(unreadable_plan: 1)
        end

        it 'still reconciles the limit block' do
          stub_read(mapping, status: 'active', billing_entity_id: unreadable_payer.id)
          allow(resolver).to receive(:resolve)
            .and_return(verdict(:blocked, status: 402, block_reason: 'usage_not_allowed'))

          execute

          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
        end
      end
    end

    describe 'an unusable billing anchor' do
      where(:case_name, :billing_entity_type, :billing_entity_id) do
        'no anchor'              | nil                | nil
        'an unhandled type'      | 'organization'     | ref(:current_payer_id)
        'a deleted group'        | 'top_level_group'  | ref(:missing_group_id)
        'a no longer top-level group' | 'top_level_group' | ref(:subgroup_id)
        'a group with no billing entity id' | 'top_level_group' | nil
      end

      with_them do
        let(:current_payer_id) { current_payer.id }
        let(:missing_group_id) { non_existing_record_id }
        let(:subgroup_id) { create(:group, parent: current_payer).id }

        it 'makes no condition call and no resolve call, and counts the namespace', :aggregate_failures do
          make_due
          stub_read(mapping, status: 'suspended', billing_entity_type: billing_entity_type,
            billing_entity_id: billing_entity_id)

          response = execute

          expect(calls).to be_empty
          expect(response.payload[:counts]).to include(unusable_billing_anchor: 1)
        end

        it 'does not lift a limit block while the usage-limit flag is on' do
          stub_read(mapping, status: 'limit_blocked', billing_entity_type: billing_entity_type,
            billing_entity_id: billing_entity_id)

          execute

          expect(calls).to be_empty
        end

        it 'lifts a limit block while the usage-limit flag is off for the organization', :aggregate_failures do
          stub_feature_flags(artifact_registry_usage_limit_block: false)
          stub_read(mapping, status: 'limit_blocked', billing_entity_type: billing_entity_type,
            billing_entity_id: billing_entity_id)

          execute

          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
          expect(condition_calls(:resolve)).to be_empty
        end
      end
    end

    describe 'the limit arm of a run' do
      it 'resolves the payer the billing anchor names' do
        stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

        execute

        expect(condition_calls(:resolve)).to eq([current_payer.id])
      end

      context 'with a blocked verdict' do
        where(:block_reason) { %w[usage_not_allowed overage_terms_not_accepted] }

        with_them do
          let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: block_reason) }

          it 'limit-blocks an active namespace by its UUID' do
            stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

            execute

            expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
          end
        end

        context 'when the status already is limit_blocked' do
          let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

          it 'makes no limit call' do
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

            execute

            expect(limit_calls).to be_empty
          end
        end

        context 'when the status is one the driver does not recognize' do
          let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

          it 'still limit-blocks the namespace' do
            stub_read(mapping, status: 'quarantined', billing_entity_id: current_payer.id)

            execute

            expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
          end
        end
      end

      context 'with an allowed verdict' do
        it 'lifts the limit block of a limit-blocked namespace by its UUID' do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
        end

        it 'makes no limit call for an active namespace' do
          stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

          execute

          expect(limit_calls).to be_empty
        end

        it 'never lifts the limit block of a namespace whose status it does not recognize' do
          stub_read(mapping, status: 'quarantined', billing_entity_id: current_payer.id)

          execute

          expect(limit_calls).to be_empty
        end
      end

      context 'when a higher-precedence status masks the limit block' do
        where(:status, :verdict_kind, :expected_call) do
          'suspended' | :blocked | :limit_block
          'disabled'  | :blocked | :limit_block
          'blocked'   | :blocked | :limit_block
          'deleted'   | :blocked | :limit_block
          'purged'    | :blocked | :limit_block
          'suspended' | :allowed | :unlimit_block
          'disabled'  | :allowed | :unlimit_block
          'blocked'   | :allowed | :unlimit_block
          'deleted'   | :allowed | :unlimit_block
          'purged'    | :allowed | :unlimit_block
        end

        with_them do
          let(:resolve_verdict) { verdict(verdict_kind, status: verdict_kind == :allowed ? 200 : 402) }

          it 'applies or lifts the limit block anyway' do
            stub_read(mapping, status: status, billing_entity_id: renewed_payer.id)

            execute

            expect(limit_calls).to eq([[expected_call, mapping.ar_namespace_id]])
          end
        end
      end

      context 'with an unknown verdict' do
        where(:status, :block_reason, :reason_label) do
          402 | 'no_billable_source_error' | 'no_billable_source_error'
          403 | 'community_plan_error' | 'community_plan_error'
          402 | 'amazon_q_plan_error' | 'amazon_q_plan_error'
          403 | 'resolution_error' | 'resolution_error'
          403 | 'usage_not_allowed' | 'usage_not_allowed'
          402 | 'a_reason_added_later' | 'other'
          402 | nil | ''
          401 | nil | ''
          422 | nil | ''
          503 | nil | ''
          429 | nil | ''
          nil | nil | ''
        end

        with_them do
          let(:resolve_verdict) { verdict(:unknown, status: status, block_reason: block_reason) }

          it 'makes no limit call and counts the answer by status and reason', :aggregate_failures do
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

            execute

            expect(limit_calls).to be_empty
            expect(unknown_counter).to have_received(:increment)
              .with(hash_including(mode: 'run', status: status.to_s, block_reason: reason_label))
          end
        end
      end

      describe 'the counted-fault series' do
        let_it_be(:second_mapping) do
          create(:artifact_registry_namespace_mapping, organization: create(:organization))
        end

        let_it_be(:third_mapping) do
          create(:artifact_registry_namespace_mapping, organization: create(:organization))
        end

        before do
          [mapping, second_mapping, third_mapping].each do |target|
            stub_read(target, status: 'active', billing_entity_id: current_payer.id)
          end
        end

        it 'counts the run as faulted when an answer counts toward the alert' do
          allow(resolver).to receive(:resolve).and_return(
            verdict(:unknown, status: 429, alerting: true),
            verdict(:allowed, status: 200),
            verdict(:unknown, status: 402, block_reason: 'community_plan_error', alerting: false)
          )

          execute

          expect(run_counter).to have_received(:increment).with(faulted: 'true')
        end

        it 'counts the run as not faulted after a run with no counted fault' do
          execute

          expect(run_counter).to have_received(:increment).with(faulted: 'false')
        end

        it 'counts the run as not faulted when every unknown answer is a namespace verdict' do
          allow(resolver).to receive(:resolve)
            .and_return(verdict(:unknown, status: 402, block_reason: 'community_plan_error', alerting: false))

          execute

          expect(run_counter).to have_received(:increment).with(faulted: 'false')
        end

        it 'is not advanced by a lift sweep', :aggregate_failures do
          [mapping, second_mapping, third_mapping].each do |target|
            stub_read(target, status: 'limit_blocked', billing_entity_id: current_payer.id)
          end
          allow(resolver).to receive(:resolve).and_return(verdict(:unknown, status: 503, alerting: true))

          execute(:sweep)

          expect(run_counter).not_to have_received(:increment)
          expect(unknown_counter).to have_received(:increment)
            .with(hash_including(mode: 'sweep', status: '503')).exactly(3).times
        end
      end

      context 'when the usage-limit flag is off for the organization' do
        let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

        before do
          stub_feature_flags(artifact_registry_usage_limit_block: false)
        end

        it 'makes no resolve call and no limit_block call', :aggregate_failures do
          stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:resolve)).to be_empty
          expect(limit_calls).to be_empty
        end

        it 'lifts a limit block with no resolve call, while the suspension follows its own flag',
          :aggregate_failures do
          make_due
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: lapsed_payer.id)

          execute

          expect(condition_calls(:resolve)).to be_empty
          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when both rollout flags are off for the organization' do
        before do
          stub_feature_flags(artifact_registry_billing_state_driver: false, artifact_registry_usage_limit_block: false)
        end

        it 'lifts a limit block with no resolve call', :aggregate_failures do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:resolve)).to be_empty
          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when the driver flag is off and the usage-limit flag is on for the organization' do
        let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

        before do
          stub_feature_flags(artifact_registry_billing_state_driver: false)
        end

        it 'still makes the resolve call and the limit call', :aggregate_failures do
          stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:resolve)).to eq([current_payer.id])
          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when the usage-limit flag is on for one organization only' do
        let_it_be(:other_mapping) do
          create(:artifact_registry_namespace_mapping, organization: create(:organization))
        end

        let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

        before do
          stub_feature_flags(artifact_registry_usage_limit_block: organization)
          stub_read(mapping, status: 'active', billing_entity_id: current_payer.id)
          stub_read(other_mapping, status: 'active', billing_entity_id: current_payer.id)
        end

        it 'limit-blocks only the namespace of that organization' do
          execute

          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
        end
      end

      context 'when the instance terms flag is off' do
        let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

        before do
          stub_feature_flags(artifact_registry_instance_terms_block: false)
        end

        it 'still makes the resolve call and keeps the limit block set', :aggregate_failures do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

          execute

          expect(condition_calls(:resolve)).to eq([current_payer.id])
          expect(limit_calls).to be_empty
        end
      end
    end

    describe 'reconciling the two conditions independently' do
      it 'still suspends when the verdict is unknown', :aggregate_failures do
        make_due
        stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)
        allow(resolver).to receive(:resolve).and_return(verdict(:unknown, status: 503, alerting: true))

        execute

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        expect(limit_calls).to be_empty
      end

      it 'makes every suspension call of a run before its first resolve call, even with every resolve call timing out',
        :aggregate_failures do
        second_mapping = create(:artifact_registry_namespace_mapping, organization: create(:organization))
        payer = lapsed_payer
        [mapping, second_mapping].each do |target|
          make_due(target)
          stub_read(target, status: 'active', billing_entity_id: payer.id)
        end
        allow(resolver).to receive(:resolve) do |root_namespace_id:|
          calls << [:resolve, root_namespace_id]
          verdict(:unknown, alerting: true)
        end

        execute

        first_resolve = calls.index { |call| call.first == :resolve }
        last_suspend = calls.rindex { |call| call.first == :suspend }

        expect(condition_calls(:suspend)).to contain_exactly(mapping.ar_namespace_id, second_mapping.ar_namespace_id)
        expect(condition_calls(:resolve).size).to eq(2)
        expect(last_suspend).to be < first_resolve
      end
    end

    describe 'failures' do
      let_it_be_with_reload(:second_mapping) do
        create(:artifact_registry_namespace_mapping, organization: create(:organization))
      end

      let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

      before do
        make_due
        make_due(second_mapping)
        stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)
        stub_read(second_mapping, status: 'active', billing_entity_id: lapsed_payer.id)
      end

      context 'when the namespace read fails' do
        where(:error_class, :status) do
          ArtifactRegistry::Client::UnavailableError   | 503
          ArtifactRegistry::Client::UnavailableError   | 429
          ArtifactRegistry::Client::AuthorizationError | 401
          ArtifactRegistry::Client::ApiError           | 400
        end

        with_them do
          it 'makes no call for that namespace, counts and logs it, and continues the run', :aggregate_failures do
            allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id)
              .and_raise(error_class.new('read failed', status: status))

            response = execute

            expect(calls.select { |call| call.last == mapping.ar_namespace_id }).to be_empty
            expect(condition_calls(:resolve).size).to eq(1)
            expect(condition_calls(:suspend)).to eq([second_mapping.ar_namespace_id])
            expect(response.payload[:counts]).to include(failed_call: 1)
            expect(logger).to have_received(:warn).with(
              hash_including(Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
                ar_namespace_id: mapping.ar_namespace_id)
            )
          end
        end
      end

      context 'when the suspend call fails' do
        where(:error_class, :status) do
          ArtifactRegistry::Client::UnavailableError | 503
          ArtifactRegistry::Client::ApiError         | 404
        end

        with_them do
          it 'still makes the limit call for that namespace, counts the failure, and continues the run',
            :aggregate_failures do
            allow(client).to receive(:suspend).with(uuid: mapping.ar_namespace_id)
              .and_raise(error_class.new('suspend failed', status: status))

            response = execute

            expect(condition_calls(:suspend)).to eq([second_mapping.ar_namespace_id])
            expect(condition_calls(:limit_block)).to include(mapping.ar_namespace_id)
            expect(response.payload[:counts]).to include(failed_call: 1)
          end
        end
      end

      it 'continues the run when a limit call fails', :aggregate_failures do
        allow(client).to receive(:limit_block).with(uuid: mapping.ar_namespace_id)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('unavailable', status: 503))

        response = execute

        expect(response.payload[:counts]).to include(failed_call: 1)
        expect(condition_calls(:limit_block)).to eq([second_mapping.ar_namespace_id])
      end

      it 'retries a failed call on the next run' do
        allow(client).to receive(:suspend).with(uuid: mapping.ar_namespace_id)
          .and_raise(ArtifactRegistry::Client::UnavailableError.new('unavailable', status: 503))

        execute
        execute

        expect(client).to have_received(:suspend).with(uuid: mapping.ar_namespace_id).twice
      end
    end

    context 'when the registry does not resolve the namespace' do
      it 'leaves it alone, keeps its mapping row, and counts it', :aggregate_failures do
        make_due
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id).and_return(nil)

        response = execute

        expect(calls).to be_empty
        expect(ArtifactRegistry::NamespaceMapping.exists?(mapping.id)).to be(true)
        expect(response.payload[:counts]).to include(unresolved_namespace: 1)
      end
    end

    describe 'the credential and the log record' do
      it 'builds every client with no user' do
        make_due
        stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)

        execute

        expect(client_options).not_to be_empty
        expect(client_options).to all(satisfy { |options| options[:current_user].nil? })
      end

      it 'logs each condition call with the organization and the namespace UUID and no user', :aggregate_failures do
        make_due
        stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)

        execute

        expect(logger).to have_received(:info).with(
          hash_including(Labkit::Fields::GL_ORGANIZATION_ID => organization.id,
            ar_namespace_id: mapping.ar_namespace_id)
        )
        expect(logger).not_to have_received(:info).with(hash_including(Labkit::Fields::GL_USER_ID))
      end
    end

    describe 'the driver feature flag' do
      let_it_be(:other_organization) { create(:organization) }
      let_it_be_with_reload(:other_mapping) do
        create(:artifact_registry_namespace_mapping, organization: other_organization)
      end

      before do
        make_due
        make_due(other_mapping)
        stub_read(mapping, status: 'active', billing_entity_id: lapsed_payer.id)
        stub_read(other_mapping, status: 'active', billing_entity_id: lapsed_payer.id)
      end

      it 'makes no suspension call for an organization the flag is off for in a run' do
        stub_feature_flags(artifact_registry_billing_state_driver: false)

        execute

        expect(suspension_calls).to be_empty
      end

      it 'makes no suspension call for an organization the flag is off for in the renewal trigger' do
        stub_feature_flags(artifact_registry_billing_state_driver: false)
        stub_read(mapping, status: 'suspended', billing_entity_id: renewed_payer.id)

        execute(:renewal, mappings: renewal_mappings)

        expect(suspension_calls).to be_empty
      end

      it 'acts on the one organization the flag is on for' do
        stub_feature_flags(artifact_registry_billing_state_driver: organization)

        execute

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end
    end

    describe 'the renewal trigger' do
      let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

      it 'unsuspends the renewed namespace without waiting for the next run' do
        stub_read(mapping, status: 'suspended', billing_entity_id: renewed_payer.id)

        execute(:renewal, mappings: renewal_mappings)

        expect(condition_calls(:unsuspend)).to eq([mapping.ar_namespace_id])
      end

      it 'skips a namespace it cannot read', :aggregate_failures do
        allow(client).to receive(:namespace).with(uuid: mapping.ar_namespace_id).and_return(nil)

        response = execute(:renewal, mappings: renewal_mappings)

        expect(calls).to be_empty
        expect(response.payload[:counts]).to include(unresolved_namespace: 1)
      end

      it 'makes no resolve call and no limit call', :aggregate_failures do
        stub_read(mapping, status: 'limit_blocked', billing_entity_id: renewed_payer.id)

        execute(:renewal, mappings: renewal_mappings)

        expect(condition_calls(:resolve)).to be_empty
        expect(limit_calls).to be_empty
      end
    end

    describe 'the lift sweep' do
      it 'lifts the limit block of a limit-blocked namespace on an allowed verdict', :aggregate_failures do
        stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

        execute(:sweep)

        expect(condition_calls(:resolve)).to eq([current_payer.id])
        expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
      end

      context 'when the namespace does not report limit_blocked' do
        where(:status) { %w[active suspended disabled] }

        with_them do
          it 'makes no resolve call' do
            stub_read(mapping, status: status, billing_entity_id: current_payer.id)

            execute(:sweep)

            expect(calls).to be_empty
          end
        end
      end

      it 'makes no call on a blocked verdict' do
        stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)
        allow(resolver).to receive(:resolve)
          .and_return(verdict(:blocked, status: 402, block_reason: 'usage_not_allowed'))

        execute(:sweep)

        expect(limit_calls).to be_empty
      end

      it 'makes no suspension call for a namespace due for suspension' do
        make_due
        stub_read(mapping, status: 'limit_blocked', billing_entity_id: lapsed_payer.id)

        execute(:sweep)

        expect(suspension_calls).to be_empty
      end

      it 'makes no call and no read while the usage-limit flag is off', :aggregate_failures do
        stub_feature_flags(artifact_registry_usage_limit_block: false)
        stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)

        execute(:sweep)

        expect(calls).to be_empty
        expect(client).not_to have_received(:namespace)
      end

      context 'when the usage-limit flag is on for one organization only' do
        let_it_be(:other_mapping) do
          create(:artifact_registry_namespace_mapping, organization: create(:organization))
        end

        before do
          stub_feature_flags(artifact_registry_usage_limit_block: organization)
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)
          stub_read(other_mapping, status: 'limit_blocked', billing_entity_id: current_payer.id)
        end

        it 'reads and lifts only the namespace of that organization', :aggregate_failures do
          execute(:sweep)

          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
          expect(client).not_to have_received(:namespace).with(uuid: other_mapping.ar_namespace_id)
        end
      end
    end
  end

  context 'on Self-Managed and Dedicated', :without_license do
    let(:anchor_group) { create(:group, organization: organization) }
    let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'usage_not_allowed') }

    before do
      License.reset_current
    end

    after do
      License.reset_current
    end

    def install_license(starts_at:, expires_at:, plan: License::PREMIUM_PLAN)
      data = build(:gitlab_license, plan: plan, starts_at: starts_at.to_date, expires_at: expires_at.to_date).export
      License.new(data: data).save!(validate: false)
      License.reset_current
    end

    def install_trial_license
      create(:license, :ultimate_trial)
      License.reset_current
    end

    def make_due(target = mapping)
      target.update!(suspension_date: 16.days.ago.to_date)
    end

    context 'when the instance license includes the registry' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 6.months.from_now)
      end

      it 'unsuspends a suspended namespace' do
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        execute

        expect(condition_calls(:unsuspend)).to eq([mapping.ar_namespace_id])
      end

      it 'leaves an active namespace alone' do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(suspension_calls).to be_empty
      end

      it 'keeps the suspension date nil' do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(mapping.reload.suspension_date).to be_nil
      end

      it 'clears a stored suspension date' do
        mapping.update_column(:suspension_date, 3.days.from_now.to_date)
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(mapping.reload.suspension_date).to be_nil
      end

      it 'counts the run as not faulted' do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(run_counter).to have_received(:increment).with(faulted: 'false')
      end
    end

    context 'when the instance license lapsed less than 14 days ago' do
      it 'makes no suspension call and records the suspension date 15 days after the expiry', :aggregate_failures do
        expires_at = 5.days.ago.to_date
        install_license(starts_at: 1.year.ago, expires_at: expires_at)
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(suspension_calls).to be_empty
        expect(mapping.reload.suspension_date).to eq(expires_at + 15.days)
      end
    end

    context 'when the instance license lapsed on the grace period boundary' do
      let(:noon) { Time.utc(2026, 1, 15, 12, 0, 0) }

      it 'records the suspension date 15 days after the expiry and makes no suspension call on the 14th day',
        :aggregate_failures do
        expires_at = (noon - 14.days).to_date

        at_time(noon) do
          install_license(starts_at: 1.year.ago.to_date, expires_at: expires_at)
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          execute

          expect(mapping.reload.suspension_date).to eq(expires_at + 15.days)
          expect(suspension_calls).to be_empty
        end
      end

      it 'suspends the namespace on the 15th day after the expiry' do
        expires_at = (noon - 15.days).to_date

        at_time(noon) do
          install_license(starts_at: 1.year.ago.to_date, expires_at: expires_at)
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end
      end
    end

    context 'when the instance license lapsed past its grace period' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 30.days.ago)
        make_due
      end

      it 'suspends the namespace by its UUID' do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end

      it 'reads the instance license for an anchor that names no existing group, and suspends' do
        stub_read(mapping, status: 'active', billing_entity_id: non_existing_record_id)

        execute

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end
    end

    context 'when a license that does not include the registry replaces one that does' do
      it 'lapses on the day the new license starts, even though the old license ends later', :aggregate_failures do
        install_license(starts_at: 1.year.ago, expires_at: 6.months.from_now)
        starts_at = 3.days.ago.to_date
        install_license(starts_at: starts_at, expires_at: 1.year.from_now, plan: License::STARTER_PLAN)
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(mapping.reload.suspension_date).to eq(starts_at + 14.days)
        expect(suspension_calls).to be_empty

        at_time(11.days.from_now) { execute }

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end
    end

    context 'when a trial license replaces a license that lapsed' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 30.days.ago)
        install_trial_license
        make_due
      end

      it 'keeps the suspension date and suspends the namespace', :aggregate_failures do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(mapping.reload.suspension_date).to eq(16.days.ago.to_date)
        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end
    end

    context 'when a trial license sits over an active paid license' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 6.months.from_now)
        install_trial_license
      end

      it 'is not due for suspension' do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(suspension_calls).to be_empty
      end
    end

    context 'when a trial license started before the paid license under it expired' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 20.days.from_now)
        data = build(:gitlab_license, :trial, plan: License::ULTIMATE_PLAN,
          starts_at: Date.current, expires_at: 60.days.from_now.to_date).export
        License.new(data: data).save!(validate: false)
        License.reset_current
      end

      it 'suspends 15 days after the paid license under the trial expires', :aggregate_failures do
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)
        paid_expiry = 20.days.from_now.to_date

        at_time(21.days.from_now) do
          License.reset_current
          execute

          expect(mapping.reload.suspension_date).to eq(paid_expiry + 15.days)
          expect(suspension_calls).to be_empty
        end

        at_time(35.days.from_now) do
          License.reset_current
          execute

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
        end
      end

      it 'does not unsuspend a suspended namespace after the trial expires', :aggregate_failures do
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        at_time(62.days.from_now) do
          License.reset_current
          execute

          expect(suspension_calls).to be_empty
        end
      end
    end

    context 'when a lower license replaces an expired license that included the registry' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 30.days.ago)
        install_license(starts_at: 3.days.ago, expires_at: 1.year.from_now, plan: License::STARTER_PLAN)
      end

      it 'does not unsuspend a suspended namespace the day after the lower license expires', :aggregate_failures do
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        at_time(1.year.from_now + 1.day) do
          License.reset_current
          execute

          expect(suspension_calls).to be_empty
        end
      end
    end

    context 'when a lower license starts before the license that included the registry expires' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 20.days.from_now)
        install_license(starts_at: 3.days.ago, expires_at: 1.year.from_now, plan: License::STARTER_PLAN)
      end

      it 'keeps a suspended namespace suspended after the license under it expires', :aggregate_failures do
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        at_time(21.days.from_now) do
          License.reset_current
          execute

          expect(suspension_calls).to be_empty
        end
      end
    end

    context 'when the instance has no license that included the registry' do
      it 'makes no suspension call and counts the plan as unreadable', :aggregate_failures do
        install_license(starts_at: 1.year.ago, expires_at: 6.months.from_now, plan: License::STARTER_PLAN)
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        response = execute

        expect(suspension_calls).to be_empty
        expect(response.payload[:counts]).to include(unreadable_plan: 1)
      end
    end

    context 'when the license disappears during the run' do
      it 'suspends the namespace, because no license defines a grace period' do
        install_license(starts_at: 1.year.ago, expires_at: 30.days.ago)
        license = License.current
        allow(::License).to receive(:current).and_return(license, nil)
        stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

        execute

        expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
      end
    end

    context 'when the instance has no license' do
      it 'makes no suspension call, so it never lifts a suspension, and counts the plan as unreadable',
        :aggregate_failures do
        stub_read(mapping, status: 'suspended', billing_entity_id: anchor_group.id)

        response = execute

        expect(suspension_calls).to be_empty
        expect(mapping.reload.suspension_date).to be_nil
        expect(response.payload[:counts]).to include(unreadable_plan: 1)
      end
    end

    describe 'the usage-limit block' do
      before do
        install_license(starts_at: 1.year.ago, expires_at: 6.months.from_now)
      end

      where(:status) { %w[active limit_blocked] }

      with_them do
        it 'makes no resolve call and no limit_block call in a run', :aggregate_failures do
          stub_read(mapping, status: status, billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:resolve)).to be_empty
          expect(condition_calls(:limit_block)).to be_empty
        end

        it 'makes no resolve call and no limit call in a lift sweep', :aggregate_failures do
          stub_read(mapping, status: status, billing_entity_id: anchor_group.id)

          execute(:sweep)

          expect(condition_calls(:resolve)).to be_empty
          expect(limit_calls).to be_empty
        end
      end
    end

    describe 'the overage-terms block of the instance' do
      let(:resolve_verdict) { verdict(:blocked, status: 402, block_reason: 'overage_terms_not_accepted') }

      before do
        allow(resolver).to receive(:resolve) do |root_namespace_id: nil|
          calls << [:resolve, root_namespace_id]
          resolve_verdict
        end
      end

      def install_license_of_kind(trait, plan: License::PREMIUM_PLAN, expires_at: 6.months.from_now)
        data = build(:gitlab_license, trait, plan: plan,
          starts_at: 1.year.ago.to_date, expires_at: expires_at.to_date).export
        License.new(data: data).save!(validate: false)
        License.reset_current
      end

      def create_mapping
        create(:artifact_registry_namespace_mapping, organization: create(:organization))
      end

      context 'with an online cloud license' do
        before do
          install_license_of_kind(:online)
        end

        it 'makes one resolve request for the instance and limit-blocks every namespace with a usable anchor',
          :aggregate_failures do
          second_mapping = create_mapping
          third_mapping = create_mapping
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)
          stub_read(second_mapping, status: 'active', billing_entity_id: non_existing_record_id)
          stub_read(third_mapping, status: 'active', billing_entity_type: nil, billing_entity_id: nil)

          execute

          expect(condition_calls(:resolve)).to eq([nil])
          expect(condition_calls(:limit_block))
            .to contain_exactly(mapping.ar_namespace_id, second_mapping.ar_namespace_id)
        end

        it 'still makes the one resolve request when no namespace has a usable anchor, and makes no limit call',
          :aggregate_failures do
          stub_read(mapping, status: 'active', billing_entity_type: nil, billing_entity_id: nil)

          response = execute

          expect(condition_calls(:resolve)).to eq([nil])
          expect(limit_calls).to be_empty
          expect(response.payload[:counts]).to include(unusable_billing_anchor: 1)
        end

        it 'makes no limit call for a namespace that already reports limit_blocked', :aggregate_failures do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:resolve)).to eq([nil])
          expect(limit_calls).to be_empty
        end

        context 'when the run read no namespace' do
          it 'makes no resolve request when no namespace resolves' do
            allow(client).to receive(:namespace).and_return(nil)

            execute

            expect(condition_calls(:resolve)).to be_empty
          end

          it 'makes no resolve request when every namespace read fails' do
            allow(client).to receive(:namespace)
              .and_raise(ArtifactRegistry::Client::UnavailableError.new('read failed', status: 503))

            execute

            expect(condition_calls(:resolve)).to be_empty
          end
        end

        context 'with an allowed verdict' do
          let(:resolve_verdict) { verdict(:allowed, status: 200) }

          it 'lifts the limit block in a run', :aggregate_failures do
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

            execute

            expect(condition_calls(:resolve)).to eq([nil])
            expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
          end

          it 'lifts the limit block in a lift sweep, with one resolve request for the instance', :aggregate_failures do
            second_mapping = create_mapping
            third_mapping = create_mapping
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)
            stub_read(second_mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)
            stub_read(third_mapping, status: 'active', billing_entity_id: anchor_group.id)

            execute(:sweep)

            expect(condition_calls(:resolve)).to eq([nil])
            expect(condition_calls(:unlimit_block))
              .to contain_exactly(mapping.ar_namespace_id, second_mapping.ar_namespace_id)
          end
        end

        it 'makes no limit call in a lift sweep on a blocked verdict', :aggregate_failures do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

          execute(:sweep)

          expect(condition_calls(:resolve)).to eq([nil])
          expect(limit_calls).to be_empty
        end

        it 'makes no resolve request in a lift sweep while no namespace reports limit_blocked' do
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          execute(:sweep)

          expect(calls).to be_empty
        end

        context 'with an unknown verdict' do
          where(:status, :block_reason, :reason_label, :alerting) do
            402 | 'usage_not_allowed' | 'usage_not_allowed' | false
            401 | nil                 | ''                  | false
            402 | 'license_revoked'   | 'license_revoked'   | false
            402 | 'instance_blocked'  | 'instance_blocked'  | false
            402 | 'resolution_error'  | 'resolution_error'  | true
            503 | nil                 | ''                  | true
            nil | nil                 | ''                  | true
          end

          with_them do
            let(:resolve_verdict) do
              verdict(:unknown, status: status, block_reason: block_reason, alerting: alerting)
            end

            it 'sets and lifts nothing, and counts the answer by status and reason', :aggregate_failures do
              second_mapping = create_mapping
              stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)
              stub_read(second_mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

              execute

              expect(condition_calls(:resolve)).to eq([nil])
              expect(limit_calls).to be_empty
              expect(unknown_counter).to have_received(:increment).once
                .with(hash_including(mode: 'run', status: status.to_s, block_reason: reason_label))
              expect(run_counter).to have_received(:increment).with(faulted: alerting.to_s)
            end
          end
        end

        it 'does not check the usage-limit flag', :aggregate_failures do
          stub_feature_flags(artifact_registry_usage_limit_block: false)
          second_mapping = create_mapping
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)
          stub_read(second_mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:resolve)).to eq([nil])
          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
          expect(condition_calls(:unlimit_block)).to be_empty
        end

        it 'still makes the resolve call and the limit call with the driver flag off', :aggregate_failures do
          stub_feature_flags(artifact_registry_billing_state_driver: false)
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:resolve)).to eq([nil])
          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
        end

        context 'when the instance terms flag is off' do
          before do
            stub_feature_flags(artifact_registry_instance_terms_block: false)
          end

          it 'makes no resolve call in a run and lifts every limit block, whatever the anchor holds',
            :aggregate_failures do
            second_mapping = create_mapping
            third_mapping = create_mapping
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)
            stub_read(second_mapping, status: 'limit_blocked', billing_entity_type: nil, billing_entity_id: nil)
            stub_read(third_mapping, status: 'active', billing_entity_id: anchor_group.id)

            execute

            expect(condition_calls(:resolve)).to be_empty
            expect(condition_calls(:limit_block)).to be_empty
            expect(condition_calls(:unlimit_block))
              .to contain_exactly(mapping.ar_namespace_id, second_mapping.ar_namespace_id)
          end

          it 'makes no resolve call and no limit call in a lift sweep' do
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

            execute(:sweep)

            expect(calls).to be_empty
          end
        end
      end

      context 'with an online cloud license that lapsed past its grace period' do
        let(:resolve_verdict) { verdict(:unknown, status: 503, alerting: true) }

        before do
          install_license_of_kind(:online, expires_at: 30.days.ago)
          make_due
        end

        it 'still suspends when the verdict is unknown', :aggregate_failures do
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:suspend)).to eq([mapping.ar_namespace_id])
          expect(condition_calls(:resolve)).to eq([nil])
          expect(limit_calls).to be_empty
        end
      end

      context 'with an online cloud license whose plan never included the registry' do
        before do
          install_license_of_kind(:online, plan: License::STARTER_PLAN)
        end

        it 'still reconciles the limit block, and counts the plan as unreadable', :aggregate_failures do
          stub_read(mapping, status: 'active', billing_entity_id: anchor_group.id)

          response = execute

          expect(suspension_calls).to be_empty
          expect(condition_calls(:limit_block)).to eq([mapping.ar_namespace_id])
          expect(response.payload[:counts]).to include(unreadable_plan: 1)
        end
      end

      context 'with a license that is not connected' do
        where(:license_trait) { %i[offline legacy] }

        with_them do
          before do
            install_license_of_kind(license_trait)
          end

          it 'makes no resolve call and no limit_block call in a run, and lifts every limit block, ' \
            'whatever the anchor holds', :aggregate_failures do
            second_mapping = create_mapping
            third_mapping = create_mapping
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)
            stub_read(second_mapping, status: 'limit_blocked', billing_entity_type: nil, billing_entity_id: nil)
            stub_read(third_mapping, status: 'active', billing_entity_id: anchor_group.id)

            execute

            expect(condition_calls(:resolve)).to be_empty
            expect(condition_calls(:limit_block)).to be_empty
            expect(condition_calls(:unlimit_block))
              .to contain_exactly(mapping.ar_namespace_id, second_mapping.ar_namespace_id)
          end

          it 'makes no resolve call and no limit call in a lift sweep' do
            stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

            execute(:sweep)

            expect(calls).to be_empty
          end
        end
      end

      context 'with no license' do
        it 'makes no resolve call and no limit call of either kind in a run or a lift sweep' do
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

          execute
          execute(:sweep)

          expect(calls).to be_empty
        end

        it 'lifts a limit block in a run with the instance terms flag off', :aggregate_failures do
          stub_feature_flags(artifact_registry_instance_terms_block: false)
          stub_read(mapping, status: 'limit_blocked', billing_entity_id: anchor_group.id)

          execute

          expect(condition_calls(:resolve)).to be_empty
          expect(condition_calls(:unlimit_block)).to eq([mapping.ar_namespace_id])
        end
      end
    end
  end
end
