# frozen_string_literal: true

require 'digest'
require 'json'
require 'net/http'
require 'open3'
require_relative '../../../lib/gitlab/database/pg_ash/psql_script'

module Tooling
  # Copies a pg_ash release into db/pg_ash and records where it came from, as uncommitted changes for a merge
  # request. Every check runs before the first write, so a failed check leaves the tree as it was.
  class PgAshVendor
    Error = Class.new(StandardError)

    UPSTREAM_URL = 'https://github.com/NikolayS/pg_ash.git'
    RELEASE_API_URL = 'https://api.github.com/repos/NikolayS/pg_ash/releases/tags/%<tag>s'

    SCRIPT_PATH = 'db/pg_ash/sql/ash-install.sql'
    LICENSE_PATH = 'db/pg_ash/LICENSE'
    README_PATH = 'db/pg_ash/README.md'
    CONSTANT_PATH = 'lib/gitlab/database/pg_ash.rb'
    TARGET_PATHS = [SCRIPT_PATH, LICENSE_PATH, README_PATH, CONSTANT_PATH].freeze

    # The installer stamps its version in three places, and they must agree.
    VERSION_STAMPS = [
      /^\s+version\s+text not null default '([^']+)',$/,
      /^update ash\.config set version = '([^']+)' where singleton;$/,
      /^alter table ash\.config alter column version set default '([^']+)';$/
    ].freeze

    PINNED_LINE = /^- \*\*Pinned (?:commit|tag):\*\* .+$/
    VERSION_LINE = /^- \*\*Version:\*\* .+$/
    CONSTANT_LINE = /^      VENDORED_VERSION = '[^']+'$/

    # The release notes give the checksum next to the path it belongs to, for example
    # "`\i sql/ash-install.sql` (SHA-256: `d857...`)".
    PUBLISHED_CHECKSUM = %r{[\s`]sql/ash-install\.sql`\s*\(SHA-256:\s*`(\h{64})`\)}

    # @param body [String] the release notes
    # @return [String, nil] the SHA-256 published for sql/ash-install.sql
    def self.checksum_from_release_notes(body)
      body.to_s[PUBLISHED_CHECKSUM, 1]&.downcase
    end

    # @param tag [String]
    # @return [String, nil] the SHA-256 the release notes publish for sql/ash-install.sql, nil when they publish none
    # @raise [Error] when the release notes cannot be read
    def self.published_checksum(tag)
      response = Net::HTTP.get_response(URI(format(RELEASE_API_URL, tag: tag)))
      raise Error, "HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      checksum_from_release_notes(JSON.parse(response.body)['body']) # rubocop:disable Gitlab/Json -- runs without Rails
    rescue StandardError => e
      raise Error, "Could not read the release notes of #{tag}: #{e.message}"
    end

    # @param tag [String] the upstream release tag, such as v2.0-rc3
    # @param upstream [String] a clone of the upstream repository that has the tag
    # @param root [String] the GitLab repository root
    # @param published_checksum [String, nil] the SHA-256 the release notes publish for sql/ash-install.sql
    # @param require_published_checksum [Boolean] false to vendor without checking a published SHA-256
    def initialize(tag:, upstream:, root:, published_checksum:, require_published_checksum: true)
      @tag = tag
      @upstream = upstream
      @root = root
      @published_checksum = published_checksum
      @require_published_checksum = require_published_checksum
    end

    # @return [Hash] what was vendored: tag, commit, date, version, sha256, checksum_verified
    # @raise [Error] when a check fails, before anything is written
    def execute
      commit = git(upstream, 'rev-parse', '--verify', "refs/tags/#{tag}^{commit}")
      script = blob(commit, 'sql/ash-install.sql')
      license = blob(commit, 'LICENSE')
      date = git(upstream, 'show', '--no-patch', '--format=%cs', commit)
      version = stamped_version(script)
      sha256 = Digest::SHA256.hexdigest(script)

      check_release(version, sha256)
      check_script(script)
      check_clean_targets

      readme = provenance(read(README_PATH), commit, date, version)
      constant = replace_once(
        read(CONSTANT_PATH), CONSTANT_LINE, "      VENDORED_VERSION = '#{version}'", CONSTANT_PATH)

      write(SCRIPT_PATH, script)
      write(LICENSE_PATH, license)
      write(README_PATH, readme)
      write(CONSTANT_PATH, constant)

      { tag: tag, commit: commit, date: date, version: version, sha256: sha256,
        checksum_verified: !published_checksum.nil? }
    end

    private

    attr_reader :tag, :upstream, :root, :published_checksum, :require_published_checksum

    def stamped_version(script)
      versions = VERSION_STAMPS.map { |stamp| script[stamp, 1] }
      return versions.first if versions.uniq.size == 1

      raise Error, "#{tag}: the version stamps disagree or are missing: #{versions.inspect}"
    end

    def check_release(version, sha256)
      raise Error, "#{tag} stamps version #{version}, expected the tag to be v#{version}" unless tag == "v#{version}"

      if published_checksum
        return if published_checksum == sha256

        raise Error, "#{tag}: sql/ash-install.sql has SHA-256 #{sha256}, " \
          "but the release notes publish #{published_checksum}"
      end

      return unless require_published_checksum

      raise Error, "The release notes of #{tag} publish no SHA-256 for sql/ash-install.sql. " \
        "Compare #{sha256} with upstream by hand, then run again with --without-published-checksum."
    end

    def check_script(script)
      Gitlab::Database::PgAsh::PsqlScript.to_sql(script)
    rescue Gitlab::Database::PgAsh::PsqlScript::UnsupportedCommandError => e
      raise Error, "#{tag}: #{e.message}. Teach Gitlab::Database::PgAsh::PsqlScript the new command first."
    end

    def check_clean_targets
      changed = git(root, 'status', '--porcelain', '--', *TARGET_PATHS)
      raise Error, "Commit or discard the changes to these files first:\n#{changed}" unless changed.empty?
    end

    def provenance(readme, commit, date, version)
      pinned = "- **Pinned tag:** `#{tag}`, commit `#{commit}` (#{date})"
      readme = replace_once(readme, PINNED_LINE, pinned, README_PATH)
      replace_once(readme, VERSION_LINE, "- **Version:** #{version}", README_PATH)
    end

    def replace_once(text, pattern, replacement, path)
      matches = text.scan(pattern).size
      raise Error, "#{path}: expected one line matching #{pattern.source}, found #{matches}" unless matches == 1

      text.sub(pattern) { replacement }
    end

    def blob(commit, path)
      git(upstream, 'show', "#{commit}:#{path}", raw: true)
    end

    def git(dir, *args, raw: false)
      output, error, status = Open3.capture3('git', '-C', dir, *args, binmode: true)
      raise Error, "git #{args.join(' ')} failed in #{dir}: #{error.strip}" unless status.success?

      raw ? output : output.rstrip
    end

    def read(path)
      File.binread(File.join(root, path))
    end

    def write(path, content)
      File.binwrite(File.join(root, path), content)
    end
  end
end
