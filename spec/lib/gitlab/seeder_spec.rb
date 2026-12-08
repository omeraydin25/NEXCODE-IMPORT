# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Seeder, feature_category: :tooling do
  describe 'scopes' do
    it 'has not_mass_generated scope' do
      Gitlab::Seeder.quiet do
        expect { Namespace.not_mass_generated }.not_to raise_error
        expect { Project.not_mass_generated }.not_to raise_error
        expect { User.not_mass_generated }.not_to raise_error
      end
    end

    it 'includes Seed modules' do
      Gitlab::Seeder.quiet do
        expect(Namespace).to include_module(Gitlab::Seeder::NamespaceSeed)
        expect(Project).to include_module(Gitlab::Seeder::ProjectSeed)
        expect(User).to include_module(Gitlab::Seeder::UserSeed)
      end
    end
  end

  describe '.quiet' do
    let(:database_base_models) do
      {
        main: ActiveRecord::Base,
        ci: Ci::ApplicationRecord,
        sec: SecApplicationRecord
      }
    end

    it 'disables database logging' do
      allow(Gitlab::Database).to receive(:database_base_models)
        .and_return(database_base_models.with_indifferent_access)

      described_class.quiet do
        database_base_models.each do |name, model|
          expect(model.logger).to be_nil if database_exists?(name)
        end
      end

      database_base_models.each do |name, model|
        expect(model.logger).not_to be_nil if database_exists?(name)
      end
    end

    it 'disables mail deliveries' do
      expect(ActionMailer::Base.perform_deliveries).to be(true)

      described_class.quiet do
        expect(ActionMailer::Base.perform_deliveries).to be(false)
      end

      expect(ActionMailer::Base.perform_deliveries).to be(true)
    end

    it 'disables new note notifications' do
      note = create(:note_on_issue)

      notification_service = NotificationService.new

      expect(notification_service).to receive(:send_new_note_notifications).twice

      notification_service.new_note(note)

      described_class.quiet do
        expect(notification_service.new_note(note)).to be_nil
      end

      notification_service.new_note(note)
    end

    it 'does not enable SafeRequestStore in production' do
      allow(Rails.env).to receive(:development?).and_return(false)
      expect(Gitlab::SafeRequestStore).not_to receive(:ensure_request_store)
      described_class.quiet { 1 }
    end

    it 'enables the SafeRequestStore in development' do
      allow(Rails.env).to receive(:development?).and_return(true)
      expect(Gitlab::SafeRequestStore).to receive(:ensure_request_store).and_call_original
      original_value = ENV['GITALY_DISABLE_REQUEST_LIMITS']
      described_class.quiet do
        expect(ENV['GITALY_DISABLE_REQUEST_LIMITS']).to eq('true')
      end
      expect(ENV['GITALY_DISABLE_REQUEST_LIMITS']).to eq(original_value)
    end
  end

  describe '.without_statement_timeout' do
    it 'disables and resets the transaction timeout on every database connection around the block' do
      expect(Gitlab::Database::TransactionTimeout).to receive(:disable).at_least(:once).ordered
      expect(Gitlab::Database::TransactionTimeout).to receive(:reset).at_least(:once).ordered

      expect { |block| described_class.without_statement_timeout(&block) }.to yield_control
    end
  end

  describe '.without_gitaly_timeout' do
    let_it_be(:setting) { create(:application_setting, gitaly_timeout_default: 55) }

    before do
      stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
    end

    it 'sets the Gitaly default timeout to 0 while the block runs and restores it afterwards' do
      expect(ApplicationSetting).to receive(:expire).twice.and_call_original

      described_class.without_gitaly_timeout do
        expect(setting.reload.gitaly_timeout_default).to eq(0)
        expect(ApplicationSetting.current.gitaly_timeout_default).to eq(0)
      end

      expect(setting.reload.gitaly_timeout_default).to eq(55)
      expect(ApplicationSetting.current.gitaly_timeout_default).to eq(55)
    end

    it 'restores the Gitaly default timeout when the block raises' do
      expect(ApplicationSetting).to receive(:expire).twice.and_call_original

      expect do
        described_class.without_gitaly_timeout { raise ArgumentError }
      end.to raise_error(ArgumentError)

      expect(setting.reload.gitaly_timeout_default).to eq(55)
    end
  end

  describe '.admin_password' do
    it 'defaults to the well-known development password' do
      stub_env('GITLAB_ROOT_PASSWORD', nil)

      expect(described_class.admin_password).to eq(described_class::DEFAULT_ADMIN_PASSWORD)
      expect(described_class.admin_password_from_env).to be_nil
    end

    it 'prefers the password from the environment' do
      stub_env('GITLAB_ROOT_PASSWORD', 'from-env-password')

      expect(described_class.admin_password).to eq('from-env-password')
      expect(described_class.admin_password_from_env).to eq('from-env-password')
    end
  end

  describe '.log_message' do
    it 'prepends timestamp to the logged message' do
      freeze_time do
        message = "some message."
        expect { described_class.log_message(message) }.to output(/#{Time.current}: #{message}/).to_stdout
      end
    end
  end
end
