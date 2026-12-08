# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::CurrentSettings, feature_category: :settings do
  before do
    stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
  end

  shared_context 'with settings in cache' do
    before do
      2.times { described_class.current_application_settings } # warm the cache
    end
  end

  describe '.expire_current_application_settings', :use_clean_rails_memory_store_caching, :request_store do
    include_context 'with settings in cache'

    it 'expires the cache' do
      described_class.expire_current_application_settings

      expect(ActiveRecord::QueryRecorder.new { described_class.current_application_settings }.count).not_to eq(0)
    end
  end

  describe '.reload_current_application_settings', :use_clean_rails_memory_store_caching, :request_store do
    context 'when the settings are persisted' do
      include_context 'with settings in cache'

      it 'returns the settings with the values saved after they were cached' do
        ApplicationSetting.current_without_cache.update!(max_http_decompressed_size: 60)

        expect(described_class.reload_current_application_settings.max_http_decompressed_size).to eq(60)
      end

      it 'refreshes the settings later reads in the same request use' do
        ApplicationSetting.current_without_cache.update!(max_http_decompressed_size: 60)

        described_class.reload_current_application_settings

        expect(described_class.current_application_settings.max_http_decompressed_size).to eq(60)
      end
    end

    context 'when the session reads from replicas' do
      include_context 'with settings in cache'

      let(:session) { ::Gitlab::Database::LoadBalancing::SessionMap.current(ApplicationSetting.load_balancer) }

      before do
        ::Gitlab::Database::LoadBalancing::SessionMap.clear_session
      end

      it 'resets the settings on the primary and leaves the session as it was', :aggregate_failures do
        settings = described_class.current_application_settings
        used_primary = []
        allow(settings).to receive(:reset).and_wrap_original do |original|
          used_primary << session.use_primary?
          original.call
        end

        described_class.reload_current_application_settings

        expect(used_primary).to eq([true])
        expect(session.use_primary?).to be(false)
      end
    end

    context 'when the settings are not persisted yet' do
      before do
        stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'true')
        described_class.expire_current_application_settings
      end

      it 'returns them unchanged' do
        expect(described_class.reload_current_application_settings).not_to be_persisted
      end
    end
  end

  describe '.update!', :use_clean_rails_memory_store_caching do
    context 'when the settings are persisted', :request_store do
      include_context 'with settings in cache'

      it 'saves the attributes', :aggregate_failures do
        described_class.update!(max_http_response_size_limit: 50)

        expect(ApplicationSetting.current_without_cache.max_http_response_size_limit).to eq(50)
        expect(described_class.max_http_response_size_limit).to eq(50)
      end

      context 'when the row changed after the settings were cached' do
        before do
          ApplicationSetting.current_without_cache.update!(max_http_decompressed_size: 60)
        end

        it 'keeps the newer value of another attribute stored in the same column' do
          described_class.update!(max_http_response_size_limit: 50)

          expect(ApplicationSetting.current_without_cache).to have_attributes(
            max_http_response_size_limit: 50,
            max_http_decompressed_size: 60
          )
        end

        it 'returns the newer value to later reads in the same request' do
          described_class.update!(max_http_response_size_limit: 50)

          expect(described_class.max_http_decompressed_size).to eq(60)
        end
      end
    end

    context 'when the settings are read from the cache without a request store' do
      include_context 'with settings in cache'

      before do
        row = ApplicationSetting.current_without_cache
        row.update_columns(response_limits: row.response_limits.merge('max_http_decompressed_size' => 60))
      end

      it 'keeps the newer value of another attribute stored in the same column' do
        described_class.update!(max_http_response_size_limit: 50)

        expect(ApplicationSetting.current_without_cache).to have_attributes(
          max_http_response_size_limit: 50,
          max_http_decompressed_size: 60
        )
      end
    end

    context 'when an earlier update in the same request failed validation', :request_store do
      include_context 'with settings in cache'

      it 'drops the rejected value and saves the next update' do
        expect { described_class.update!(max_attachment_size: 0) }.to raise_error(ActiveRecord::RecordInvalid)

        described_class.update!(max_http_response_size_limit: 50)

        expect(ApplicationSetting.current_without_cache).to have_attributes(
          max_http_response_size_limit: 50,
          max_attachment_size: ApplicationSetting.column_defaults['max_attachment_size']
        )
      end
    end

    context 'when the settings are not persisted yet', :request_store do
      before do
        stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'true')
      end

      it 'saves them with the attributes', :aggregate_failures do
        expect { described_class.update!(max_http_response_size_limit: 50) }
          .to change { ApplicationSetting.count }.by(1)

        expect(ApplicationSetting.current_without_cache.max_http_response_size_limit).to eq(50)
      end
    end
  end

  describe '.update', :use_clean_rails_memory_store_caching, :request_store do
    include_context 'with settings in cache'

    it 'saves the attributes', :aggregate_failures do
      expect(described_class.update(max_http_response_size_limit: 50)).to be(true)

      expect(ApplicationSetting.current_without_cache.max_http_response_size_limit).to eq(50)
      expect(described_class.max_http_response_size_limit).to eq(50)
    end

    context 'when the row changed after the settings were cached' do
      before do
        ApplicationSetting.current_without_cache.update!(max_http_decompressed_size: 60)
      end

      it 'keeps the newer value of another attribute stored in the same column' do
        expect(described_class.update(max_http_response_size_limit: 50)).to be(true)

        expect(ApplicationSetting.current_without_cache).to have_attributes(
          max_http_response_size_limit: 50,
          max_http_decompressed_size: 60
        )
      end

      it 'saves a value equal to the one that was cached' do
        cached_value = described_class.max_http_decompressed_size

        expect(described_class.update(max_http_decompressed_size: cached_value)).to be(true)

        expect(ApplicationSetting.current_without_cache.max_http_decompressed_size).to eq(cached_value)
      end
    end
  end

  describe '.signup_limited?' do
    subject { described_class.signup_limited? }

    context 'when there are allowed domains' do
      before do
        stub_application_setting(domain_allowlist: ['www.gitlab.com'])
      end

      it { is_expected.to be_truthy }
    end

    context 'when there are email restrictions' do
      before do
        stub_application_setting(email_restrictions_enabled: true)
      end

      it { is_expected.to be_truthy }
    end

    context 'when the admin has to approve signups' do
      before do
        stub_application_setting(require_admin_approval_after_user_signup: true)
      end

      it { is_expected.to be_truthy }
    end

    context 'when new users are set to external' do
      before do
        stub_application_setting(user_default_external: true)
      end

      it { is_expected.to be_truthy }
    end

    context 'when there are no restrictions' do
      before do
        stub_application_setting(domain_allowlist: [], email_restrictions_enabled: false, require_admin_approval_after_user_signup: false, user_default_external: false)
      end

      it { is_expected.to be_falsey }
    end
  end

  describe '.signup_disabled?' do
    subject { described_class.signup_disabled? }

    context 'when signup is enabled' do
      before do
        stub_application_setting(signup_enabled: true)
      end

      it { is_expected.to be_falsey }
    end

    context 'when signup is disabled' do
      before do
        stub_application_setting(signup_enabled: false)
      end

      it { is_expected.to be_truthy }
    end
  end

  describe '#current_application_settings', :use_clean_rails_memory_store_caching do
    let_it_be(:organization_settings) { create(:organization_setting, restricted_visibility_levels: [Gitlab::VisibilityLevel::INTERNAL]) }

    it 'allows keys to be called directly' do
      described_class.update!(home_page_url: 'http://mydomain.com', signup_enabled: false)

      expect(described_class.home_page_url).to eq('http://mydomain.com')
      expect(described_class.signup_enabled?).to be_falsey
      expect(described_class.signup_enabled).to be_falsey
      expect(described_class.metrics_sample_interval).to be(15)
    end

    context 'when key is in ApplicationSettingFetcher' do
      it 'retrieves settings using ApplicationSettingFetcher' do
        expect(Gitlab::ApplicationSettingFetcher).to receive(:current_application_settings).and_call_original

        described_class.home_page_url
      end
    end

    context 'when key is in OrganizationSetting' do
      before do
        allow(Gitlab::ApplicationSettingFetcher).to receive(:current_application_settings).and_return(nil)
      end

      context 'and the current organization is known' do
        before do
          ::Current.organization = organization_settings.organization
        end

        it 'retrieves settings using OrganizationSetting' do
          expect(described_class.restricted_visibility_levels).to eq(organization_settings.restricted_visibility_levels)
        end
      end

      context 'and the current organization is unknown' do
        before do
          allow(Organizations::OrganizationSetting).to receive(:for).and_return(nil)
        end

        it 'raises NoMethodError' do
          expect { described_class.foo }.to raise_error(NoMethodError)
        end
      end
    end

    context 'when key is in both sources' do
      it 'for test purposes, ensure the values are different' do
        expect(
          Gitlab::ApplicationSettingFetcher.current_application_settings.restricted_visibility_levels
        ).not_to eq(organization_settings.restricted_visibility_levels)
      end

      it 'prefers ApplicationSettingFetcher' do
        expect(described_class.restricted_visibility_levels).to eq(
          Gitlab::ApplicationSettingFetcher.current_application_settings.restricted_visibility_levels
        )
      end
    end

    context 'when key is in neither' do
      context 'and the current organization is known', :with_current_organization do
        it 'raises NoMethodError' do
          expect { described_class.foo }.to raise_error(NoMethodError)
        end
      end

      context 'and the current organization is unknown' do
        it 'raises NoMethodError' do
          expect { described_class.foo }.to raise_error(NoMethodError)
        end
      end
    end
  end

  describe '#current_application_settings?' do
    subject(:settings_set) { described_class.current_application_settings? }

    before do
      # unstub, it is stubbed in spec/spec_helper.rb
      allow(described_class).to receive(:current_application_settings?).and_call_original
    end

    context 'when settings are cached in RequestStore' do
      before do
        allow(Gitlab::SafeRequestStore).to receive(:exist?).with(:current_application_settings).and_return(true)
      end

      it 'returns true' do
        expect(settings_set).to be(true)
      end
    end

    context 'when ApplicationSettingFetcher.current_application_settings? returns true' do
      before do
        allow(Gitlab::ApplicationSettingFetcher).to receive(:current_application_settings?).and_return(true)
      end

      it 'returns true' do
        expect(settings_set).to be(true)
      end
    end

    context 'when not cached and not in ApplicationSettingFetcher' do
      it 'returns false' do
        expect(settings_set).to be(false)
      end
    end
  end

  describe '.writable_application_settings', :request_store, :use_clean_rails_memory_store_caching do
    let!(:record) { create(:application_setting) }

    it 'returns the record that .current_application_settings returns' do
      expect(described_class.writable_application_settings).to be_a(ApplicationSetting)
      expect(described_class.writable_application_settings).to equal(described_class.current_application_settings)
    end
  end

  describe '.update and .update!', :request_store, :use_clean_rails_memory_store_caching do
    let!(:record) { create(:application_setting) }

    it 'persists through the writable record and expires the cache', :aggregate_failures do
      settings = described_class.writable_application_settings

      expect(described_class.update(home_page_url: 'https://example.com')).to be(true)
      expect(settings.home_page_url).to eq('https://example.com')

      expect(described_class.update!(home_page_url: 'https://other.example.com')).to be(true)
      expect(record.reload.home_page_url).to eq('https://other.example.com')

      Gitlab::SafeRequestStore.clear!

      expect(described_class.home_page_url).to eq('https://other.example.com')
    end

    it 'returns false from .update and raises from .update! on invalid attributes' do
      expect(described_class.update(home_page_url: 'not a url')).to be(false)
      expect { described_class.update!(home_page_url: 'not a url') }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
