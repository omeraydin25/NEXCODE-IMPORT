# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Users::ReservedAiUsernameValidator, feature_category: :user_profile do
  using RSpec::Parameterized::TableSyntax

  subject(:validator) { described_class.new }

  let(:error_message) do
    "starting with 'duo-', 'duo_', 'ai-' or 'ai_' is reserved for GitLab AI entities. Please choose a different name."
  end

  describe '#validate' do
    where(:username, :valid) do
      'duo-test'      | false
      'dUo-Agent'     | false
      'DUO-Test'      | false
      'duo_test'      | false
      'ai-assistant'  | false
      'Ai-Bot'        | false
      'aI-Helper'     | false
      'ai_helper'     | false
      'duotest'       | true
      'aiassistant'   | true
      'duo'           | true
      'ai'            | true
      'myduo-test'    | true
      'myai-bot'      | true
      'testduo'       | true
      'validuser'     | true
      'test-user'     | true
    end

    with_them do
      context 'with a regular user' do
        let(:record) { build(:user, username: username) }

        it 'validates the username prefix' do
          validator.validate(record)

          expect(record.errors[:username]).to eq(valid ? [] : [error_message])
        end
      end

      context 'with a project bot (user-created)' do
        let(:record) { build(:user, username: username, user_type: :project_bot) }

        it 'validates the username prefix' do
          validator.validate(record)

          expect(record.errors[:username]).to eq(valid ? [] : [error_message])
        end
      end

      context 'with an internal user' do
        let(:record) { build(:user, username: username, user_type: :alert_bot) }

        it 'allows reserved prefixes' do
          validator.validate(record)

          expect(record.errors[:username]).to be_empty
        end
      end
    end

    context 'when skip_ai_prefix_validation is set' do
      let(:record) { build(:user, username: 'duo-test') }

      it 'allows reserved prefixes' do
        record.skip_ai_prefix_validation = true

        validator.validate(record)

        expect(record.errors[:username]).to be_empty
      end
    end
  end
end
