# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/gitlab/domain_code_in_lib'

RSpec.describe RuboCop::Cop::Gitlab::DomainCodeInLib, feature_category: :tooling do
  let(:msg) do
    'Define domain code under `app/` or `ee/app/`, not `lib/`. ' \
      'See https://gitlab.com/gitlab-org/gitlab/-/work_items/640120.'
  end

  it 'flags the outermost definition, not the ones nested inside it' do
    expect_offense(<<~RUBY, msg: msg)
      module Onboarding
             ^^^^^^^^^^ %{msg}
        module FeatureLibrary
          class Catalog
          end
        end
      end
    RUBY
  end

  it 'flags a definition in compact style' do
    expect_offense(<<~RUBY, msg: msg)
      class Onboarding::FeatureLibrary::Catalog
            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ %{msg}
      end
    RUBY
  end

  it 'flags an EE extension' do
    expect_offense(<<~RUBY, msg: msg)
      module EE
             ^^ %{msg}
        module Onboarding
        end
      end
    RUBY
  end

  it 'flags only the first of several top-level definitions' do
    expect_offense(<<~RUBY, msg: msg)
      module Onboarding
             ^^^^^^^^^^ %{msg}
      end

      class Onboarding::Catalog
      end
    RUBY
  end

  it 'does not flag a file without a class or module' do
    expect_no_offenses(<<~RUBY)
      require 'json'
    RUBY
  end

  it 'does not flag an empty file' do
    expect_no_offenses('')
  end
end
