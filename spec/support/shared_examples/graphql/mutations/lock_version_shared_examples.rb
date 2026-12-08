# frozen_string_literal: true

# Requires `current_user`, `issuable`, `mutation_name`, `object_field`, `base_input`,
# `update_service_class`, `conflict_message`, and `description_input(description)`.
RSpec.shared_examples 'an update mutation checking lockVersion' do
  let!(:read_lock_version) { issuable.reload.lock_version }

  def run_mutation(input)
    mutation = graphql_mutation(mutation_name, base_input.merge(input), "#{object_field} { lockVersion } errors")
    post_graphql_mutation(mutation, current_user: current_user)

    graphql_mutation_response(mutation_name)
  end

  def edit_concurrently
    issuable.class.find(issuable.id).update!(description: 'concurrent edit')
  end

  it 'updates the description and returns the new lockVersion when it matches', :aggregate_failures do
    response = run_mutation(description_input('new description').merge('lockVersion' => read_lock_version))

    expect(graphql_errors).to be_blank
    expect(response['errors']).to be_empty
    expect(response[object_field]['lockVersion']).to eq(read_lock_version + 1)
    expect(issuable.reload.description).to eq('new description')
  end

  it 'returns the current object and a conflict error when lockVersion is stale', :aggregate_failures do
    edit_concurrently

    response = run_mutation(description_input('new description').merge('lockVersion' => read_lock_version))

    expect(graphql_errors).to be_blank
    expect(response['errors']).to contain_exactly(conflict_message)
    expect(response[object_field]['lockVersion']).to eq(read_lock_version + 1)
    expect(issuable.reload.description).to eq('concurrent edit')
  end

  it 'updates as before when lockVersion is omitted', :aggregate_failures do
    edit_concurrently

    response = run_mutation(description_input('new description'))

    expect(graphql_errors).to be_blank
    expect(response['errors']).to be_empty
    expect(issuable.reload.description).to eq('new description')
  end

  it 'returns a conflict error when the object changes during the request', :aggregate_failures do
    allow_next_instance_of(update_service_class) do |service|
      allow(service).to receive(:execute).and_wrap_original do |original, *args|
        edit_concurrently

        original.call(*args)
      end
    end

    response = run_mutation(description_input('new description'))

    expect(graphql_errors).to be_blank
    expect(response['errors']).to contain_exactly(conflict_message)
    expect(response[object_field]['lockVersion']).to eq(read_lock_version + 1)
    expect(issuable.reload.description).to eq('concurrent edit')
  end

  it 'rejects a null lockVersion' do
    run_mutation(description_input('new description').merge('lockVersion' => nil))

    expect(graphql_errors).to include(a_hash_including('message' => a_string_including('lockVersion')))
    expect(issuable.reload.description).not_to eq('new description')
  end

  it 'rejects a negative lockVersion' do
    run_mutation(description_input('new description').merge('lockVersion' => -1))

    expect(graphql_errors).to include(a_hash_including('message' => a_string_including('lockVersion')))
    expect(issuable.reload.description).not_to eq('new description')
  end
end
