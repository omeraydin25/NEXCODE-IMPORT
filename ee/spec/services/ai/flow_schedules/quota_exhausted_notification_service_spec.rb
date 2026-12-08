# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowSchedules::QuotaExhaustedNotificationService, :clean_gitlab_redis_shared_state,
  feature_category: :dap_triggers do
  let_it_be(:group) { create(:group) }
  let_it_be(:group_owner) { create(:user, owner_of: group) }
  let_it_be(:inherited_project) { create(:project, group: group) }
  let_it_be(:sibling_project) { create(:project, group: group) }
  let_it_be(:direct_project) { create(:project, group: group) }
  let_it_be(:direct_owner) { create(:user, owner_of: direct_project) }
  let_it_be(:direct_maintainer) { create(:user, maintainer_of: direct_project) }

  let(:mail_method) { :ai_flow_schedule_quota_exhausted_email }
  let(:outage_key) { "#{described_class::KEY_PREFIX}:outage:#{group.id}" }
  let(:notification_service) { NotificationService.new }

  before do
    stub_saas_features(gitlab_com_subscriptions: true)
    allow(NotificationService).to receive(:new).and_return(notification_service)
  end

  def notify(project)
    described_class.new(project: project).notify
  end

  def outage_id
    Gitlab::Redis::SharedState.with { |redis| redis.get(outage_key) }
  end

  describe '#notify' do
    it 'emails the owners and maintainers of the project' do
      expect { notify(direct_project) }
        .to have_enqueued_mail(Notify, mail_method).with(direct_project, direct_owner)
        .and have_enqueued_mail(Notify, mail_method).with(direct_project, direct_maintainer)
    end

    it 'sets a time to live on every key it writes' do
      notify(direct_project)

      Gitlab::Redis::SharedState.with do |redis|
        keys = redis.scan_each(match: "#{described_class::KEY_PREFIX}:*").to_a

        expect(keys).not_to be_empty
        expect(keys.map { |key| redis.ttl(key) }).to all(be_within(60).of(described_class::TTL))
      end
    end

    it 'does not load the members again for the same project in the same outage' do
      notify(direct_project)

      expect(notification_service).not_to receive(:ai_flow_schedule_recipients)
      expect { notify(direct_project) }.not_to have_enqueued_mail(Notify, mail_method)
    end

    it 'emails a group owner once however many projects skip' do
      expect { notify(inherited_project) }
        .to have_enqueued_mail(Notify, mail_method).with(inherited_project, group_owner)
      expect { notify(sibling_project) }.not_to have_enqueued_mail(Notify, mail_method)
    end

    it 'still emails the owners of a project that has its own members' do
      notify(inherited_project)

      expect { notify(direct_project) }
        .to have_enqueued_mail(Notify, mail_method).with(direct_project, direct_owner)
    end

    it 'keeps one outage for the whole top-level group' do
      notify(inherited_project)

      expect { notify(sibling_project) }.not_to change { outage_id }
    end

    context 'when loading the recipients raises' do
      it 'tries the project again on the next tick' do
        allow(notification_service).to receive(:ai_flow_schedule_recipients).and_raise(ActiveRecord::QueryCanceled)

        expect { notify(direct_project) }.to raise_error(ActiveRecord::QueryCanceled)

        allow(notification_service).to receive(:ai_flow_schedule_recipients).and_call_original

        expect { notify(direct_project) }
          .to have_enqueued_mail(Notify, mail_method).with(direct_project, direct_owner)
      end
    end

    context 'on GitLab Self-Managed' do
      let_it_be(:other_group) { create(:group) }
      let_it_be(:other_project) { create(:project, group: other_group) }

      before_all do
        other_group.add_owner(group_owner)
      end

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'emails a user once for the instance, even across top-level groups' do
        expect { notify(inherited_project) }
          .to have_enqueued_mail(Notify, mail_method).with(inherited_project, group_owner)
        expect { notify(other_project) }.not_to have_enqueued_mail(Notify, mail_method)
      end
    end

    context 'when delivery raises for one recipient' do
      before do
        allow(notification_service).to receive(:ai_flow_schedule_recipients).with(direct_project)
          .and_return([direct_owner, direct_maintainer])
        allow(notification_service).to receive(:ai_flow_schedule_quota_exhausted).and_call_original
        allow(notification_service).to receive(:ai_flow_schedule_quota_exhausted)
          .with(direct_project, direct_maintainer).and_raise(Redis::CannotConnectError)
      end

      it 'retries only that recipient on the next tick' do
        expect { notify(direct_project) }.to raise_error(Redis::CannotConnectError)

        allow(notification_service).to receive(:ai_flow_schedule_quota_exhausted)
          .with(direct_project, direct_maintainer).and_call_original

        expect { notify(direct_project) }
          .to have_enqueued_mail(Notify, mail_method).with(direct_project, direct_maintainer)
        expect(notification_service).to have_received(:ai_flow_schedule_quota_exhausted)
          .with(direct_project, direct_owner).once
      end
    end
  end

  describe '#outage_ended' do
    it 'emails everyone again when credits run out again' do
      notify(inherited_project)
      described_class.new(project: inherited_project).outage_ended

      expect { notify(inherited_project) }
        .to have_enqueued_mail(Notify, mail_method).with(inherited_project, group_owner)
    end

    it 'does not reuse an outage id after the outage key expires' do
      notify(inherited_project)
      first_outage = outage_id

      # The backstop: the key expires while credits are still out, so everyone is emailed again.
      Gitlab::Redis::SharedState.with { |redis| redis.del(outage_key) }
      expect { notify(inherited_project) }
        .to have_enqueued_mail(Notify, mail_method).with(inherited_project, group_owner)
      second_outage = outage_id

      described_class.new(project: inherited_project).outage_ended

      expect { notify(inherited_project) }
        .to have_enqueued_mail(Notify, mail_method).with(inherited_project, group_owner)
      expect([first_outage, second_outage, outage_id].uniq.size).to eq(3)
    end
  end
end
