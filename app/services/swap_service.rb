# PancakeSwap V2 交易封装：报价、买入/卖出 calldata、授权与余额查询
class SwapService
  ROUTERS = {
    56 => {
      router: "0x10ED43C718714eb63d5aA57B78B54704E256024E",
      wbnb:   "0xbb4CdB9CBd36B01bD1cBaEBF2De08d9173bc095c"
    },
    97 => {
      router: "0x9Ac64Cc6e4415144C455BD8E4837Fea55603e5c3",
      wbnb:   "0xae13d989daC2f0dEbFf460aC112a837C89BAa7cd"
    }
  }.freeze

  # 滑点保护：卖出/买入的滑点容忍度（0.2 = 20%），兼容带税代币
  SLIPPAGE = 0.2
  DEADLINE_SECONDS = 600
  MAX_UINT = (2**256) - 1
  QUOTE_ERROR = "无法获取报价：该代币在此网络没有 PancakeSwap 交易对或没有流动性".freeze

  ROUTER_ABI = [
    { "name" => "getAmountsOut", "type" => "function", "stateMutability" => "view",
      "inputs" => [
        { "name" => "amountIn", "type" => "uint256" },
        { "name" => "path", "type" => "address[]" }
      ],
      "outputs" => [ { "name" => "amounts", "type" => "uint256[]" } ] },
    { "name" => "getAmountsIn", "type" => "function", "stateMutability" => "view",
      "inputs" => [
        { "name" => "amountOut", "type" => "uint256" },
        { "name" => "path", "type" => "address[]" }
      ],
      "outputs" => [ { "name" => "amounts", "type" => "uint256[]" } ] },
    { "name" => "swapExactETHForTokensSupportingFeeOnTransferTokens", "type" => "function",
      "stateMutability" => "payable",
      "inputs" => [
        { "name" => "amountOutMin", "type" => "uint256" },
        { "name" => "path", "type" => "address[]" },
        { "name" => "to", "type" => "address" },
        { "name" => "deadline", "type" => "uint256" }
      ],
      "outputs" => [] },
    { "name" => "swapExactTokensForETHSupportingFeeOnTransferTokens", "type" => "function",
      "stateMutability" => "nonpayable",
      "inputs" => [
        { "name" => "amountIn", "type" => "uint256" },
        { "name" => "amountOutMin", "type" => "uint256" },
        { "name" => "path", "type" => "address[]" },
        { "name" => "to", "type" => "address" },
        { "name" => "deadline", "type" => "uint256" }
      ],
      "outputs" => [] }
  ].freeze

  TOKEN_ABI = [
    { "name" => "balanceOf", "type" => "function", "stateMutability" => "view",
      "inputs" => [ { "name" => "account", "type" => "address" } ],
      "outputs" => [ { "name" => "", "type" => "uint256" } ] },
    { "name" => "allowance", "type" => "function", "stateMutability" => "view",
      "inputs" => [
        { "name" => "owner", "type" => "address" },
        { "name" => "spender", "type" => "address" }
      ],
      "outputs" => [ { "name" => "", "type" => "uint256" } ] },
    { "name" => "approve", "type" => "function", "stateMutability" => "nonpayable",
      "inputs" => [
        { "name" => "spender", "type" => "address" },
        { "name" => "amount", "type" => "uint256" }
      ],
      "outputs" => [ { "name" => "", "type" => "bool" } ] }
  ].freeze

  attr_reader :router_address, :wbnb

  def initialize(client: BalanceService.client, chain_id: nil)
    chain_id = client.chain_id if chain_id.nil?
    config = ROUTERS[chain_id.to_i] || ROUTERS[56]
    @client = client
    @router_address = config[:router]
    @wbnb = config[:wbnb]
    @router = Eth::Contract.from_abi(abi: ROUTER_ABI, address: @router_address, name: "PancakeRouter")
  end

  def deadline
    Time.current.to_i + DEADLINE_SECONDS
  end

  # 买入：返回实际需要支付的 BNB（wei）；无报价时直接报错
  def buy_input(token_contract, amount, mode)
    if mode.to_s == "bnb"
      quoted = amounts_out(amount.to_i, [ @wbnb, token_contract ])
      raise ArgumentError, QUOTE_ERROR if quoted <= 0

      return amount.to_i
    end

    bnb_in = amounts_in(amount.to_i, [ @wbnb, token_contract ]).to_i
    raise ArgumentError, QUOTE_ERROR if bnb_in <= 0

    bnb_in
  end

  # 买入：返回 [bnb_in, calldata]
  def buy_calldata(token_contract, amount, mode, recipient, deadline = self.deadline)
    if mode.to_s == "bnb"
      bnb_in  = amount.to_i
      quoted  = amounts_out(bnb_in, [ @wbnb, token_contract ])
      raise ArgumentError, QUOTE_ERROR if quoted <= 0

      min_out = (quoted * (1 - SLIPPAGE)).to_i
    else
      bnb_in  = buy_input(token_contract, amount, mode)
      min_out = (amount.to_i * (1 - SLIPPAGE)).to_i
    end

    fn = @router.function("swapExactETHForTokensSupportingFeeOnTransferTokens", args: 4)
    data = fn.encode_call(min_out, [ @wbnb, token_contract ], recipient, deadline)

    [ bnb_in, data ]
  end

  # 卖出：返回需要卖出的代币数量（最小单位）；无报价时直接报错
  def sell_input(token_contract, amount, mode)
    if mode.to_s == "token_qty"
      quoted = amounts_out(amount.to_i, [ token_contract, @wbnb ])
      raise ArgumentError, QUOTE_ERROR if quoted <= 0

      return amount.to_i
    end

    token_in = amounts_in(amount.to_i, [ token_contract, @wbnb ]).to_i
    raise ArgumentError, QUOTE_ERROR if token_in <= 0

    token_in
  end

  # 卖出：返回 [token_in, calldata]
  def sell_calldata(token_contract, amount, mode, recipient, deadline = self.deadline)
    if mode.to_s == "token_qty"
      token_in = amount.to_i
      quoted   = amounts_out(token_in, [ token_contract, @wbnb ])
      raise ArgumentError, QUOTE_ERROR if quoted <= 0

      min_out = (quoted * (1 - SLIPPAGE)).to_i
    else
      token_in = sell_input(token_contract, amount, mode)
      min_out  = (amount.to_i * (1 - SLIPPAGE)).to_i
    end

    fn = @router.function("swapExactTokensForETHSupportingFeeOnTransferTokens", args: 5)
    data = fn.encode_call(token_in, min_out, [ token_contract, @wbnb ], recipient, deadline)

    [ token_in, data ]
  end

  def balance_of(token_contract, owner)
    @client.call(erc20(token_contract), "balanceOf", owner).to_i
  end

  def allowance(token_contract, owner)
    @client.call(erc20(token_contract), "allowance", owner, @router_address).to_i
  end

  def approve_data(token_contract)
    erc20(token_contract).function("approve", args: 2).encode_call(@router_address, MAX_UINT)
  end

  private

  def erc20(token_contract)
    Eth::Contract.from_abi(abi: TOKEN_ABI, address: token_contract, name: "Bep20")
  end

  def amounts_out(amount_in, path)
    @client.call(@router, "getAmountsOut", amount_in.to_i, path)&.last.to_i
  rescue StandardError => e
    Rails.logger.warn("[SwapService][getAmountsOut] #{e.class}: #{e.message}")
    0
  end

  def amounts_in(amount_out, path)
    @client.call(@router, "getAmountsIn", amount_out.to_i, path)&.first.to_i
  rescue StandardError => e
    Rails.logger.warn("[SwapService][getAmountsIn] #{e.class}: #{e.message}")
    0
  end
end
