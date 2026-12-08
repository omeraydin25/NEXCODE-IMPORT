# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Automated License Installation', feature_category: :package_registry do
  subject(:load_license) { load Rails.root.join("ee/db/fixtures/production/010_license.rb") }

  it 'executes the gitlab:license:load task' do
    expect(Rake::Task).to receive(:[]).with('gitlab:license:load').and_return(instance_double(Rake::Task, invoke: true))

    load_license
  end
end
