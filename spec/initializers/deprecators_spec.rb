# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'deprecators', feature_category: :database do
  it 'registers the ClickHouse client deprecator' do
    expect(Rails.application.deprecators[:click_house_client]).to be(ClickHouse::Client::QueryBuilder::DEPRECATOR)
  end
end
