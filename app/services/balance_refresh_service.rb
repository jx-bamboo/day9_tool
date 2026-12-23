# 刷新单个地址余额：网页(BscScan) → Etherscan API → RPC API 逐级回退
class BalanceRefreshService
  MAX_API_RETRIES = 2

  Result = Struct.new(:ok, :sources, :web_unavailable, :etherscan_unavailable, :error, keyword_init: true) do
    def ok? = !!ok
  end

  def initialize(tokens: Token.active)
    @tokens = tokens
  end

  def refresh(record, allow_web: true, allow_etherscan: true)
    web_unavailable = false
    etherscan_unavailable = false
    sources = []

    bnb = nil
    balances = {}

    # 1. 网页抓取
    if allow_web
      web = WebBalanceService.fetch(record.address, tokens: @tokens.bep20)
      if web.ok?
        if web.bnb
          bnb = web.bnb
          sources << :web
        end
        web.balances.each do |symbol, value|
          balances[symbol] = value.to_s("F")
          sources << :web
        end
      else
        web_unavailable = true
        Rails.logger.info("[BalanceRefreshService] web failed #{record.address}: #{web.error}")
      end
    end

    missing_bnb = bnb.nil?
    missing_tokens = @tokens.bep20.reject { |token| balances.key?(token.symbol) }

    # 2. Etherscan API（只补网页缺失的部分）
    if allow_etherscan && (missing_bnb || missing_tokens.any?)
      eth = EtherscanBalanceService.fetch(record.address, tokens: missing_tokens)
      if eth.ok?
        if missing_bnb
          bnb = eth.bnb
          sources << :etherscan
        end
        missing_tokens.each do |token|
          next unless eth.balances.key?(token.symbol)

          balances[token.symbol] = eth.balances[token.symbol].to_s("F")
          sources << :etherscan
        end
      else
        etherscan_unavailable = true
        Rails.logger.info("[BalanceRefreshService] etherscan failed #{record.address}: #{eth.error}")
      end
    end

    missing_bnb = bnb.nil?
    missing_tokens = @tokens.bep20.reject { |token| balances.key?(token.symbol) }

    # 3. RPC API 兜底（Infura）
    if missing_bnb || missing_tokens.any?
      begin
        if missing_bnb
          bnb = with_retry { BalanceService.fetch_bnb(record.address) }
          sources << :api
        end

        missing_tokens.each do |token|
          balances[token.symbol] = with_retry { BalanceService.fetch_token(record.address, token) }.to_s("F")
          sources << :api
        end
      rescue StandardError => e
        Rails.logger.error("[BalanceRefreshService] api failed #{record.address}: #{e.class}: #{e.message}")
        return Result.new(
          ok: false, sources: sources.uniq,
          web_unavailable: web_unavailable, etherscan_unavailable: etherscan_unavailable,
          error: "#{e.class}: #{e.message}"
        )
      end
    end

    record.update!(
      bnb_balance: bnb,
      token_balances: balances,
      balance_checked_at: Time.current
    )

    Result.new(
      ok: true,
      sources: sources.uniq,
      web_unavailable: web_unavailable,
      etherscan_unavailable: etherscan_unavailable
    )
  rescue StandardError => e
    Result.new(
      ok: false, sources: sources,
      web_unavailable: web_unavailable,
      etherscan_unavailable: etherscan_unavailable,
      error: "#{e.class}: #{e.message}"
    )
  end

  private

  def with_retry
    attempts = 0
    begin
      yield
    rescue StandardError
      attempts += 1
      sleep(0.3 * attempts)
      retry if attempts <= MAX_API_RETRIES
      raise
    end
  end
end
