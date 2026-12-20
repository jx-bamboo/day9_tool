class ConsolidationsController < ApplicationController
  before_action :authenticate_user!
  include Pagy::Method

  MAX_ADDRESSES = 500
  SELECT_MODES  = %w[selected first_n all].freeze

  # GET /consolidations
  def index
    @status_filter = params[:status].presence_in(%w[processing confirmed failed])
    scope = current_user.consolidations.recent.includes(:token, :address_record)
    case @status_filter
    when "processing"
      scope = scope.where(status: [ :pending, :broadcasting ])
    when "confirmed", "failed"
      scope = scope.where(status: @status_filter)
    end
    @pagy, @consolidations = pagy(scope, limit: 50)
  end

  # GET /consolidations/batch?batch_id=xxx
  def batch
    @batch_id = params[:batch_id].to_s
    @consolidations = current_user.consolidations.for_batch(@batch_id)
                        .includes(:token, :address_record).order(:id)
    return redirect_to consolidations_path, alert: "未找到批次" if @consolidations.empty?

    @summary = Consolidation.batch_summary(@batch_id)
    @active  = @summary[:pending].positive? || @summary[:broadcasting].positive?
  end

  # GET /consolidations/new
  def new
    @tokens     = [ Token.native_for(56), *Token.bep20.order(:symbol) ]
    @to_count   = current_user.to_addresses.where.not(keystore: nil).count
    @from_count = current_user.from_addresses.where.not(keystore: nil).count

    @address_type = params[:address_type].to_s == "from" ? "from" : "to"
    @select_mode  = params[:select_mode].presence_in(SELECT_MODES) || "selected"
    @selected_ids = selected_ids(@address_type)

    address_scope = address_scope(@address_type)
    @pagy, @addresses = pagy(address_scope.order(:id), limit: 50)

    @form_values = {
      token_id:      params[:token_id],
      destination:   params[:destination_address].to_s,
      address_count: params[:address_count].presence || "10",
      select_mode:   @select_mode
    }
  end

  # POST /consolidations
  def create
    token       = Token.find(params[:token_id])
    destination = params[:destination_address].to_s.strip
    password    = params[:execution_password].to_s
    address_type = params[:address_type].to_s

    unless destination.match?(/\A0x[a-fA-F0-9]{40}\z/)
      raise ArgumentError, "目标地址格式不正确"
    end
    raise ArgumentError, "执行密码至少 8 位" if password.length < 8
    raise ArgumentError, "地址类型不正确" unless %w[to from].include?(address_type)

    records = selected_addresses(address_type)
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
        destination: destination, address_type: address_type,
        select_mode: params[:select_mode].to_s
      },
      request: request
    )

    ConsolidationJob.perform_later(batch_id, current_user.id)

    redirect_to batch_consolidations_path(batch_id: batch_id),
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

  def selected_addresses(address_type)
    scope = address_scope(address_type)
    mode  = params[:select_mode].to_s

    case mode
    when "all"
      scope.order(:id).limit(MAX_ADDRESSES).to_a
    when "first_n"
      count = params[:address_count].to_s.strip
      n = count.blank? || count.to_i <= 0 ? MAX_ADDRESSES : [ count.to_i, MAX_ADDRESSES ].min
      scope.order(:id).limit(n).to_a
    when "selected", ""
      ids = selected_ids(address_type)
      ids.any? ? scope.where(id: ids).order(:id).to_a : []
    else
      raise ArgumentError, "选择方式不正确"
    end
  end

  def selected_ids(address_type)
    key = address_type == "from" ? :from_address_ids : :to_address_ids
    Array(params[key]).reject(&:blank?).map(&:to_i).uniq
  end

  def address_scope(address_type)
    case address_type
    when "to"
      current_user.to_addresses.where.not(keystore: nil)
    when "from"
      current_user.from_addresses.where.not(keystore: nil)
    else
      raise ArgumentError, "地址类型不正确"
    end
  end
end
