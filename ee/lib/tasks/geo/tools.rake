# frozen_string_literal: true

# SPIKE (gitlab-org/gitlab#602803): thin CLI over Gitlab::Geo::Tools and Geo::BulkRegistryMarkService.
# `cleanup_check` is read-only; the other tasks are dry-run unless DRY_RUN=false. The logic lives in
# those classes so it can also be run from a Rails console without invoking rake.
namespace :geo do
  namespace :tools do
    # Validated here rather than in the resolution so a bad value can never reach a query, and
    # so the console path stays explicit (Resolutions.for(..., min_retry_count: 10)) instead of
    # reading ENV from the model layer.
    parse_env_integer = ->(name, allow_zero: false) do
      raw = ENV[name].presence
      next nil unless raw

      value = Integer(raw, exception: false)
      valid = value && (allow_zero ? value >= 0 : value > 0)
      expected = allow_zero ? 'a non-negative integer' : 'a positive integer'

      abort "#{name} must be #{expected}, got: #{raw.inspect}" unless valid

      value
    end

    # Rejected here, with the valid list, so a typo can never silently mean "destroy nothing extra"
    # or reach the resolution.
    parse_env_types = -> do
      raw = ENV['TYPES'].presence
      next nil unless raw

      types = raw.split(',').map(&:strip).compact_blank.uniq
      valid = Geo::Tools::Resolutions::MissingFileRules.type_names
      unknown = types - valid

      abort "TYPES contains unknown types: #{unknown.join(', ')}. Valid types: #{valid.join(', ')}" if unknown.any?

      types
    end

    desc 'GitLab | Geo | Tools | Scan for known Geo replication errors and recommend fixes ' \
      '(pass a key to check one error only; FORMAT=json for machine-readable output)'
    task :cleanup_check, [:key] => :gitlab_environment do |_task, args|
      key = args[:key]
      # 0 means "no retry-count gate", which matches the manual procedure in the docs: it
      # leaves the per-record storage check as the only guard before a record is a candidate.
      min_retry_count = parse_env_integer.call('MIN_RETRY_COUNT', allow_zero: true)
      output_format = ENV['FORMAT'].presence&.strip || 'text'

      known_error = nil

      if key.present?
        known_error = Geo::Tools::KnownErrors.find(key, min_retry_count: min_retry_count)

        abort "Unknown error key: #{key}" unless known_error
      end

      begin
        Gitlab::Geo::Tools.cleanup_check(known_error, output_format: output_format,
          min_retry_count: min_retry_count)
      rescue Gitlab::Geo::Tools::UnsupportedFormatError => ufe
        abort ufe.message
      end
    end

    desc 'GitLab | Geo | Tools | Resolve a known Geo error by key (DRY_RUN=true by default)'
    task :resolve, [:key] => :gitlab_environment do |_task, args|
      key = args[:key]
      min_retry_count = parse_env_integer.call('MIN_RETRY_COUNT', allow_zero: true)
      # Only resolve writes a recovery dump, so only resolve takes the override. Where it lands is
      # checked before anything is destroyed, not here, so a console caller gets the same guard.
      known_error = Geo::Tools::KnownErrors.find(
        key,
        min_retry_count: min_retry_count,
        recovery_dump_dir: ENV['RECOVERY_DUMP_DIR'].presence,
        types: parse_env_types.call
      )

      abort "Unknown error key: #{key}" unless known_error

      limit = parse_env_integer.call('LIMIT')

      Gitlab::Geo::Tools.resolve(
        known_error,
        dry_run: ENV['DRY_RUN'] != 'false',
        limit: limit
      )
    end

    desc 'GitLab | Geo | Tools | Mark object storage registries as synced and verified from a bucket listing ' \
      '(DRY_RUN=true by default)'
    task mark_object_storage_registries_synced: :gitlab_environment do
      abort 'GitLab Geo is not supported with this license' unless Gitlab::Geo.license_allows?

      write = ENV['DRY_RUN'] == 'false'
      match_all_rows = Gitlab::Utils.to_boolean(ENV['MATCH_ALL_ROWS'], default: false)
      abort 'MATCH_ALL_ROWS is read-only and cannot be combined with DRY_RUN=false' if write && match_all_rows

      geo_node_name = ENV['GEO_NODE_NAME'].presence || abort('Set GEO_NODE_NAME to the name of this secondary site')

      # The cutoff guards against ids reused after a failover, so a time read in the server's own zone is refused
      cutoff_value = ENV['CUTOFF'].to_s.strip
      unless cutoff_value.match?(/(z|[+-]\d{2}(:?\d{2})?)\z/i)
        abort 'Set CUTOFF to an ISO 8601 time with a zone, for example 2026-11-01T10:00:00Z'
      end

      cutoff = begin
        Time.iso8601(cutoff_value)
      rescue ArgumentError
        abort "CUTOFF is not an ISO 8601 time: #{cutoff_value}"
      end
      abort "CUTOFF is in the future: #{cutoff_value}" if cutoff.future?

      shard_count = parse_env_integer.call('SHARD_COUNT') || 1
      shard_index = parse_env_integer.call('SHARD_INDEX', allow_zero: true) || 0
      abort "SHARD_INDEX must be below SHARD_COUNT (#{shard_count}), got: #{shard_index}" if shard_index >= shard_count

      data_types = ENV.fetch('DATA_TYPES', Gitlab::Geo::BulkRegistryMark::DATA_TYPES.keys.join(','))
        .split(',').map(&:strip).reject(&:empty?)

      service = Geo::BulkRegistryMarkService.new(
        geo_node_name: geo_node_name,
        data_types: data_types,
        cutoff: cutoff,
        shard_index: shard_index,
        shard_count: shard_count,
        write: write,
        match_all_rows: match_all_rows
      )

      begin
        service.execute
      rescue StandardError => e
        service.result[:error] = "#{e.class}: #{e.message}"
        raise
      ensure
        puts "RESULT #{Gitlab::Json.generate(service.result)}"
      end
    end
  end
end
