# frozen_string_literal: true

module Gitlab
  module Instrumentation
    # Raises in specs when a Redis command or option is newer than MIN_REDIS_VERSION. CI runs a newer Redis, so
    # these would otherwise only fail in production. See https://gitlab.com/gitlab-org/gitlab/-/work_items/643395.
    module RedisVersionValidator
      MIN_REDIS_VERSION = Gem::Version.new('6.0')

      # From the `since` field in https://github.com/redis/redis/tree/7.4.2/src/commands. Subcommands are left out.
      COMMANDS = {
        'BLMOVE' => '6.2', 'BLMPOP' => '7.0', 'BZMPOP' => '7.0', 'COPY' => '6.2', 'EVALSHA_RO' => '7.0',
        'EVAL_RO' => '7.0', 'EXPIRETIME' => '7.0', 'FAILOVER' => '6.2', 'FCALL' => '7.0', 'FCALL_RO' => '7.0',
        'FUNCTION' => '7.0', 'GEOSEARCH' => '6.2', 'GEOSEARCHSTORE' => '6.2', 'GETDEL' => '6.2', 'GETEX' => '6.2',
        'HEXPIRE' => '7.4', 'HEXPIREAT' => '7.4', 'HEXPIRETIME' => '7.4', 'HPERSIST' => '7.4', 'HPEXPIRE' => '7.4',
        'HPEXPIREAT' => '7.4', 'HPEXPIRETIME' => '7.4', 'HPTTL' => '7.4', 'HRANDFIELD' => '6.2', 'HTTL' => '7.4',
        'LCS' => '7.0', 'LMOVE' => '6.2', 'LMPOP' => '7.0', 'PEXPIRETIME' => '7.0', 'RESET' => '6.2',
        'SINTERCARD' => '7.0', 'SMISMEMBER' => '6.2', 'SORT_RO' => '7.0', 'SPUBLISH' => '7.0', 'SSUBSCRIBE' => '7.0',
        'SUNSUBSCRIBE' => '7.0', 'WAITAOF' => '7.2', 'XAUTOCLAIM' => '6.2', 'ZDIFF' => '6.2', 'ZDIFFSTORE' => '6.2',
        'ZINTER' => '6.2', 'ZINTERCARD' => '7.0', 'ZMPOP' => '7.0', 'ZMSCORE' => '6.2', 'ZRANDMEMBER' => '6.2',
        'ZRANGESTORE' => '6.2', 'ZUNION' => '6.2'
      }.freeze

      EXPIRE_OPTIONS = { since: '7.0', from: 3, tokens: %w[NX XX GT LT] }.freeze

      # Newer options of commands GitLab uses. `from` is the first argument that can be an option, so a key or value
      # with the same name is not mistaken for one. Without `tokens`, any argument from there on is newer.
      OPTIONS = {
        'EXPIRE' => EXPIRE_OPTIONS,
        'EXPIREAT' => EXPIRE_OPTIONS,
        'PEXPIRE' => EXPIRE_OPTIONS,
        'PEXPIREAT' => EXPIRE_OPTIONS,
        'FLUSHALL' => { since: '6.2', from: 1, tokens: %w[SYNC] },
        'FLUSHDB' => { since: '6.2', from: 1, tokens: %w[SYNC] },
        'LPOP' => { since: '6.2', from: 2 },
        'RPOP' => { since: '6.2', from: 2 },
        'SET' => { since: '6.2', from: 3, tokens: %w[GET EXAT PXAT] },
        'ZADD' => { since: '6.2', from: 2, tokens: %w[GT LT], leading: %w[NX XX GT LT CH INCR] },
        'ZRANGE' => { since: '6.2', from: 4, tokens: %w[BYSCORE BYLEX REV LIMIT] }
      }.freeze

      # Callers allowed to use newer commands. Move each one to Gitlab::Redis::Compat before its gate is on by default.
      ALLOWED_CALLERS = {
        'ee/lib/anti_abuse/identity_verification/arkose_fail_open.rb' => 'GitLab.com only',
        'lib/banzai/filter/diagram_proxy_post_filter.rb' => 'diagram proxy setting, opt-in',
        'lib/gitlab/ci/redundant_pipelines/candidate_cache/store.rb' => 'ci_redundant_pipeline_candidates_cache flag',
        'lib/gitlab/collaborative_editing/document_store.rb' => 'wiki_collaborative_editing flag',
        'lib/gitlab/repositories/rebuildable_set_cache.rb' => 'ref_cache_with_rebuild_queue flag'
      }.freeze

      # Frames skipped when finding the caller: Redis wrappers, gems, and the Redis middleware in spec_helper.rb.
      SKIPPED_PATHS = %w[
        lib/gitlab/instrumentation/ lib/gitlab/redis/ lib/gitlab/patch/ vendor/ gems/ spec/spec_helper.rb
      ].freeze
      SPEC_PATHS = %w[spec/ ee/spec/].freeze

      LUA_CALL = /redis\.p?call\(\s*['"](\w+)['"]/i
      LUA_STRING = /['"](\w+)['"]/

      # Not a StandardError, so Redis Cluster pipelines can't wrap it, and `rescue => e` in app code can't hide it.
      UnsupportedCommandError = Class.new(Exception) # rubocop:disable Lint/InheritException -- see above

      class << self
        def validate!(commands)
          return unless Rails.env.test?

          newer = commands.flat_map { |command| newer_commands(command) }
          return if newer.empty?

          caller_path = find_caller_path
          return if caller_path && allowed?(caller_path)

          raise UnsupportedCommandError,
            "#{newer.uniq.join(', ')} needs a Redis version newer than #{MIN_REDIS_VERSION}, " \
              "called from #{caller_path || 'unknown'}. Use Gitlab::Redis::Compat instead. " \
              "See https://gitlab.com/gitlab-org/gitlab/-/work_items/643395"
        end

        # @param command [Array] a command as sent by redis-client, for example `["expire", "key", 60, "NX"]`
        # @return [Array<String>] a description of each command or option newer than MIN_REDIS_VERSION
        def newer_commands(command)
          args = command.flatten
          name = args.first.to_s.upcase
          found = [newer_command(name), newer_option(name, args)].compact
          found.concat(newer_lua_commands(args[1].to_s)) if name == 'EVAL'
          found
        end

        private

        def newer_command(name)
          since = COMMANDS[name]
          "#{name} (#{since})" if newer?(since)
        end

        def newer_option(name, args)
          option = OPTIONS[name]
          return unless option && newer?(option[:since])

          candidates = args.drop(option[:from]).map { |arg| arg.to_s.upcase }
          candidates = candidates.take_while { |arg| option[:leading].include?(arg) } if option[:leading]
          found = option[:tokens] ? candidates.find { |arg| option[:tokens].include?(arg) } : candidates.first
          "#{name} #{option[:tokens] ? found : 'with an extra argument'} (#{option[:since]})" if found
        end

        # @note Lua arguments are often variables, so only quoted option names are found.
        def newer_lua_commands(script)
          script.to_enum(:scan, LUA_CALL).flat_map do
            match = Regexp.last_match
            name = match[1].upcase
            rest = lua_call_arguments(script, match.end(0))
            option = OPTIONS[name]
            found = [newer_command(name)]

            if option && option[:tokens] && newer?(option[:since])
              token = rest.scan(LUA_STRING).flatten.map(&:upcase).find { |arg| option[:tokens].include?(arg) }
              found << "#{name} #{token} (#{option[:since]})" if token
            end

            found.compact.map { |desc| "#{desc} in Lua" }
          end
        end

        # @return [String] the rest of the call, up to its closing parenthesis
        def lua_call_arguments(script, start)
          depth = 1
          index = start

          while index < script.length && depth > 0
            depth += 1 if script[index] == '('
            depth -= 1 if script[index] == ')'
            index += 1
          end

          script[start...index]
        end

        def newer?(since)
          since && Gem::Version.new(since) > MIN_REDIS_VERSION
        end

        def allowed?(path)
          path.start_with?(*SPEC_PATHS) || ALLOWED_CALLERS.key?(path)
        end

        def find_caller_path
          root = Rails.root.to_s

          caller_locations.each do |location|
            path = location.absolute_path || location.path
            next unless path.start_with?(root)

            relative = path.delete_prefix(root).delete_prefix('/')
            return relative unless relative.start_with?(*SKIPPED_PATHS)
          end

          nil
        end
      end
    end
  end
end
