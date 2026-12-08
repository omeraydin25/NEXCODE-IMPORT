# frozen_string_literal: true

module ArtifactRegistry
  class Client < Resources::Base
    include Paths
    include Guards

    NEXT_REL = /;\s*rel="?next"?\s*(?:;|\z)/
    PAGING_REL = /;\s*rel="?(?:next|prev)"?\s*(?:;|\z)/

    # A Link header entry: a URI in angle brackets (no < inside) at its start, then its parameters, so a
    # later < is plain text. A comma in the URI or a quoted value does not end it; only a quote after a
    # parameter name and = opens a value, and a quoted pair does not end it.
    LINK_ENTRY_PATTERN = /\s*(?:<[^<>]*>)?(?:;\s*[^\s=;,"']+\s*=\s*(?:"(?:[^"\\]|\\.)*"|'[^']*')|[^,])+/

    # One parameter of a link: its value double-quoted, single-quoted, bare or absent. A quoted value
    # is read whole, so a ; or a rel inside it does not start a parameter, and a quoted pair is one
    # character. link_entry_names_next? reads the first rel parameter and tests a whole next token.
    LINK_PARAMETER_PATTERN = /(?:\A|;)\s*([^\s=;,"']+)\s*(?:=\s*(?:"((?:[^"\\]|\\.)*)"|'([^']*)'|([^\s"';,]*)))?/

    KIND_HOSTED = 'hosted'
    KIND_REMOTE = 'remote'
    KIND_VIRTUAL = 'virtual'

    # Provisioning anchor tuple values. The client owns the wire contract, so
    # callers pass these through rather than defining their own.
    PLATFORM = 'gitlab'
    ENTITY_TYPE_ORGANIZATION = 'organization'
    BILLING_ENTITY_TYPE_TOP_LEVEL_GROUP = 'top_level_group'

    SELECTION_MAX_ROWS = MAX_BULK_DELETE_BATCH
    SELECTION_PAGE_SIZE = 100
    # No later read starts after this. It bounds the reads, not the wall time: a read already started
    # can still run to the transport's open and read timeouts, and is retried once.
    SELECTION_TIME_BUDGET_S = 10

    Error = Errors::Error
    AuthorizationError = Errors::AuthorizationError
    UnavailableError = Errors::UnavailableError
    ConfigurationError = Errors::ConfigurationError
    ApiError = Errors::ApiError
    NamespaceStateError = Errors::NamespaceStateError
    InvalidSigningKeyError = Errors::InvalidSigningKeyError

    def initialize(current_user: nil, organization: nil, base_url: nil, token_exchange: nil, service_credential: nil)
      api_url = base_url.presence || Configuration.api_url
      credential = service_credential || ServiceCredential.new

      reporting = Reporting.new(base_url: api_url, service_credential: credential)
      transport = Transport.new(
        base_url: api_url,
        current_user: current_user,
        organization: organization,
        token_exchange: token_exchange || TokenExchange.new,
        service_credential: credential,
        reporting: reporting
      )

      super(transport: transport, reporting: reporting)

      @artifacts = Resources::Artifacts.new(transport: transport, reporting: reporting)
      @upstreams = Resources::Upstreams.new(transport: transport, reporting: reporting)
      @namespaces = Resources::Namespaces.new(transport: transport, reporting: reporting)
      @rpm_signing_keys = Resources::RpmSigningKeys.new(transport: transport, reporting: reporting)
      @debian_signing_keys = Resources::DebianSigningKeys.new(transport: transport, reporting: reporting)
    end

    def namespace(uuid:)
      @namespaces.namespace(uuid: uuid)
    end

    def provision_namespace(slug:, platform:, entity_type:, entity_id:, billing_entity_type:, billing_entity_id:)
      @namespaces.provision_namespace(slug: slug, platform: platform, entity_type: entity_type, entity_id: entity_id,
        billing_entity_type: billing_entity_type, billing_entity_id: billing_entity_id)
    end

    # @param uuid [String]
    # @param billing_entity_type [String]
    # @param billing_entity_id [Integer, String]
    # @param actor_user_id [Integer, String]
    # @return [ArtifactRegistry::Namespace]
    def reanchor_billing_anchor(uuid:, billing_entity_type:, billing_entity_id:, actor_user_id:)
      @namespaces.reanchor_billing_anchor(uuid: uuid, billing_entity_type: billing_entity_type,
        billing_entity_id: billing_entity_id, actor_user_id: actor_user_id)
    end

    def disable_namespace(uuid:)
      @namespaces.disable_namespace(uuid: uuid)
    end

    def enable_namespace(uuid:)
      @namespaces.enable_namespace(uuid: uuid)
    end

    # @param uuid [String]
    # @return [ArtifactRegistry::Namespace]
    def suspend(uuid:)
      @namespaces.suspend(uuid: uuid)
    end

    # @param uuid [String]
    # @return [ArtifactRegistry::Namespace]
    def unsuspend(uuid:)
      @namespaces.unsuspend(uuid: uuid)
    end

    # @param uuid [String]
    # @return [ArtifactRegistry::Namespace]
    def limit_block(uuid:)
      @namespaces.limit_block(uuid: uuid)
    end

    # @param uuid [String]
    # @return [ArtifactRegistry::Namespace]
    def unlimit_block(uuid:)
      @namespaces.unlimit_block(uuid: uuid)
    end

    def namespace_details(slug:, include_permissions: false)
      @namespaces.namespace_details(slug: slug, include_permissions: include_permissions)
    end

    def repository(slug:, name:, include_permissions: false)
      guard_segments!(slug: slug, name: name)

      nil_on_missing do
        response = user_request(:get, repository_path(slug, name), slug: slug,
          query: permissions_query(include_permissions))
        attributes = success_body(response, expected: Hash, slug: slug)

        repository_with_verdicts(attributes, read: :repository, slug: slug, requested: include_permissions)
      end
    end

    def repositories(
      slug:, format: nil, kind: nil, sort: nil, order: nil, limit: nil, cursor: nil, include_permissions: false)
      guard_segments!(slug: slug)

      query = { format: format, kind: kind, sort: sort, order: order, limit: limit, cursor: cursor }.compact
        .merge(permissions_query(include_permissions))

      # Logged because an unreachable namespace can equally mean the slug this caller holds has
      # drifted from Artifact Registry's.
      nil_on_missing(log: true, slug: slug) do
        response = user_request(:get, repositories_path(slug), slug: slug, query: query)
        attributes_list, permissions = repository_list(response, slug: slug)

        cursors = link_cursors(response, slug: slug)

        Page.new(
          nodes: attributes_list.map do |attributes|
            repository_with_verdicts(attributes, read: :repositories, slug: slug, requested: include_permissions)
          end,
          next_cursor: cursors[:next],
          prev_cursor: cursors[:prev],
          permissions: verdicts(permissions, scope: :namespace, read: :repositories, slug: slug,
            requested: include_permissions)
        )
      end
    end

    def namespace_statistics(slug:)
      @namespaces.namespace_statistics(slug: slug)
    end

    def packages(slug:, repository_name:, format:, search: nil, limit: nil, cursor: nil)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      # AR answers 400 to search on another format's packages list; dropping it would return unfiltered rows.
      raise ArgumentError, 'search is only accepted for rpm packages' if search && format != 'rpm'

      artifact_page(slug: slug, repository_name: repository_name, format: format, collection: 'packages',
        row_class: Formats.package_class(format), extra_query: { search: search }, limit: limit, cursor: cursor)
    end

    def images(slug:, repository_name:, format:, limit: nil, cursor: nil)
      guard_format!(format, Formats::IMAGE_FORMATS)

      artifact_page(slug: slug, repository_name: repository_name, format: format, collection: 'images',
        row_class: Image, limit: limit, cursor: cursor)
    end

    def upstream_repositories(slug:, repository_name:, format:, include_permissions: false)
      @upstreams.upstream_repositories(slug: slug, repository_name: repository_name, format: format,
        include_permissions: include_permissions)
    end

    def package(slug:, repository_name:, format:, id:)
      guard_format!(format, Formats::PACKAGE_FORMATS)

      artifact(slug: slug, repository_name: repository_name, format: format, collection: 'packages',
        id: id, row_class: Formats.package_class(format))
    end

    def image(slug:, repository_name:, format:, id:)
      guard_format!(format, Formats::IMAGE_FORMATS)

      artifact(slug: slug, repository_name: repository_name, format: format, collection: 'images',
        id: id, row_class: Image)
    end

    # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
    # @param slug [String] the Artifact Registry namespace slug
    # @param repository_name [String]
    # @param format [String] one of {Formats::PACKAGE_FORMATS}
    # @param package_id [String]
    # @param sort [String, nil]
    # @param order [String, nil]
    # @param limit [Integer, nil]
    # @param cursor [String, nil]
    # @param created_after [Time, nil] keeps versions published at or after this time
    # @param created_before [Time, nil] keeps versions published at or before this time
    # @param search [String, nil] keeps versions whose version string contains this text
    # @param architecture [String, nil] keeps rpm versions built for this architecture
    # @return [ArtifactRegistry::Page, nil]
    def versions(
      slug:, repository_name:, format:, package_id:, sort: nil, order: nil, limit: nil, cursor: nil,
      created_after: nil, created_before: nil, search: nil, architecture: nil)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      # AR answers 400 to architecture on another format's versions list.
      raise ArgumentError, 'architecture is only accepted for rpm versions' if architecture && format != 'rpm'

      # package_id is guarded inside artifact_page (guard_segments!(id:) if sub_collection), the
      # single place every sub-collection read passes through.
      artifact_page(slug: slug, repository_name: repository_name, format: format, collection: 'packages',
        id: package_id, sub_collection: 'versions', row_class: Version,
        extra_query: { sort: sort, order: order, architecture: architecture,
                       **list_filters(created_after: created_after, created_before: created_before, search: search) },
        limit: limit, cursor: cursor, log_context: { id: package_id })
    end
    # rubocop:enable Metrics/ParameterLists

    # @param slug [String]
    # @param repository_name [String]
    # @param format [String] a package format
    # @param package_id [String]
    # @param created_after [Time, nil] counts versions published at or after this time
    # @param created_before [Time, nil] counts versions published at or before this time
    # @param search [String, nil] counts versions whose version string contains this text
    # @return [ArtifactRegistry::ListCount, nil] nil when Artifact Registry answers 404
    def versions_count(
      slug:, repository_name:, format:, package_id:, created_after: nil, created_before: nil, search: nil)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, package_id: package_id)

      path = "#{sub_collection_path(slug, repository_name, format, 'packages', package_id, 'versions')}/count"

      list_count(path, slug: slug, id: package_id,
        query: list_filters(created_after: created_after, created_before: created_before, search: search))
    end

    # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
    # @note Raises rather than return part of the list, or a row outside the filters, which an
    #   Artifact Registry that does not know a filter returns.
    # @param slug [String]
    # @param repository_name [String]
    # @param format [String] a package format
    # @param package_id [String]
    # @param sort [String, nil] the list's sort key
    # @param order [String, nil] the list's sort order
    # @param created_after [Time, nil] selects versions published at or after this time
    # @param created_before [Time, nil] selects versions published at or before this time
    # @param search [String, nil] selects versions whose version string contains this text, ignoring case
    # @return [ArtifactRegistry::Selection, nil] nil when Artifact Registry answers 404
    def versions_selection(
      slug:, repository_name:, format:, package_id:, sort: nil, order: nil,
      created_after: nil, created_before: nil, search: nil)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, package_id: package_id)

      path = sub_collection_path(slug, repository_name, format, 'packages', package_id, 'versions')
      query = { sort: sort, order: order,
                **list_filters(created_after: created_after, created_before: created_before, search: search) }
      term = search&.downcase

      list_selection(path, query: query, slug: slug, id: package_id, row_class: Version) do |row|
        published_within?(row, created_after, created_before) && (term.nil? || row.version.to_s.downcase.include?(term))
      end
    end
    # rubocop:enable Metrics/ParameterLists

    def version(slug:, repository_name:, format:, version_id:)
      guard_format!(format, Formats::PACKAGE_FORMATS)

      # A blank or dot-segment version_id resolves nil here (the single-read guard, so a bad deep
      # link exposes no id-syntax oracle), unlike #version_files, whose sub-collection read raises.
      artifact(slug: slug, repository_name: repository_name, format: format, collection: 'versions',
        id: version_id, row_class: Version)
    end

    def version_statistics(slug:, repository_name:, format:, version_id:)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, version_id: version_id)

      path = sub_collection_path(slug, repository_name, format, 'versions', version_id, 'statistics')

      # 404 and 501 both mean no count available: the route exists before its handler, so an
      # unimplemented endpoint answers 501 rather than a real outage; both map to nil, not an error.
      # Note: 501 still emits one error-tracking event before the raise is swallowed.
      nil_on_missing do
        response = user_request(:get, path, slug: slug)

        VersionStatistics.new(success_body(response, expected: Hash, slug: slug))
      end
    rescue UnavailableError => e
      raise unless e.status == 501

      nil
    end

    # The path carries no format segment; format only picks the family count the 200 body must carry.
    # No 501 rescue, unlike version_statistics: this route shipped with its handler.
    def repository_statistics(slug:, repository_name:, format:)
      guard_format!(format, Formats::ARTIFACT_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name)

      path = repository_statistics_path(slug, repository_name)
      count_key = "#{Formats.collection(format)}_count"

      nil_on_missing do
        response = user_request(:get, path, slug: slug)
        attributes = success_body(response, expected: Hash, slug: slug)

        raise_unexpected_success(response, slug: slug) if missing_expected_keys?(attributes, count_key)

        RepositoryStatistics.new(attributes)
      end
    end

    def version_files(slug:, repository_name:, format:, version_id:, limit: nil, cursor: nil)
      guard_format!(format, Formats::PACKAGE_FORMATS)

      # version_id is guarded inside artifact_page (guard_segments!(id:) if sub_collection), the
      # single place every sub-collection read passes through. The endpoint sorts by file_name
      # alone, so no sort or order argument is forwarded.
      artifact_page(slug: slug, repository_name: repository_name, format: format, collection: 'versions',
        id: version_id, sub_collection: 'files', row_class: Formats.file_class(format),
        limit: limit, cursor: cursor, log_context: { id: version_id })
    end

    def npm_dist_tags(slug:, repository_name:, package_id:, limit: nil, cursor: nil)
      # Endpoint sorts by name only and its default order suits this read, so we forward no sort/order
      # arg even though it accepts one. Dist-tags are npm-only, so the format segment is hard-coded
      # 'npm' rather than a caller arg, which would expose an invalid surface for maven.
      artifact_page(slug: slug, repository_name: repository_name, format: 'npm', collection: 'packages',
        id: package_id, sub_collection: 'tags', row_class: NpmDistTag,
        limit: limit, cursor: cursor, log_context: { id: package_id })
    end

    # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
    # @note Takes no search: Artifact Registry refuses one on the manifests list.
    # @param slug [String] the Artifact Registry namespace slug
    # @param repository_name [String]
    # @param format [String] one of {Formats::IMAGE_FORMATS}
    # @param image_id [String]
    # @param include_referrers [Boolean, nil] whether the list includes referrer manifests
    # @param sort [String, nil]
    # @param order [String, nil]
    # @param limit [Integer, nil]
    # @param cursor [String, nil]
    # @param created_after [Time, nil] keeps manifests published at or after this time
    # @param created_before [Time, nil] keeps manifests published at or before this time
    # @return [ArtifactRegistry::Page, nil]
    def manifests(
      slug:, repository_name:, format:, image_id:,
      include_referrers: false, sort: nil, order: nil, limit: nil, cursor: nil,
      created_after: nil, created_before: nil)
      guard_format!(format, Formats::IMAGE_FORMATS)

      # image_id is guarded inside artifact_page (guard_segments!(id:) if sub_collection), the
      # single place every sub-collection read passes through. include_referrers is coerced so a
      # nil renders to false rather than a bare `?include_referrers=` that AR 400s, and a "false"
      # string reads as false rather than flipping referrers on.
      artifact_page(slug: slug, repository_name: repository_name, format: format, collection: 'images',
        id: image_id, sub_collection: 'manifests', row_class: Manifest,
        extra_query: { sort: sort, order: order,
                       include_referrers: Gitlab::Utils.to_boolean(include_referrers, default: false),
                       **list_filters(created_after: created_after, created_before: created_before) },
        limit: limit, cursor: cursor, log_context: { id: image_id })
    end
    # rubocop:enable Metrics/ParameterLists

    # @param slug [String]
    # @param repository_name [String]
    # @param format [String] an image format
    # @param image_id [String]
    # @param include_referrers [Boolean, String, nil] counts referrer manifests too, coerced as in {#manifests}
    # @param created_after [Time, nil] counts manifests published at or after this time
    # @param created_before [Time, nil] counts manifests published at or before this time
    # @return [ArtifactRegistry::ListCount, nil] nil when Artifact Registry answers 404
    def manifests_count(
      slug:, repository_name:, format:, image_id:, include_referrers: false, created_after: nil, created_before: nil)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, image_id: image_id)

      path = "#{sub_collection_path(slug, repository_name, format, 'images', image_id, 'manifests')}/count"

      list_count(path, slug: slug, id: image_id,
        query: { include_referrers: Gitlab::Utils.to_boolean(include_referrers, default: false),
                 **list_filters(created_after: created_after, created_before: created_before) })
    end

    # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
    # @note Takes no search, which Artifact Registry refuses on the manifests list. Raises rather than
    #   return part of the list, or a row outside the filters.
    # @param slug [String]
    # @param repository_name [String]
    # @param format [String] an image format
    # @param image_id [String]
    # @param include_referrers [Boolean, String, nil] selects referrer manifests too, coerced as in {#manifests}
    # @param sort [String, nil] the list's sort key
    # @param order [String, nil] the list's sort order
    # @param created_after [Time, nil] selects manifests published at or after this time
    # @param created_before [Time, nil] selects manifests published at or before this time
    # @return [ArtifactRegistry::Selection, nil] nil when Artifact Registry answers 404
    def manifests_selection(
      slug:, repository_name:, format:, image_id:, include_referrers: false, sort: nil, order: nil,
      created_after: nil, created_before: nil)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, image_id: image_id)

      path = sub_collection_path(slug, repository_name, format, 'images', image_id, 'manifests')
      query = { sort: sort, order: order,
                include_referrers: Gitlab::Utils.to_boolean(include_referrers, default: false),
                **list_filters(created_after: created_after, created_before: created_before) }

      list_selection(path, query: query, slug: slug, id: image_id, row_class: Manifest) do |row|
        published_within?(row, created_after, created_before)
      end
    end
    # rubocop:enable Metrics/ParameterLists

    def manifest(slug:, repository_name:, format:, image_id:, digest:)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name)
      return if malformed_deep_link?(image_id, digest)

      path = manifest_path(slug, repository_name, format, image_id, digest)

      # digest and media_type are contract-required, so a body lacking one fails loud here rather
      # than as a GraphQL non-null error on that field.
      read_resource(path, slug: slug, row_class: ManifestDetail, required_keys: %w[id digest media_type])
    end

    def manifest_referrers(slug:, repository_name:, format:, image_id:, digest:, limit: nil, cursor: nil)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name)
      return if malformed_deep_link?(image_id, digest)

      # The referrers list hangs off a single manifest, one segment deeper than a manifests list,
      # so it builds on the member path rather than through artifact_page's collection helper.
      # Every row is itself a manifest, so the list element is the same Manifest value object.
      path = "#{manifest_path(slug, repository_name, format, image_id, digest)}/referrers"

      query = { limit: limit, cursor: cursor }.compact

      # Log both the image id and the digest: the route is keyed on the pair, so a 404 is as likely
      # to be the drifted digest as the image id, and a log carrying only one cannot tell them apart.
      nil_on_missing(log: true, slug: slug, id: image_id, digest: digest) do
        response = user_request(:get, path, slug: slug, query: query)
        attributes_list = list_rows(response, slug: slug)

        cursors = link_cursors(response, slug: slug)

        Page.new(
          nodes: attributes_list.map { |attributes| Manifest.new(attributes) },
          next_cursor: cursors[:next],
          prev_cursor: cursors[:prev]
        )
      end
    end

    # Returns the stored payload as the bytes AR sent. Its encoding tag is whatever the transport set,
    # so a caller reading it as text checks those bytes itself.
    def manifest_payload(slug:, repository_name:, format:, image_id:, digest:)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name)
      return if malformed_deep_link?(image_id, digest)

      path = "#{manifest_path(slug, repository_name, format, image_id, digest)}/raw"

      # Logged, unlike the detail read's 404: this read is for a manifest already resolved, so a 404
      # means it went away between the reads or the deployment predates the raw route.
      nil_on_missing(log: true, slug: slug, id: image_id, digest: digest) do
        response = user_request(:get, path, slug: slug)
        payload = success_body(response, expected: String, slug: slug)

        # A JSON string decodes to a String too, so the class alone cannot tell a parsed body from a
        # payload. An empty body is no payload but a whitespace one is, hence empty? rather than blank?.
        raise_unexpected_success(response, slug: slug) if parsed_as_json?(response) || payload.empty?

        payload
      end
    end

    # @note rpm_settings and debian_settings carry the signing key ids of a hosted RPM or Debian repository.
    #   Each is sent as the body's settings, but kept apart from settings so the shape is checked against its
    #   input.
    # rubocop:disable Metrics/ParameterLists -- each keyword maps to a distinct AR contract argument
    def create_repository(
      slug:, name:, format:, kind: nil, visibility: nil, description: nil, settings: nil,
      rpm_settings: nil, debian_settings: nil, upstream_repository_ids: nil
    )
      guard_segments!(slug: slug, name: name)
      guard_present!(format: format)
      guard_create_settings!(format: format, kind: kind, settings: settings, rpm_settings: rpm_settings,
        debian_settings: debian_settings)

      if upstream_repository_ids && kind != KIND_VIRTUAL
        raise ArgumentError, 'upstream_repository_ids is only accepted for a virtual repository'
      end

      body = { name: name, format: format, kind: kind, visibility: visibility, description: description,
               settings: settings || rpm_settings || debian_settings,
               upstream_repository_ids: upstream_repository_ids }.compact
      response = user_request(:post, repositories_path(slug), slug: slug, body: body)

      Repository.new(success_body(response, expected: Hash, slug: slug))
    end
    # rubocop:enable Metrics/ParameterLists

    # @note The repository's kind and format are not known here, so AR judges rpm_settings sent for a
    #   repository that is not hosted RPM.
    def update_repository(
      slug:, name:, visibility: NOT_PROVIDED, description: NOT_PROVIDED, settings: NOT_PROVIDED,
      rpm_settings: NOT_PROVIDED, upstream_repository_ids: NOT_PROVIDED
    )
      guard_segments!(slug: slug, name: name)
      raise ArgumentError, 'settings must not be nil' if settings.nil?
      raise ArgumentError, 'rpm_settings must not be nil' if rpm_settings.nil?
      raise ArgumentError, 'upstream_repository_ids must not be nil' if upstream_repository_ids.nil?

      rpm_settings_provided = !rpm_settings.equal?(NOT_PROVIDED)
      if rpm_settings_provided && !settings.equal?(NOT_PROVIDED)
        raise ArgumentError, 'settings and rpm_settings are mutually exclusive'
      end

      body = provided_fields(visibility: visibility, description: description,
        settings: rpm_settings_provided ? rpm_settings : settings, upstream_repository_ids: upstream_repository_ids)
      raise ArgumentError, 'at least one mutable field is required' if body.empty?

      response = user_request(:patch, repository_path(slug, name), slug: slug, body: body)

      Repository.new(success_body(response, expected: Hash, slug: slug))
    end

    def delete_repository(slug:, name:)
      guard_segments!(slug: slug, name: name)

      response = user_request(:delete, repository_path(slug, name), slug: slug, query: { destructive: true })

      raise_unexpected_success(response, slug: slug) unless [202, 204].include?(response.status)

      true
    rescue ApiError => e
      # False, not an error: the delete is idempotent, but callers that audit need to know nothing changed.
      return false if e.status == 404 && e.code == 'not_found'

      log_error(e, method: :delete, code: e.code, slug: slug) if e.status == 400

      raise
    end

    def bulk_delete_artifacts(slug:, repository_name:, format:)
      @artifacts.bulk_delete_artifacts(slug: slug, repository_name: repository_name, format: format)
    end

    # @return [void]
    def delete_manifest(slug:, repository_name:, format:, image_id:, digest:)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, image_id: image_id, digest: digest)

      path = manifest_path(slug, repository_name, format, image_id, digest)

      response = user_request(:delete, path, slug: slug)

      raise_unexpected_success(response, slug: slug) unless response.status == 202

      nil
    end

    # @return [void]
    def delete_container_tag(slug:, repository_name:, format:, image_id:, tag_name:)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, image_id: image_id, tag_name: tag_name)

      path = sub_collection_member_path(slug, repository_name, format, 'images', image_id, 'tags', tag_name)

      response = user_request(:delete, path, slug: slug)

      raise_unexpected_success(response, slug: slug) unless response.status == 202

      nil
    end

    def delete_artifact(slug:, repository_name:, format:, id:)
      @artifacts.delete_artifact(slug: slug, repository_name: repository_name, format: format, id: id)
    end

    # Inherits Transport::RETRY_OPTIONS' connection-wide :delete exclusion, so the DELETE is not replayed
    # onto the row a first attempt already removed.
    #
    # @return [void]
    def delete_version(slug:, repository_name:, format:, version_id:)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, version_id: version_id)

      path = artifact_path(slug, repository_name, format, 'versions', version_id)

      response = user_request(:delete, path, slug: slug)

      raise_unexpected_success(response, slug: slug) unless response.status == 202

      nil
    end

    # @return [void]
    def delete_npm_dist_tag(slug:, repository_name:, tag_id:)
      guard_segments!(slug: slug, repository_name: repository_name, tag_id: tag_id)

      path = artifact_path(slug, repository_name, 'npm', 'tags', tag_id)

      response = user_request(:delete, path, slug: slug)

      raise_unexpected_success(response, slug: slug) unless response.status == 202

      nil
    end

    # @note Sends the subset branch only: the whole-collection delete_all branch has no caller or
    #   confirmation design. POST is outside RETRY_OPTIONS[:methods], so no batch is replayed.
    # @param slug [String]
    # @param repository_name [String]
    # @param format [String]
    # @param package_id [String]
    # @param version_ids [Array<String>] the versions to delete, 1 to MAX_BULK_DELETE_BATCH entries
    # @return [Integer, nil] the distinct versions AR deleted, or nil when AR returns no count
    def bulk_delete_versions(slug:, repository_name:, format:, package_id:, version_ids:)
      guard_format!(format, Formats::PACKAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, package_id: package_id)

      guard_batch!(:version_ids, version_ids, MAX_BULK_DELETE_BATCH)

      path = nested_bulk_delete_path(slug, repository_name, format, 'packages', package_id, 'versions')

      response = user_request(:post, path, slug: slug, body: { version_ids: version_ids })

      bulk_deleted_count(response, slug: slug)
    end

    # @note AR skips a listed manifest that an index outside the batch still references, without
    #   reporting or counting it, so a 202 does not mean every listed manifest is gone.
    # @param slug [String]
    # @param repository_name [String]
    # @param format [String]
    # @param image_id [String]
    # @param digests [Array<String>] the manifest digests to delete, 1 to MAX_BULK_DELETE_BATCH entries
    # @return [Integer, nil] the distinct manifests AR deleted, or nil when AR returns no count
    def bulk_delete_manifests(slug:, repository_name:, format:, image_id:, digests:)
      guard_format!(format, Formats::IMAGE_FORMATS)
      guard_segments!(slug: slug, repository_name: repository_name, image_id: image_id)

      guard_batch!(:digests, digests, MAX_BULK_DELETE_BATCH)

      path = nested_bulk_delete_path(slug, repository_name, format, 'images', image_id, 'manifests')

      response = user_request(:post, path, slug: slug, body: { digests: digests })

      bulk_deleted_count(response, slug: slug)
    end

    def dissociate_upstream_repository(slug:, repository_name:, format:, association_id:)
      @upstreams.dissociate_upstream_repository(slug: slug, repository_name: repository_name, format: format,
        association_id: association_id)
    end

    def test_upstream_connection(slug:, name:)
      @upstreams.test_upstream_connection(slug: slug, name: name)
    end

    def test_namespace_upstream_connection(slug:, format:, url:, credentials: nil)
      @upstreams.test_namespace_upstream_connection(slug: slug, format: format, url: url, credentials: credentials)
    end

    def verify_repositories(namespace_id:, repository_ids:)
      @namespaces.verify_repositories(namespace_id: namespace_id, repository_ids: repository_ids)
    end

    # @param since [Date] the first UTC day to read records from
    # @param cursor [String, nil] the opaque cursor from the previous page
    # @param limit [Integer, nil] records per page
    # @return [ArtifactRegistry::Page] the ComponentRecord nodes and the next cursor
    # @note Unlike the repository reads, a 404 raises ApiError: the usage job must tell a service
    #   that does not serve the route apart from an outage, so it is never resolved to nil.
    # @note A Link header that names rel="next" but yields no cursor raises UnavailableError: the
    #   usage job must not read a broken page as the last one and store its bound.
    # @note A header whose parsed relations name next but whose own rel cannot be read raises
    #   UnavailableError too: the page names a next page that cannot be followed.
    # @note A since that is not a Date raises ArgumentError before the request: the service
    #   answers 400 to a day it cannot read, so a wrong input fails before it is sent.
    def component_records(since:, cursor: nil, limit: nil)
      raise ArgumentError, 'since must be a Date' unless since.instance_of?(Date)

      query = { since: since.iso8601, cursor: cursor, limit: limit }.compact
      response = service_request(:get, component_records_path, query: query)

      nodes = component_record_list(response).map { |attributes| ComponentRecord.new(attributes) }
      links = link_relations(response, slug: nil)
      # The parsed relations can name next when another parameter holds the text rel="next".
      own_next = own_next_relation(response)

      if own_next
        links[:next] = own_next
      elsif links.key?(:next) && next_entry_without_rel?(response)
        raise_unexpected_success(response)
      else
        links.delete(:next)
      end

      cursors = link_cursors(response, slug: nil, links: links)

      # A page the service says has a next one but cannot name is broken: read as the last page it
      # ends the read early, and the usage job stores its bound as if every page was read.
      raise_unexpected_success(response) if cursors[:next].nil? &&
        (links.key?(:next) || next_link_relation?(response) || split_next_relation?(response))

      Page.new(nodes: nodes, next_cursor: cursors[:next])
    end

    def rpm_signing_keys(slug:, limit: nil, cursor: nil)
      @rpm_signing_keys.rpm_signing_keys(slug: slug, limit: limit, cursor: cursor)
    end

    def rpm_signing_key(slug:, id:)
      @rpm_signing_keys.rpm_signing_key(slug: slug, id: id)
    end

    def create_rpm_signing_key(slug:, name:, algorithm: nil)
      @rpm_signing_keys.create_rpm_signing_key(slug: slug, name: name, algorithm: algorithm)
    end

    def set_default_rpm_signing_key(slug:, id:)
      @rpm_signing_keys.set_default_rpm_signing_key(slug: slug, id: id)
    end

    def delete_rpm_signing_key(slug:, id:)
      @rpm_signing_keys.delete_rpm_signing_key(slug: slug, id: id)
    end

    def debian_signing_keys(slug:, limit: nil, cursor: nil)
      @debian_signing_keys.debian_signing_keys(slug: slug, limit: limit, cursor: cursor)
    end

    def debian_signing_key(slug:, id:)
      @debian_signing_keys.debian_signing_key(slug: slug, id: id)
    end

    private

    def guard_create_settings!(format:, kind:, settings:, rpm_settings:, debian_settings:)
      raise ArgumentError, 'settings is only accepted for a remote repository' if settings && kind != KIND_REMOTE

      # nil kind resolves to hosted at AR.
      hosted = [nil, KIND_HOSTED].include?(kind)
      if rpm_settings && !(format == 'rpm' && hosted)
        raise ArgumentError, 'rpm_settings is only accepted for a hosted rpm repository'
      end

      if debian_settings && !(format == 'debian' && hosted)
        raise ArgumentError, 'debian_settings is only accepted for a hosted debian repository'
      end

      raise ArgumentError, 'settings is required for a remote repository' if kind == KIND_REMOTE && settings.nil?
    end

    def artifact(slug:, repository_name:, format:, collection:, id:, row_class:)
      guard_segments!(slug: slug, repository_name: repository_name)
      return if malformed_deep_link?(id)

      path = artifact_path(slug, repository_name, format, collection, id)

      read_resource(path, slug: slug, row_class: row_class, required_keys: %w[id])
    end

    # A 404 is the ordinary miss for a user-supplied deep link, so it resolves nil unlogged.
    def read_resource(path, slug:, row_class:, required_keys:)
      nil_on_missing do
        response = user_request(:get, path, slug: slug)
        attributes = success_body(response, expected: Hash, slug: slug)

        raise_unexpected_success(response, slug: slug) if blank_required_keys?(attributes, *required_keys)

        row_class.new(attributes)
      end
    end

    # rubocop:disable Metrics/ParameterLists -- one shared reader for every keyset list; each keyword names a distinct part of the request
    def artifact_page(
      slug:, repository_name:, format:, collection:, row_class:, limit:, cursor:,
      id: nil, sub_collection: nil, extra_query: {}, log_context: {})
      guard_segments!(slug: slug, repository_name: repository_name)
      # A sub-collection read needs its parent id, so guard it here rather than trust each caller:
      # without this an id-less call would silently build a `.../packages//versions` path.
      guard_segments!(id: id) if sub_collection

      query = extra_query.merge(limit: limit, cursor: cursor).compact
      path =
        if sub_collection
          sub_collection_path(slug, repository_name, format, collection, id, sub_collection)
        else
          artifacts_path(slug, repository_name, format, collection)
        end

      nil_on_missing(log: true, slug: slug, **log_context) do
        response = user_request(:get, path, slug: slug, query: query)
        attributes_list = list_rows(response, slug: slug)

        cursors = link_cursors(response, slug: slug)

        Page.new(
          nodes: attributes_list.map { |attributes| row_class.new(attributes) },
          next_cursor: cursors[:next],
          prev_cursor: cursors[:prev]
        )
      end
    end
    # rubocop:enable Metrics/ParameterLists

    # @note Logs the path on a 404, since an Artifact Registry without the count route answers 404
    #   where its list read does not.
    # @param path [String]
    # @param slug [String]
    # @param id [String] the counted list's parent, logged on a 404
    # @param query [Hash{Symbol => Object}] the filters, sent only when not nil
    # @return [ArtifactRegistry::ListCount, nil]
    def list_count(path, slug:, id:, query:)
      nil_on_missing(log: true, slug: slug, id: id, path: path) do
        response = user_request(:get, path, slug: slug, query: query.compact)
        attributes = success_body(response, expected: Hash, slug: slug)

        raise_unexpected_success(response, slug: slug) unless list_count_body?(attributes)

        ListCount.new(attributes)
      end
    end

    # @param attributes [Hash]
    # @return [Boolean]
    def list_count_body?(attributes)
      count = attributes['count']

      count.is_a?(Integer) && count.between?(0, ListCount::MAX_COUNT) && [true, false].include?(attributes['has_more'])
    end

    # @param path [String] the list's path
    # @param query [Hash{Symbol => Object}] the sort and filters every read sends
    # @param slug [String]
    # @param id [String] the list's parent, logged on a failure
    # @param row_class [Class] the value object each row becomes
    # @yieldparam row [ArtifactRegistry::Version, ArtifactRegistry::Manifest]
    # @yieldreturn [Boolean] whether the row is inside the filters the reads sent
    # @return [ArtifactRegistry::Selection, nil] nil when a read answers 404
    def list_selection(path, query:, slug:, id:, row_class:, &within_filters)
      rows = []
      seen_ids = Set.new
      cursor = nil
      runtime_limiter = ::Gitlab::Metrics::RuntimeLimiter.new(SELECTION_TIME_BUDGET_S)

      (SELECTION_MAX_ROWS / SELECTION_PAGE_SIZE).times do |read|
        raise_selection_overrun(path, slug: slug, id: id) if read > 0 && runtime_limiter.over_time?

        page = selection_page(path, query.merge(limit: SELECTION_PAGE_SIZE, cursor: cursor),
          seen_ids: seen_ids, slug: slug, id: id, row_class: row_class, &within_filters)
        return nil unless page

        page_rows, cursor = page
        rows.concat(page_rows)
        break if cursor.nil? || rows.size >= SELECTION_MAX_ROWS
      end

      Selection.new(nodes: rows.first(SELECTION_MAX_ROWS), has_more: cursor.present? || rows.size > SELECTION_MAX_ROWS)
    end

    # @note A row an earlier page already returned fails the read too: the delete applies its ids as a set,
    #   so a repeat would make the dialog's count larger than what the delete removes.
    # @param path [String]
    # @param query [Hash{Symbol => Object}]
    # @param seen_ids [Set<String>] the ids of the rows earlier pages returned, extended with this page's
    # @param slug [String]
    # @param id [String]
    # @param row_class [Class]
    # @return [Array(Array<ArtifactRegistry::Version, ArtifactRegistry::Manifest>, String, nil), nil] the rows
    #   and the next page's cursor (nil on the last page), or nil on a 404
    def selection_page(path, query, seen_ids:, slug:, id:, row_class:)
      nil_on_missing(log: true, slug: slug, id: id) do
        response = user_request(:get, path, slug: slug, query: query.compact)
        rows = list_rows(response, slug: slug).map { |attributes| row_class.new(attributes) }

        outside = rows.find { |row| !yield(row) }
        raise_unusable_selection_page(response, 'a row outside the filters', slug: slug, id: id, row: outside) if
          outside

        repeated = rows.find { |row| !seen_ids.add?(row.id) }
        raise_unusable_selection_page(response, 'a repeated row', slug: slug, id: id, row: repeated) if repeated

        [rows, selection_next_cursor(response, slug: slug, id: id)]
      end
    end

    # @note Read here rather than by link_cursors: the shared parser skips a URI over 500 characters, which a
    #   long repository name or search reaches, and a skipped next link would read as the end of the list.
    # @param response [Faraday::Response]
    # @param slug [String]
    # @param id [String]
    # @return [String, nil] the next page's cursor, or nil on the last page
    def selection_next_cursor(response, slug:, id:)
      links = response.headers['Link'].to_s.split(',')
      next_link = links.find { |link| link.match?(NEXT_REL) }

      unless next_link
        # A header naming neither page could hide a next link written in a form this does not read.
        return if links.none?(&:present?) || links.any? { |link| link.match?(PAGING_REL) }

        raise_unusable_selection_page(response, 'a Link header with no next or prev link', slug: slug, id: id)
      end

      cursor = Rack::Utils.parse_query(URI(next_link[/<([^>]*)>/, 1].to_s).query)['cursor']
      return cursor if cursor.present?

      raise_unusable_selection_page(response, 'a next link with no readable cursor', slug: slug, id: id)
    # parse_query raises ArgumentError on a bad %-escape.
    rescue URI::InvalidURIError, ArgumentError
      raise_unusable_selection_page(response, 'a next link with no readable cursor', slug: slug, id: id)
    end

    # @note Compares at whole seconds, the precision Artifact Registry serializes created_at at: it filters
    #   on the stored time, so a row inside a fractional bound's second reads as earlier than the bound.
    #   The cost is that a row up to a second past a fractional bound passes too.
    # @param row [ArtifactRegistry::Version, ArtifactRegistry::Manifest]
    # @param created_after [Time, nil]
    # @param created_before [Time, nil]
    # @return [Boolean]
    def published_within?(row, created_after, created_before)
      return true unless created_after || created_before

      published = row.created_at&.to_i
      return false unless published

      (created_after.nil? || published >= created_after.to_i) &&
        (created_before.nil? || published <= created_before.to_i)
    end

    # @param response [Faraday::Response]
    # @param what [String] what Artifact Registry returned
    # @param slug [String]
    # @param id [String] the list's parent
    # @param row [ArtifactRegistry::Version, ArtifactRegistry::Manifest, nil] the row that failed the read
    # @return [void]
    def raise_unusable_selection_page(response, what, slug:, id:, row: nil)
      raise_terminal(UnavailableError, "Artifact Registry returned #{what} on a selection read", :get,
        status: response.status, slug: slug, id: id, uuid: row&.id)
    end

    # @param path [String]
    # @param slug [String]
    # @param id [String]
    # @return [void]
    def raise_selection_overrun(path, slug:, id:)
      raise_terminal(UnavailableError, 'Artifact Registry selection read ran past its time budget', :get,
        path: path, slug: slug, id: id)
    end

    # @note Callers compact the query, so a nil filter is not sent.
    # @param created_after [Time, nil]
    # @param created_before [Time, nil]
    # @param search [String, nil]
    # @return [Hash{Symbol => String, nil}]
    def list_filters(created_after:, created_before:, search: nil)
      { created_after: rfc3339(created_after), created_before: rfc3339(created_before), search: search }
    end

    # @note Microseconds keep the bound as given, since Artifact Registry filters on the stored time.
    #   getutc rather than utc, which would move the caller's own Time to UTC.
    # @param time [Time, nil]
    # @return [String, nil]
    def rfc3339(time)
      time&.to_time&.getutc&.iso8601(6)
    end

    def repository_list(response, slug:)
      [enveloped_list(response, 'repositories', slug: slug), response.body['permissions']]
    end

    # @param response [Faraday::Response] the successful component_records response
    # @return [Array<Hash>] the record attribute hashes
    # @note `records` is always an array, `[]` when empty, so a body without one is refused rather
    #   than read as a day with no usage.
    def component_record_list(response)
      enveloped_list(response, 'records')
    end

    def repository_with_verdicts(attributes, read:, slug:, requested:)
      Repository.new(attributes,
        verdicts(attributes['permissions'], scope: :repository, read: read, slug: slug, requested: requested))
    end

    # @note An AR that applies the batch after it answers returns 202 with no body, so no count.
    # @param response [Faraday::Response]
    # @param slug [String]
    # @return [Integer, nil]
    def bulk_deleted_count(response, slug:)
      raise_unexpected_success(response, slug: slug) unless response.status == 202
      return if response.body.nil? || response.body == ''

      attributes = success_body(response, expected: Hash, slug: slug)
      count = attributes['deleted_count']
      return count if count.is_a?(Integer) && count.between?(0, MAX_BULK_DELETE_BATCH)

      raise_unexpected_success(response, slug: slug)
    end

    # Mirrors the connection's JSON middleware match, an exact comparison of the media type before any
    # parameter, so it flags exactly the responses the connection parsed.
    def parsed_as_json?(response)
      response.headers['Content-Type'].to_s.split(';', 2).first == Transport::JSON_CONTENT_TYPE
    end

    # The header text, not the parsed links: link_relations drops a malformed entry, so a next
    # relation that was dropped is still visible here. This check refuses that page.
    def next_link_relation?(response)
      header = response.headers['Link']
      return false unless header.present?

      header.scan(LINK_ENTRY_PATTERN).any? { |link| link_entry_names_next?(link) }
    end

    # @note Another parameter that holds the text rel="next" does not name a next relation, so a
    #   prev-only page stays the last page.
    def link_entry_names_next?(link)
      params = link.sub(/\A\s*<[^>]*>/, '')
      rel = params.scan(LINK_PARAMETER_PATTERN).find { |name, *| name.casecmp?('rel') }
      return false unless rel

      rel.drop(1).compact.first.to_s.downcase.split.include?('next')
    end

    # @note An entry whose own rel is missing or cut by an unclosed quote names no page to follow,
    #   so the page is refused rather than read as the last one.
    def next_entry_without_rel?(response)
      response.headers['Link'].to_s.split(',').any? do |entry|
        next false unless Gitlab::Utils::LinkHeaderParser.new(entry).parse.key?(:next)

        params = entry.sub(/\A\s*<[^>]*>/, '')
        next true if rel_inside_quoted_value?(entry, params) || rel_cut_by_quote?(entry, params)

        params.scan(LINK_PARAMETER_PATTERN).none? { |name, *| name.casecmp?('rel') }
      rescue URI::InvalidURIError
        false
      end
    end

    # @note The parser reads the first rel="..." text of an entry as its relation, so a text that
    #   starts inside a double-quoted value and runs past its close names no relation.
    def rel_inside_quoted_value?(entry, params)
      rel = Gitlab::Utils::LinkHeaderParser::REL_PATTERN.match(entry)
      return false unless rel

      offset = entry.length - params.length
      start = rel.begin(0) - offset
      stop = rel.end(0) - offset

      quoted_value_spans(params).any? { |span| span.begin <= start && start < span.end && stop > span.end }
    end

    # @note The double-quoted values a parameter scan reads, as spans of the params text.
    def quoted_value_spans(params)
      spans = []
      params.scan(LINK_PARAMETER_PATTERN) do
        match = Regexp.last_match
        spans.push(match.begin(2)..match.end(2)) if match[2]
      end
      spans
    end

    # @note A quote can cut the rel text the parser reads, so the text has to sit whole inside one
    #   parameter. A cut text names no relation of its own.
    def rel_cut_by_quote?(entry, params)
      rel = Gitlab::Utils::LinkHeaderParser::REL_PATTERN.match(entry)
      return false unless rel

      offset = entry.length - params.length
      start = rel.begin(0) - offset
      stop = rel.end(0) - offset

      parameter_spans(params).none? { |span| span.begin <= start && stop <= span.end }
    end

    # @note The parameters a scan reads, as spans of the params text.
    def parameter_spans(params)
      spans = []
      params.scan(LINK_PARAMETER_PATTERN) do
        match = Regexp.last_match
        spans.push(match.begin(0)..match.end(0))
      end
      spans
    end

    # @note A malformed entry is skipped because link_relations already drops and logs it.
    def own_next_relation(response)
      relation = nil

      response.headers['Link'].to_s.split(',').reverse_each do |entry|
        next unless link_entry_names_next?(entry)

        relation = Gitlab::Utils::LinkHeaderParser.new(entry).parse[:next]
        break if relation
      rescue URI::InvalidURIError
        next
      end

      relation
    end

    # @note An unclosed quoted value can join two entries, so each comma piece that holds a URI
    #   bracket is checked on its own.
    def split_next_relation?(response)
      response.headers['Link'].to_s.split(',').any? { |entry| entry.match?(/[<>]/) && link_entry_names_next?(entry) }
    end
  end
end
