# frozen_string_literal: true

require 'rubocop_spec_helper'

require_relative '../../../../rubocop/cop/rspec/locale_mocking'

RSpec.describe RuboCop::Cop::RSpec::LocaleMocking, feature_category: :tooling do
  it 'registers an offense for stubbing I18n.locale' do
    expect_offense(<<~RUBY)
      allow(I18n).to receive(:locale).and_return('en')
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Don't stub the locale, use `Gitlab::I18n.with_locale` instead.
    RUBY
  end

  it 'registers an offense for stubbing Gitlab::I18n.locale' do
    expect_offense(<<~RUBY)
      allow(Gitlab::I18n).to receive(:locale).and_return(:de)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Don't stub the locale, use `Gitlab::I18n.with_locale` instead.
    RUBY
  end

  it 'registers an offense for a top-level constant without a return value' do
    expect_offense(<<~RUBY)
      allow(::I18n).to receive(:locale)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Don't stub the locale, use `Gitlab::I18n.with_locale` instead.
    RUBY
  end

  it 'registers an offense for stubbing top-level Gitlab::I18n.locale with a block' do
    expect_offense(<<~RUBY)
      allow(::Gitlab::I18n).to receive(:locale) { :en }
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Don't stub the locale, use `Gitlab::I18n.with_locale` instead.
    RUBY
  end

  it 'does not register an offense for other I18n methods' do
    expect_no_offenses(<<~RUBY)
      allow(I18n).to receive(:t).and_return('text')
    RUBY
  end

  it 'does not register an offense for locale on other objects' do
    expect_no_offenses(<<~RUBY)
      allow(user).to receive(:locale).and_return('en')
    RUBY
  end

  it 'does not register an offense for Gitlab::I18n.with_locale' do
    expect_no_offenses(<<~RUBY)
      Gitlab::I18n.with_locale(:en) { run }
    RUBY
  end
end
