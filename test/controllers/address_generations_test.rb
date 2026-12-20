require "test_helper"

class AddressGenerationsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "gen-test-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    sign_in @user
  end

  test "to address generation is queued in the background and redirects to progress" do
    assert_difference("AddressGeneration.count", 1) do
      assert_enqueued_jobs 1, only: AddressGenerationJob do
        post to_addresses_path, params: {
          count: 5,
          encryption_password: "password123",
          encryption_password_confirmation: "password123"
        }
      end
    end

    generation = AddressGeneration.order(:id).last
    assert_equal "to", generation.address_type
    assert_equal 5, generation.count
    assert_redirected_to address_generation_path(generation)
  end

  test "from address generation is queued in the background and redirects to progress" do
    assert_difference("AddressGeneration.count", 1) do
      assert_enqueued_jobs 1, only: AddressGenerationJob do
        post from_addresses_path, params: {
          count: 3,
          encryption_password: "password123",
          encryption_password_confirmation: "password123"
        }
      end
    end

    generation = AddressGeneration.order(:id).last
    assert_equal "from", generation.address_type
    assert_redirected_to address_generation_path(generation)
  end

  test "progress page renders and subscribes to the generation stream" do
    generation = @user.address_generations.create!(address_type: "to", count: 5, generated_count: 2, status: :running)

    get address_generation_path(generation)

    assert_response :success
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_match(/2 \/ 5/, response.body)
    assert_select "meta[http-equiv='refresh']"
  end

  test "completed progress page does not auto refresh" do
    generation = @user.address_generations.create!(address_type: "to", count: 2, generated_count: 2, status: :completed)

    get address_generation_path(generation)

    assert_response :success
    assert_select "meta[http-equiv='refresh']", count: 0
  end

  test "invalid count is rejected" do
    assert_no_difference("AddressGeneration.count") do
      post to_addresses_path, params: {
        count: 0,
        encryption_password: "password123",
        encryption_password_confirmation: "password123"
      }
    end

    assert_redirected_to to_addresses_path
  end

  test "other users cannot see the progress page" do
    other = User.create!(
      email: "gen-other-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123", confirmed_at: Time.current
    )
    generation = other.address_generations.create!(address_type: "to", count: 1)

    get address_generation_path(generation)

    assert_response :not_found
  end
end
