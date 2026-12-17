class ConsolidationsController < ApplicationController
  before_action :authenticate_user!
  include Pagy::Method

  MAX_ADDRESSES = 500

  # GET /consolidations
  def index
    @pagy, @consolidations = pagy(
      current_user.consolidations.recent.includes(:token, :address_record),
      limit: 50
    )
  end

  # GET /consolidations/new
  def new
    @tokens     = [ Token.native_for(56), *Token.bep20.order(:symbol) ]
    @to_count   = current_user.to_addresses.where.not(keystore: nil).count
    @from_count = current_user.from_addresses.where.not(keystore: nil).count
  end

  # POST /consolidations
  def create
    token       = Token.find(params[:token_id])
    destination = params[:destination_address].to_s.strip
    password    = params[:execution_password].to_s

    unless destination.match?(/\A0x[a-fA-F0-9]{40}\z/)
      raise ArgumentError, "目标地址格式不正确"
    end
    raise ArgumentError, "执行密码至少 8 位" if password.length < 8

    records = selected_addresses
    raise ArgumentError, "没有可归拢的地址" if records.empty?
    raise ArgumentError, "单次最多 #{MAX_ADDRESSES} 个地址" if records.size > MAX_ADDRESSES
    raise ArgumentError, "执行密码错误" unless WalletService.valid_password?(records.first, password)

    batch_id = SecureRandom.uuid
    Rails.cache.write("consolidate_pwd:#{batch_id}", password, expires_in: 10.minutes)

    items = records.map do |record|
      Consolidation.create!(
        user: current_user,
        address_record: record,
        token: token,
        destination_address: destination,
        batch_id: batch_id,
        status: :pending
      )
    end

    AuditService.log!(
      action: "consolidation_submitted",
      user: current_user,
      metadata: {
        batch_id: batch_id, count: items.size, token: token.symbol,
        destination: destination, address_type: params[:address_type]
      },
      request: request
    )

    ConsolidationJob.perform_later(batch_id, current_user.id)

    redirect_to consolidations_path,
                notice: "已提交 #{items.size} 个地址的归拢（批次 #{batch_id[0, 8]}），后台执行中"
  rescue ActiveRecord::RecordNotFound => e
    redirect_to new_consolidation_path, alert: "未找到记录：#{e.message}"
  rescue ArgumentError => e
    redirect_to new_consolidation_path, alert: e.message
  rescue StandardError => e
    Rails.logger.error("[ConsolidationsController#create] #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}")
    redirect_to new_consolidation_path, alert: "提交失败：#{e.message}"
  end

  private

  def selected_addresses
    scope = address_scope
    ids = Array(params[:address_ids]).reject(&:blank?).map(&:to_i).uniq
    return scope.where(id: ids).to_a if ids.any?

    count = params[:address_count].to_s.strip
    return scope.limit(MAX_ADDRESSES).to_a if count.blank? || count.to_i <= 0

    scope.limit([ count.to_i, MAX_ADDRESSES ].min).to_a
  end

  def address_scope
    case params[:address_type].to_s
    when "to"
      current_user.to_addresses.where.not(keystore: nil).order(:id)
    when "from"
      current_user.from_addresses.where.not(keystore: nil).order(:id)
    else
      raise ArgumentError, "地址类型不正确"
    end
  end
end
