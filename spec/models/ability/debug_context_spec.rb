# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ability::DebugContext, :do_not_mock_admin_mode_setting, feature_category: :system_access do
  let_it_be(:admin) { create(:admin) }
  let_it_be(:other_admin) { create(:admin) }
  let_it_be(:user) { create(:user) }

  let(:out) { StringIO.new }
  let(:output) { out.string }
  let(:debug_ability) { :admin_all_resources }

  def debug(as_user)
    Ability.debug(as_user, debug_ability, out: out)
  end

  describe '.run' do
    context 'when not in a Rails console' do
      it 'raises' do
        expect { described_class.run { :unreachable } }
          .to raise_error(described_class::Error, /only available in a Rails console/)
      end
    end

    context 'when in a Rails console' do
      before do
        allow(Gitlab::Runtime).to receive(:console?).and_return(true)
      end

      it 'returns the value of the block' do
        expect(described_class.run { :result }).to eq(:result)
      end

      it 'treats administrators as in admin mode by default, as a console does', :aggregate_failures do
        stub_application_setting(admin_mode: true)

        described_class.run do
          expect(debug(admin)).to be(true)
        end

        expect(output).not_to include('Ability debug context')
      end

      context 'with admin_mode_required' do
        it 'denies administrators who are not in admin mode', :aggregate_failures do
          described_class.run(admin_mode_required: true) do
            expect(debug(admin)).to be(false)
          end

          expect(output).to start_with(
            "\n######## Ability debug context: admin_mode_required=on, admin_mode=none ########"
          )
        end

        it 'allows administrators when the setting is off' do
          described_class.run(admin_mode_required: false) do
            expect(debug(admin)).to be(true)
          end
        end

        it 'still denies regular users', :aggregate_failures do
          described_class.run(admin_mode_required: true, admin_mode: user) do
            expect(debug(user)).to be(false)
          end
        end
      end

      context 'with admin_mode' do
        it 'allows only the given administrators', :aggregate_failures do
          described_class.run(admin_mode_required: true, admin_mode: admin) do
            expect(debug(admin)).to be(true)
            expect(debug(other_admin)).to be(false)
          end

          expect(output).to include("admin_mode_required=on, admin_mode=[@#{admin.username}]")
        end

        it 'accepts several users', :aggregate_failures do
          described_class.run(admin_mode_required: true, admin_mode: [admin, other_admin]) do
            expect(debug(admin)).to be(true)
            expect(debug(other_admin)).to be(true)
          end

          expect(output).to include("admin_mode=[@#{admin.username}, @#{other_admin.username}]")
        end

        it 'allows several calls in one context', :aggregate_failures do
          described_class.run(admin_mode_required: true) do
            expect(debug(admin)).to be(false)
            expect(debug(user)).to be(false)
          end

          expect(output.scan('Ability debug context').size).to eq(2)
        end
      end

      context 'with nested contexts' do
        it 'raises' do
          described_class.run do
            expect { described_class.run { :unreachable } }
              .to raise_error(described_class::Error, 'Ability.debug_context cannot be nested')
          end
        end
      end

      context 'when restoring state' do
        it 'restores the application setting and request store', :aggregate_failures do
          settings_before = Gitlab::CurrentSettings.admin_mode

          described_class.run(admin_mode_required: !settings_before) do
            expect(Gitlab::CurrentSettings.admin_mode).to eq(!settings_before)
          end

          expect(Gitlab::CurrentSettings.admin_mode).to eq(settings_before)
          expect(RequestStore).not_to be_active
        end

        it 'restores state when the block raises', :aggregate_failures do
          settings_before = Gitlab::CurrentSettings.admin_mode

          expect { described_class.run(admin_mode_required: true) { raise 'boom' } }.to raise_error('boom')

          expect(Gitlab::CurrentSettings.admin_mode).to eq(settings_before)
          expect(RequestStore).not_to be_active
        end

        it 'raises and restores state when the admin_mode setting cannot be overridden', :aggregate_failures do
          allow(Gitlab::CurrentSettings).to receive(:admin_mode).and_return(false)

          expect { described_class.run(admin_mode_required: true) { :unreachable } }
            .to raise_error(described_class::Error, /admin_mode setting/)
          expect(RequestStore).not_to be_active
        end

        it 'raises when admin mode cannot be overridden for a user' do
          allow_next_instance_of(Gitlab::Auth::CurrentUserMode) do |current_user_mode|
            allow(current_user_mode).to receive(:admin_mode?).and_return(true)
          end

          expect { described_class.run(admin_mode_required: true) { debug(admin) } }
            .to raise_error(described_class::Error, /override admin mode/)
        end

        it 'does not allow saving the simulated settings' do
          described_class.run(admin_mode_required: true) do
            expect { Gitlab::CurrentSettings.update!(admin_mode: false) }.to raise_error(ActiveRecord::ReadOnlyRecord)
          end
        end

        it 'keeps cached results from leaking into or out of the context', :request_store, :aggregate_failures do
          expect(Ability.allowed?(admin, debug_ability)).to be(true)

          described_class.run(admin_mode_required: true) do
            expect(Ability.debug(admin, debug_ability, out: out, cache: true)).to be(false)
          end

          expect(Ability.allowed?(admin, debug_ability)).to be(true)
        end

        it 'keeps an already active request store and its entries', :request_store, :aggregate_failures do
          Gitlab::SafeRequestStore[:kept] = :value
          settings = Gitlab::CurrentSettings.current_application_settings

          described_class.run(admin_mode_required: true) { :ignored }

          expect(RequestStore).to be_active
          expect(Gitlab::SafeRequestStore[:kept]).to eq(:value)
          expect(Gitlab::CurrentSettings.current_application_settings).to equal(settings)
        end
      end
    end
  end
end
