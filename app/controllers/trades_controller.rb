class TradesController < ApplicationController
  before_action :authenticate_user!
  include Pagy::Method

  MAX_ADDRESSES = 500
  SELECT_MODES  = %w[selected first_n all].freeze

  # GET /trades
  def index
    @status_filter = params[:status].presence_in(%w[processing confirmed failed])
    scope = current_user.trades.recent.includes(:token, :address_record)
    case @status_filter
    when "processing"
      scope = scope.where(status: [ :pending, :broadcasting ])
    when "confirmed", "failed"
      scope = scope.where(status: @status_filter)
    end
    @pagy, @trades = pagy(scope, limit: 50)
  end

  # GET /trades/batch?batch_id=xxx
  def batch
    @batch_id = params[:batch_id].to_s
    @trades = current_user.trades.for_batch(@batch_id)
                .includes(:token, :address_record).order(:id)
    return redirect_to trades_path, alert: "未找到批次" if @trades.empty?

    @summary = Trade.batch_summary(@batch_id)
    @active  = @summary[:pending].positive? || @summary[:broadcasting].positive?
  end

  # GET /trades/new
  def new
    @tokens     = Token.bep20.order(:symbol)
    @to_count   = current_user.to_addresses.where.not(keystore: nil).count
    @from_count = current_user.from_addresses.where.not(keystore: nil).count

    @address_type = params[:address_type].to_s == "from" ? "from" : "to"
    @select_mode  = params[:select_mode].presence_in(SELECT_MODES) || "selected"
    @selected_ids = selected_ids(@address_type)

    address_scope = address_scope(@address_type)
    @pagy, @addresses = pagy(address_scope.order(:id), limit: 50)

    @form_values = {
      token_id:      params[:token_id],
      side:          params[:side].presence_in(%w[buy sell]) || "buy",
      amount_mode:   params[:amount_mode].presence_in(%w[bnb token_qty]) || "bnb",
      amount:        params[:amount].presence || "0.001",
      address_count: params[:address_count].presence || "10",
      select_mode:   @select_mode
    }
  end

  # POST /trades
  def create
    token       = Token.find(params[:token_id])
    side        = params[:side].to_s
    amount_mode = params[:amount_mode].to_s
    amount      = params[:amount].to_s.to_d
    password    = params[:execution_password].to_s
    address_type = params[:address_type].to_s

    raise ArgumentError, "请选择 BEP-20 代币" unless token.bep20?
    raise ArgumentError, "交易方向不正确" unless %w[buy sell].include?(side)
    raise ArgumentError, "数量模式不正确" unless %w[bnb token_qty].include?(amount_mode)
    raise ArgumentError, "数量必须大于 0" if amount <= 0
    raise ArgumentError, "执行密码至少 8 位" if password.length < 8
    raise ArgumentError, "地址类型不正确" unless %w[to from].include?(address_type)

    records = selected_addresses(address_type)
    raise ArgumentError, "没有可交易的地址" if records.empty?
    raise ArgumentError, "单次最多 #{MAX_ADDRESSES} 个地址" if records.size > MAX_ADDRESSES
    raise ArgumentError, "执行密码错误" unless WalletService.valid_password?(records.first, password)

    decimals   = amount_mode == "bnb" ? 18 : token.decimals.to_i
    amount_wei = (amount * (BigDecimal(10)**decimals)).to_i
    raise ArgumentError, "数量过小" if amount_wei <= 0

    batch_id = SecureRandom.uuid
    # 密码只在内存缓存中存活 10 分钟，Job 取用后即删
    Rails.cache.write("trade_pwd:#{batch_id}", password, expires_in: 10.minutes)

    trades = records.map do |record|
      Trade.create!(
        user: current_user,
        address_record: record,
        token: token,
        side: side,
        amount_mode: amount_mode,
        amount: amount_wei,
        batch_id: batch_id,
        status: :pending
      )
    end

    AuditService.log!(
      action: "trade_submitted",
      user: current_user,
      metadata: {
        batch_id: batch_id, count: trades.size, side: side, amount_mode: amount_mode,
        token: token.symbol, amount: amount.to_s, address_type: address_type,
        select_mode: params[:select_mode].to_s
      },
      request: request
    )

    TradeJob.perform_later(batch_id, current_user.id)

    redirect_to batch_trades_path(batch_id: batch_id),
                notice: "已提交 #{trades.size} 笔#{side == 'buy' ? '买入' : '卖出'}（批次 #{batch_id[0, 8]}），后台执行中"
  rescue ActiveRecord::RecordNotFound => e
    redirect_to new_trade_path, alert: "未找到记录：#{e.message}"
  rescue ArgumentError => e
    redirect_to new_trade_path, alert: e.message
  rescue StandardError => e
    Rails.logger.error("[TradesController#create] #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}")
    redirect_to new_trade_path, alert: "提交失败：#{e.message}"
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
