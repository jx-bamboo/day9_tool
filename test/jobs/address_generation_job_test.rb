require "test_helper"

class AddressGenerationJobTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "gen-job-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
  end

  test "generates the requested addresses and marks the generation completed" do
    generation = @user.address_generations.create!(address_type: "to", count: 2)

    assert_difference("ToAddress.count", 2) do
      run_job(generation)
    end

    generation.reload
    assert generation.completed?
    assert_equal 2, generation.generated_count
    assert generation.finished_at.present?
    assert AuditLog.exists?(action: "to_addresses_generated")
  end

  test "generates distribution addresses when address_type is from" do
    generation = @user.address_generations.create!(address_type: "from", count: 1)

    assert_difference("FromAddress.count", 1) do
      run_job(generation)
    end

    assert generation.reload.completed?
  end

  test "fails the generation when the cached password is missing" do
    generation = @user.address_generations.create!(address_type: "to", count: 1)

    run_job(generation, password: nil)

    generation.reload
    assert generation.failed?
    assert_match(/加密密码已过期/, generation.error_message)
    assert_equal 0, generation.generated_count
  end

  private

  def run_job(generation, password: "password123")
    store = ActiveSupport::Cache::MemoryStore.new
    store.write("generation_pwd:#{generation.id}", password) if password

    original = Rails.method(:cache)
    Rails.define_singleton_method(:cache) { store }
    AddressGenerationJob.perform_now(generation.id)
  ensure
    Rails.define_singleton_method(:cache, original)
  end
end
