# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Middleware::PublicCacheCheck, feature_category: :rate_limiting do
  let(:dummy_class) do
    Class.new do
      include Gitlab::Middleware::PublicCacheCheck

      def publicly_cacheable_check(headers)
        publicly_cacheable?(headers)
      end
    end
  end

  subject(:instance) { dummy_class.new }

  describe '#publicly_cacheable?' do
    it 'returns false when headers is nil' do
      expect(instance.publicly_cacheable_check(nil)).to be false
    end

    it 'returns false when Cache-Control is not present' do
      expect(instance.publicly_cacheable_check({})).to be false
    end

    it 'returns true when Cache-Control is exactly public' do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'public' })).to be true
    end

    it 'returns true when Cache-Control contains public with other directives', :aggregate_failures do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'public, max-age=3600' })).to be true
      expect(instance.publicly_cacheable_check(
        { 'Cache-Control' => 'max-age=60, public, must-revalidate' }
      )).to be true
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 's-maxage=3600, public' })).to be true
    end

    it 'matches case-insensitively', :aggregate_failures do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'PUBLIC, max-age=3600' })).to be true
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'Public' })).to be true
    end

    it 'supports lowercase cache-control header' do
      expect(instance.publicly_cacheable_check({ 'cache-control' => 'public, max-age=3600' })).to be true
    end

    it 'supports array header values' do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => ['max-age=3600', 'public'] })).to be true
    end

    it 'returns false when Cache-Control does not include public', :aggregate_failures do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'private' })).to be false
      expect(instance.publicly_cacheable_check(
        { 'Cache-Control' => 'max-age=0, private, must-revalidate' }
      )).to be false
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'no-cache, no-store' })).to be false
    end

    it 'does not match substrings containing public', :aggregate_failures do
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'not-public' })).to be false
      expect(instance.publicly_cacheable_check({ 'Cache-Control' => 'public_key' })).to be false
    end
  end
end
