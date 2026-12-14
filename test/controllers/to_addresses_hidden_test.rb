require "test_helper"

class ToAddressesHiddenTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  self.fixture_table_names = []

  setup do
    @user = User.create!(
      email: "to-hidden-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123",
      confirmed_at: Time.current
    )
    sign_in @user

    @visible = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")
    @hidden  = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", hidden: true)
  end

  test "index defaults to non hidden addresses" do
    get to_addresses_path

    assert_response :success
    assert_includes response.body, @visible.short_address
    assert_not_includes response.body, @hidden.short_address
  end

  test "index can show hidden addresses" do
    get to_addresses_path(hidden: 1)

    assert_response :success
    assert_includes response.body, @hidden.short_address
    assert_not_includes response.body, @visible.short_address
  end

  test "hide hides a visible address" do
    patch hide_to_address_path(@visible)

    assert_redirected_to to_addresses_url
    assert @visible.reload.hidden?
    assert AuditLog.exists?(action: "to_address_hidden", auditable_type: "ToAddress", auditable_id: @visible.id)
  end

  test "unhide reveals a hidden address" do
    patch unhide_to_address_path(@hidden)

    assert_redirected_to to_addresses_url(hidden: 1)
    assert_not @hidden.reload.hidden?
    assert AuditLog.exists?(action: "to_address_unhidden", auditable_type: "ToAddress", auditable_id: @hidden.id)
  end

  test "bulk hide hides only the selected visible addresses" do
    other = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}")

    patch bulk_hide_to_addresses_path, params: { ids: [ @visible.id, @hidden.id ] }

    assert_redirected_to to_addresses_url
    assert @visible.reload.hidden?
    assert @hidden.reload.hidden?
    assert_not other.reload.hidden?
  end

  test "bulk unhide shows only the selected hidden addresses" do
    other = ToAddress.create!(user: @user, address: "0x#{SecureRandom.hex(20)}", hidden: true)

    patch bulk_unhide_to_addresses_path, params: { ids: [ @hidden.id, @visible.id ] }

    assert_redirected_to to_addresses_url(hidden: 1)
    assert_not @hidden.reload.hidden?
    assert_not @visible.reload.hidden?
    assert other.reload.hidden?
  end

  test "bulk hide without selection does not fail" do
    patch bulk_hide_to_addresses_path, params: { ids: [] }

    assert_response :redirect
    assert_not @visible.reload.hidden?
  end

  test "bulk hide ignores other users addresses" do
    other_user = User.create!(
      email: "other-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123",
      confirmed_at: Time.current
    )
    foreign = ToAddress.create!(user: other_user, address: "0x#{SecureRandom.hex(20)}")

    patch bulk_hide_to_addresses_path, params: { ids: [ foreign.id ] }

    assert_not foreign.reload.hidden?
  end

  test "dispatch page lists visible addresses only by default" do
    get new_dispatch_transfers_path

    assert_response :success
    assert_includes response.body, @visible.short_address
    assert_not_includes response.body, @hidden.short_address
  end

  test "dispatch page can include hidden addresses" do
    get new_dispatch_transfers_path(show_hidden: 1)

    assert_response :success
    assert_includes response.body, @hidden.short_address
  end

  test "dispatch page shows 50 recipients per page" do
    other_user = User.create!(
      email: "page-#{SecureRandom.hex(4)}@example.com",
      password: "password123", password_confirmation: "password123",
      confirmed_at: Time.current
    )
    sign_in other_user

    addresses = (1..55).map do |i|
      ToAddress.create!(user: other_user, address: format("0x%040x", 1000 + i))
    end

    get new_dispatch_transfers_path

    assert_response :success
    assert_includes response.body, addresses[0].short_address
    assert_includes response.body, addresses[49].short_address
    assert_not_includes response.body, addresses[50].short_address
  end
end
