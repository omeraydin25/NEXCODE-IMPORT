# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::IdentityMatching::ConfirmedEmailStrategy, feature_category: :value_stream_management do
  describe '#call' do
    subject(:matches) { described_class.new.call(people, Workforce::IdentityMatching::TenantUsers.new(group)) }

    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user, email: 'alex.rivera@example.com', developer_of: group) }
    let_it_be(:secondary_email) { create(:email, :confirmed, user: user, email: 'alex@example.org') }
    let_it_be(:unconfirmed_user) { create(:user, :unconfirmed, email: 'sam@example.com', developer_of: group) }
    let_it_be(:unconfirmed_email) { create(:email, user: user, email: 'alex.unconfirmed@example.org') }

    def person(external_xid, email)
      Workforce::Sync::Normalizer::Person.new(
        row_number: 1, external_xid: external_xid, email: email
      )
    end

    context 'with confirmed emails' do
      let(:people) { [person('1', 'alex.rivera@example.com'), person('2', 'alex@example.org')] }

      it 'proposes the user of a primary or a secondary email' do
        expect(matches).to eq('1' => user.id, '2' => user.id)
      end
    end

    context 'when the user stored the primary email in another case' do
      # Devise downcases the email on save, so the stored case is written directly.
      let_it_be(:mixed_case_user) do
        create(:user, developer_of: group).tap { |user| user.update_column(:email, 'Jo.Tanaka@Example.com') }
      end

      let(:people) { [person('1', 'jo.tanaka@example.com')] }

      it 'proposes the user' do
        expect(matches).to eq('1' => mixed_case_user.id)
      end
    end

    context 'with unconfirmed or unknown emails, or no email' do
      let(:people) do
        [
          person('1', 'sam@example.com'),
          person('2', 'alex.unconfirmed@example.org'),
          person('3', 'nobody@example.com'),
          person('4', nil)
        ]
      end

      it 'proposes no user' do
        expect(matches).to be_empty
      end
    end

    context 'with the confirmed email of a user outside the tenant' do
      let_it_be(:outsider) { create(:user, email: 'mia.chen@example.com') }

      let(:people) { [person('1', 'mia.chen@example.com')] }

      it 'proposes no user' do
        expect(matches).to be_empty
      end
    end
  end
end
