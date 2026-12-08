# frozen_string_literal: true

require 'rubocop_spec_helper'

require_relative '../../../../rubocop/cop/performance/gon_assignment'

RSpec.describe RuboCop::Cop::Performance::GonAssignment, feature_category: :tooling do
  it 'flags and autocorrects gon setters' do
    expect_offense(<<~RUBY)
      gon.api_version = 'v4'
      ^^^^^^^^^^^^^^^^^^^^^^ For performance, use `gon.set_variable('api_version', value)` or `gon.push` instead of `gon.api_version =`, which allocates in `Gon.method_missing` on every call.
      gon.current_user_id = current_user&.id if current_user
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ For performance, use `gon.set_variable('current_user_id', value)` or `gon.push` instead of `gon.current_user_id =`, [...]
      gon.broadcast_message_dismissal_path =
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ For performance, use `gon.set_variable('broadcast_message_dismissal_path', value)` or `gon.push` instead of `gon.broadcast_message_dismissal_path =`, [...]
        current_user ? dismissals_path : nil
      gon&.revision = Gitlab.revision
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ For performance, use `gon.set_variable('revision', value)` or `gon.push` instead of `gon.revision =`, [...]
    RUBY

    expect_correction(<<~RUBY)
      gon.set_variable('api_version', 'v4')
      gon.set_variable('current_user_id', current_user&.id) if current_user
      gon.set_variable('broadcast_message_dismissal_path', current_user ? dismissals_path : nil)
      gon&.set_variable('revision', Gitlab.revision)
    RUBY
  end

  it 'does not flag other gon calls' do
    expect_no_offenses(<<~RUBY)
      gon.set_variable('api_version', 'v4')
      gon.push(api_version: 'v4')
      gon.api_version
      gon[:api_version] = 'v4'
      gon.api_version ||= 'v4'
      gon.a, gon.b = 1, 2
      settings.api_version = 'v4'
      helper.gon.api_version = 'v4'
      api_version = 'v4'
    RUBY
  end
end
