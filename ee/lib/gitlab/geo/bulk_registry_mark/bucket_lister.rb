# frozen_string_literal: true

module Gitlab
  module Geo
    module BulkRegistryMark
      # Lists object keys and sizes from an S3 bucket with ListObjects (V1), which is the
      # one piece of the bulk mark that Geo has no code for.
      class BucketLister
        PAGE_SIZE = 1000

        attr_reader :request_count, :request_seconds

        # @param [Fog::Storage] storage an S3 connection
        # @param [String] bucket the bucket name
        def initialize(storage:, bucket:)
          @storage = storage
          @bucket = bucket
          @request_count = 0
          @request_seconds = 0.0
          @lock = Mutex.new
        end

        # @param [String] prefix list keys that start with it
        # @param [Array<String>] skip_prefixes prefixes ending in "/" to jump past, for example
        #   the folders of projects that are listed separately
        # @param [String, nil] start_after list keys after this one
        # @param [String, nil] stop_before stop at the first key at or after this one
        # @return [Hash{String => Integer}] object size by key
        def list(prefix, skip_prefixes: [], start_after: nil, stop_before: nil)
          unless skip_prefixes.all? { |skip_prefix| skip_prefix.end_with?('/') }
            raise ArgumentError, 'skip_prefixes must end with "/"'
          end

          listed = {}
          marker = start_after

          loop do
            body = get_page(prefix, marker)
            contents = body['Contents'] || []
            next_marker = nil

            contents.each do |object|
              key = object['Key']
              return listed if stop_before && key >= stop_before

              skip = skip_prefixes.find { |skip_prefix| key.start_with?(skip_prefix) }
              # "0" sorts right after "/", so a marker of "<prefix without slash>0" is past the whole folder
              if skip
                next_marker = "#{skip.delete_suffix('/')}0"
                break
              end

              listed[key] = object['Size'].to_i
            end

            break if contents.empty?
            break unless next_marker || body['IsTruncated']

            marker = next_marker || contents.last['Key']
          end

          listed
        end

        private

        attr_reader :storage, :bucket, :lock

        def get_page(prefix, marker)
          params = { 'prefix' => prefix, 'max-keys' => PAGE_SIZE }
          params['marker'] = marker if marker

          body = nil
          seconds = Benchmark.realtime { body = storage.get_bucket(bucket, params).body }
          lock.synchronize do
            @request_count += 1
            @request_seconds += seconds
          end

          body
        end
      end
    end
  end
end
