# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "projects/security/dast_scanner_profiles/new", feature_category: :dynamic_application_security_testing do
  let(:project) { build_stubbed(:project) }

  before do
    assign(:project, project)
    render
  end

  it 'renders Vue app root' do
    expect(rendered).to have_selector('.js-dast-scanner-profile-form')
  end

  it 'passes project\'s full path' do
    expect(rendered).to include project.path_with_namespace
  end

  it 'passes DAST profiles library URL' do
    expect(rendered).to include '/security/configuration/profile_library#scanner-profiles'
  end
end
