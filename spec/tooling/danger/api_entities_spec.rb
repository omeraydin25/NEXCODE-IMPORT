# frozen_string_literal: true

require 'rspec-parameterized'
require 'fast_spec_helper'
require 'gitlab/dangerfiles/spec_helper'

require_relative '../../../danger/plugins/api_entities'

RSpec.describe Tooling::Danger::ApiEntities, feature_category: :api do
  include_context "with dangerfile"

  let(:fake_danger) { DangerSpecHelper.fake_danger.include(described_class) }
  let(:entity) { 'lib/api/entities/user.rb' }

  subject(:api_entities) { fake_danger.new(helper: fake_helper) }

  describe '#adds_entity_field?' do
    using RSpec::Parameterized::TableSyntax

    where(:file, :lines, :result) do
      ref(:entity) | ['+  expose :foo'] | true
      ref(:entity) | ['-  expose :id', '+  expose :id, :foo'] | true
      ref(:entity) | ['-  expose :foo', '+  expose :foo, as: :bar'] | true
      ref(:entity) | ['+  expose('] | true
      ref(:entity) | ['-  expose :foo', "+  expose :foo, documentation: { type: 'String' }"] | false
      ref(:entity) | ['-  expose :foo', '+  expose :foo, if: :with_foo'] | false
      ref(:entity) | ['-  expose :foo, using: A', '+  expose :foo, using: ::API::B'] | false
      ref(:entity) | ['-  expose :id, :foo', '+  expose :id', '+  expose :foo'] | false
      ref(:entity) | ['-  expose :foo'] | false
      'ee/lib/gitlab_subscriptions/api/entities/internal/member.rb' | ['+  expose :foo'] | true
      'lib/api/vs_code/settings/entities/vs_code_setting.rb' | ['+  expose :foo'] | true
      'lib/api/users.rb' | ['+  expose :foo'] | false
    end

    with_them do
      before do
        allow(fake_helper).to receive(:all_changed_files).and_return([file])
        allow(fake_helper).to receive(:changed_lines).with(file).and_return(lines)
      end

      it { expect(api_entities.adds_entity_field?).to eq(result) }
    end
  end
end
