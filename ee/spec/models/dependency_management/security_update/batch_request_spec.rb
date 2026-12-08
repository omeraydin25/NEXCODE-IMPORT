# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::BatchRequest, feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:vulnerability) do
    create(:vulnerability, :with_finding, :detected, project: project, report_type: :dependency_scanning)
  end

  def request_for(name, input_file_path: 'Cargo.lock', package_manager: 'cargo')
    occurrence = create(:sbom_occurrence, project: project, package_manager: package_manager,
      input_file_path: input_file_path, component_name: name)

    DependencyManagement::SecurityUpdate::Request.new(sbom_occurrence: occurrence, vulnerability: vulnerability)
  end

  it 'names one branch per lockfile' do
    batch = described_class.new(requests: [request_for('smallvec'), request_for('regex')])

    expect(batch.source_ref).to eq('dependency-management/batch/cargo/cargo-lock-13ee4b22')
  end

  it 'sanitises a nested lockfile path into the branch name' do
    batch = described_class.new(
      requests: [request_for('rack', input_file_path: 'api/Gemfile.lock', package_manager: 'bundler')]
    )

    expect(batch.source_ref).to eq('dependency-management/batch/bundler/api-gemfile-lock-a3cd00d8')
  end

  it 'gives lockfile paths that sanitise alike different branches' do
    expect(described_class.source_ref_for('bundler', 'services/api_v1/Gemfile.lock'))
      .to eq('dependency-management/batch/bundler/services-api-v1-gemfile-lock-6c1cf4ea')
    expect(described_class.source_ref_for('bundler', 'services/api-v1/Gemfile.lock'))
      .to eq('dependency-management/batch/bundler/services-api-v1-gemfile-lock-d0260a70')
  end

  it 'fits the longest lockfile path in a merge request source branch' do
    source_ref = described_class.source_ref_for('bundler', "#{'a' * 1011}/Gemfile.lock")

    expect(source_ref).to eq("dependency-management/batch/bundler/#{'a' * 100}-7783db19")
    expect(source_ref.length).to be <= 255
  end

  it 'keeps the dependencies and pairs in submission order' do
    first = request_for('smallvec')
    second = request_for('regex')

    batch = described_class.new(requests: [first, second])

    expect(batch.dependency_names).to eq(%w[smallvec regex])
    expect(batch.remediation_pairs).to eq([
      { occurrence_id: first.sbom_occurrence.id, vulnerability_id: vulnerability.id },
      { occurrence_id: second.sbom_occurrence.id, vulnerability_id: vulnerability.id }
    ])
  end

  it 'names a dependency once when two of its occurrences share the lockfile' do
    batch = described_class.new(requests: [request_for('smallvec'), request_for('smallvec'), request_for('regex')])

    expect(batch.dependency_names).to eq(%w[smallvec regex])
    expect(batch.remediation_pairs.size).to eq(3)
  end

  it 'rejects requests for another lockfile of the same package manager' do
    requests = [request_for('smallvec'), request_for('regex', input_file_path: 'crates/Cargo.lock')]

    expect { described_class.new(requests: requests) }
      .to raise_error(ArgumentError, /one project, package manager and lockfile/)
  end

  it 'rejects requests for another package manager at the same lockfile path' do
    requests = [request_for('smallvec'), request_for('regex', package_manager: 'npm')]

    expect { described_class.new(requests: requests) }
      .to raise_error(ArgumentError, /one project, package manager and lockfile/)
  end

  it 'rejects requests from another project' do
    other_project = create(:project)
    other_vulnerability = create(:vulnerability, :with_finding, :detected, project: other_project,
      report_type: :dependency_scanning)
    occurrence = create(:sbom_occurrence, project: other_project, package_manager: 'cargo',
      input_file_path: 'Cargo.lock', component_name: 'regex')
    other = DependencyManagement::SecurityUpdate::Request.new(sbom_occurrence: occurrence,
      vulnerability: other_vulnerability)

    expect { described_class.new(requests: [request_for('smallvec'), other]) }
      .to raise_error(ArgumentError, /one project, package manager and lockfile/)
  end

  it 'rejects an empty batch' do
    expect { described_class.new(requests: []) }.to raise_error(ArgumentError, /requests are required/)
  end

  it 'recognises batch branches but not single-dependency ones' do
    expect(described_class.batch_branch?('dependency-management/batch/cargo/cargo-lock')).to be(true)
    expect(described_class.batch_branch?('dependency-management/batch-1.x')).to be(false)
  end
end
