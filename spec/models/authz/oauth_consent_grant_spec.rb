# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Authz::OauthConsentGrant, feature_category: :permissions do
  describe 'associations' do
    it { is_expected.to belong_to(:organization).required }
    it { is_expected.to belong_to(:user).required }
    it { is_expected.to belong_to(:application).class_name('Authn::OauthApplication').required }
    it { is_expected.to have_many(:oauth_consent_grant_granular_scopes).autosave(true) }
    it { is_expected.to have_many(:granular_scopes).through(:oauth_consent_grant_granular_scopes) }
  end

  describe 'sharding key' do
    let_it_be(:user) { create(:user) }

    subject { build(:oauth_consent_grant, user: user, organization_id: nil) }

    it { is_expected.to populate_sharding_key(:organization_id).with(user.organization_id) }
  end

  describe 'enums' do
    it { is_expected.to define_enum_for(:status).with_values(authorized: 0, revoked: 1) }

    it 'defines the source enum' do
      is_expected.to define_enum_for(:source)
        .with_values(doorkeeper: 0, iam_consent: 1, trusted_auto_grant: 2, duo_session: 3)
    end
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:status) }
    it { is_expected.to validate_presence_of(:source) }
  end

  describe '.for_user_and_application' do
    let_it_be(:user) { create(:user) }
    let_it_be(:application) { create(:oauth_application) }
    let_it_be(:authorized_grant) { create(:oauth_consent_grant, user: user, application: application) }
    let_it_be(:revoked_grant) { create(:oauth_consent_grant, :revoked, user: user, application: application) }

    before_all do
      create(:oauth_consent_grant, user: user)
      create(:oauth_consent_grant, application: application)
    end

    it 'returns the grants of the user and application regardless of status' do
      expect(described_class.for_user_and_application(user.id, application.id))
        .to contain_exactly(authorized_grant, revoked_grant)
    end
  end

  describe 'application scopes' do
    let_it_be(:application) { create(:oauth_application) }
    let_it_be(:grant) { create(:oauth_consent_grant, application: application) }
    let_it_be(:later_grant) { create(:oauth_consent_grant, application: application) }
    let_it_be(:revoked_grant) { create(:oauth_consent_grant, :revoked, application: application) }
    let_it_be(:duo_session_grant) { create(:oauth_consent_grant, application: application, source: :duo_session) }
    let_it_be(:other_application_grant) { create(:oauth_consent_grant) }

    describe '.for_application' do
      it 'returns the grants of the application regardless of status and source' do
        expect(described_class.for_application(application.id))
          .to contain_exactly(grant, later_grant, revoked_grant, duo_session_grant)
      end
    end

    describe '.active' do
      it 'returns the authorized grants that are not per-session' do
        expect(described_class.active).to contain_exactly(grant, later_grant, other_application_grant)
      end
    end

    describe '.id_greater_than' do
      it 'returns the grants after the given ID' do
        expect(described_class.for_application(application.id).id_greater_than(grant.id))
          .to contain_exactly(later_grant, revoked_grant, duo_session_grant)
      end
    end
  end

  describe '.lock_for_update' do
    it 'locks the selected rows' do
      expect(described_class.lock_for_update.to_sql).to end_with('FOR UPDATE')
    end
  end

  describe '.preload_granular_scopes' do
    let_it_be(:grant) do
      create(:oauth_consent_grant, boundary: Authz::Boundary.for(:instance), permissions: :create_member_role)
    end

    it 'preloads the copied scopes' do
      preloaded = described_class.preload_granular_scopes.find(grant.id)

      expect(preloaded.association(:granular_scopes)).to be_loaded
    end
  end

  describe '.active_for_user_and_application' do
    let_it_be(:user) { create(:user) }
    let_it_be(:application) { create(:oauth_application) }

    before_all do
      create(:oauth_consent_grant, :revoked, user: user, application: application)
      create(:oauth_consent_grant, user: user, application: application, source: :duo_session)
    end

    subject(:active_grant) { described_class.active_for_user_and_application(user.id, application.id) }

    it { is_expected.to be_nil }

    context 'with an authorized grant' do
      let_it_be(:authorized_grant) { create(:oauth_consent_grant, user: user, application: application) }

      it { is_expected.to eq(authorized_grant) }
    end
  end

  describe 'active grant uniqueness' do
    let_it_be(:user) { create(:user) }
    let_it_be(:application) { create(:oauth_application) }

    let!(:grant) { create(:oauth_consent_grant, user: user, application: application) }

    it 'rejects a second authorized grant for the same user and application' do
      expect { create(:oauth_consent_grant, user: user, application: application) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'allows a new authorized grant once the existing one is revoked' do
      grant.revoked!

      expect { create(:oauth_consent_grant, user: user, application: application) }.not_to raise_error
    end

    it 'allows another authorized grant for the same user and another application' do
      expect { create(:oauth_consent_grant, user: user) }.not_to raise_error
    end

    it 'allows multiple authorized duo_session grants for the same user and application' do
      create(:oauth_consent_grant, user: user, application: application, source: :duo_session)

      expect { create(:oauth_consent_grant, user: user, application: application, source: :duo_session) }
        .not_to raise_error
    end
  end
end
