require "test_helper"

# 重点回归：BEP-20 的 gas limit 不能写死 80k。
# 线上「天秤」代币单笔 transfer 实测需要约 92k gas（带税/自动兑换合约），
# 固定 80k 会导致交易上链后 execution reverted。
class DistributionJobTest < ActiveJob::TestCase
  # 本测试只用桩对象，不依赖 fixtures（现有 fixtures 缺 user_id，加载会失败）
  self.fixture_table_names = []

  TokenStub = Struct.new(:contract_address, :symbol, :decimals) do
    def native? = false
    def decimals_factor = 10**decimals
  end

  FromStub    = Struct.new(:address)
  TransferStub = Struct.new(:amount)

  class FakeClient
    attr_reader :calls

    def initialize(result: nil, error: nil)
      @result = result
      @error  = error
      @calls  = []
    end

    def eth_estimate_gas(*args)
      @calls << args.first
      raise @error if @error

      { "jsonrpc" => "2.0", "id" => 1, "result" => @result }
    end
  end

  setup do
    @job   = DistributionJob.new
    @token = TokenStub.new("0x3cf98f15368cb6335ec33cbb22cd5fcd122f7777", "天秤", 18)
    @data  = "0xa9059cbb" + ("0" * 24) + ("11" * 20) + format("%064x", 10**18)
  end

  test "erc20 gas limit covers taxable token transfers (~92k) instead of the old 80k" do
    client = FakeClient.new(result: "0x16796") # 92_054

    gas = @job.send(:erc20_gas_limit, client, "0x4A6E744f39ad16bBadb169095A8771B6f001cEfc", @token, @data)

    assert_operator gas, :>, 92_054
    assert_operator gas, :>=, DistributionJob::GAS_LIMIT_ERC20_MIN
    assert_not_equal 80_000, gas
  end

  test "erc20 gas limit has a floor for plain transfers" do
    client = FakeClient.new(result: "0x5208") # 21_000

    gas = @job.send(:erc20_gas_limit, client, "0xabc", @token, @data)

    assert_equal DistributionJob::GAS_LIMIT_ERC20_MIN, gas
  end

  test "erc20 gas limit is capped" do
    client = FakeClient.new(result: format("0x%x", 5_000_000))

    gas = @job.send(:erc20_gas_limit, client, "0xabc", @token, @data)

    assert_equal DistributionJob::GAS_LIMIT_ERC20_MAX, gas
  end

  test "erc20 gas limit falls back when estimation returns nothing usable" do
    client = FakeClient.new(result: "0x0")

    assert_equal DistributionJob::GAS_LIMIT_ERC20_FALLBACK,
                 @job.send(:erc20_gas_limit, client, "0xabc", @token, @data)
  end

  test "erc20 gas limit aborts before broadcasting when the call would revert" do
    client = FakeClient.new(error: Eth::Client::RpcError.new("execution reverted"))

    assert_raises(DistributionJob::EstimateFailed) do
      @job.send(:erc20_gas_limit, client, "0xabc", @token, @data)
    end
  end

  test "token balance pre-check blocks a batch that cannot be paid" do
    transfers = [ TransferStub.new(BigDecimal("2e18")), TransferStub.new(BigDecimal("2e18")) ]

    with_fetch_token(BigDecimal("3")) do
      result = @job.send(:check_token_balance, FromStub.new("0xabc"), @token, transfers)

      assert_not result[:ok]
      assert_match(/余额不足/, result[:reason])
      assert_match(/天秤/, result[:reason])
    end
  end

  test "token balance pre-check passes when balance is enough" do
    transfers = [ TransferStub.new(BigDecimal("3e18")) ]

    with_fetch_token(BigDecimal("100")) do
      assert @job.send(:check_token_balance, FromStub.new("0xabc"), @token, transfers)[:ok]
    end
  end

  test "token balance pre-check does not block the batch when RPC fails" do
    transfers = [ TransferStub.new(BigDecimal("1e18")) ]

    with_fetch_token(->(*) { raise IOError, "rpc down" }) do
      assert @job.send(:check_token_balance, FromStub.new("0xabc"), @token, transfers)[:ok]
    end
  end

  private

  # minitest 6 移除了 minitest/mock，这里手写一个最小 stub
  def with_fetch_token(value)
    original = BalanceService.method(:fetch_token)
    BalanceService.define_singleton_method(:fetch_token) do |address, token|
      value.respond_to?(:call) ? value.call(address, token) : value
    end
    yield
  ensure
    BalanceService.define_singleton_method(:fetch_token, original)
  end

  public

  test "erc20 transfer calldata is a well-formed transfer(address,uint256)" do
    data = @job.send(:erc20_transfer_data, "0x00b69aa76bec154e37d06a39bf736eb9d002c0f5", 10**18)

    assert_equal "0xa9059cbb", data[0, 10]
    assert_equal 128, data[10..].length
    assert_equal "00b69aa76bec154e37d06a39bf736eb9d002c0f5", data[10, 64][-40..]
    assert_equal 10**18, data[74, 64].to_i(16)
  end
end
