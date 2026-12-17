class TradesController < ApplicationController
  before_action :authenticate_user!
  include Pagy::Method

  MAX_ADDRESSES = 500

  # GET /trades
  def index
    @pagy, @trades = pagy(
      current_user.trades.recent.includes(:token, :address_record),
      limit: 50
    )
  end

  # GET /trades/new
  def new
    @tokens    = Token.bep20.order(:symbol)
    @to_count  = current_user.to_addresses.where.not(keystore: nil).count
    @from_count = current_user.from_addresses.where.not(keystore: nil).count
  end

  # POST /trades
  def create
    token       = Token.find(params[:token_id])
    side        = params[:side].to_s
    amount_mode = params[:amount_mode].to_s
    amount      = params[:amount].to_s.to_d
    password    = params[:execution_password].to_s

    raise ArgumentError, "请选择 BEP-20 代币" unless token.bep20?
    raise ArgumentError, "交易方向不正确" unless %w[buy sell].include?(side)
    raise ArgumentError, "数量模式不正确" unless %w[bnb token_qty].include?(amount_mode)
    raise ArgumentError, "数量必须大于 0" if amount <= 0
    raise ArgumentError, "执行密码至少 8 位" if password.length < 8

    records = selected_addresses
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
        token: token.symbol, amount: amount.to_s, address_type: params[:address_type]
      },
      request: request
    )

    TradeJob.perform_later(batch_id, current_user.id)

    redirect_to trades_path,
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
