# frozen_string_literal: true

FactoryBot.define do
  factory :finding_map, class: '::Security::Ingestion::FindingMap' do
    report_finding factory: :ci_reports_security_finding
    pipeline factory: :ci_pipeline
    tracked_context { association(:security_project_tracked_context, :tracked, project: pipeline.project) }

    security_finding do
      scan = association(:security_scan, build: association(:ci_build, :success, pipeline: pipeline))
      scanner = association(:vulnerabilities_scanner, project: pipeline.project)
      association(:security_finding, scan: scan, scanner: scanner)
    end

    trait :with_finding do
      finding do
        association(:vulnerabilities_finding, project: pipeline.project, severity: security_finding.severity)
      end
    end

    trait :new_record do
      with_finding

      new_record { true }
      vulnerability { association(:vulnerability, project: pipeline.project) }
    end

    initialize_with do
      ::Security::Ingestion::FindingMap.new(*attributes.values_at(:pipeline, :tracked_context, :security_finding,
        :report_finding)).tap do |object|
        object.finding_id = attributes[:finding]&.id
        object.vulnerability_id = attributes[:vulnerability]&.id
        object.new_record = attributes[:new_record]
        object.identifier_ids = attributes[:identifier_ids].to_a
      end
    end

    skip_create
  end
end
