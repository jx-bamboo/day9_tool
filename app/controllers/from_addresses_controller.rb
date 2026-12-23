class FromAddressesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_from_address, only: %i[ show edit update destroy ]
  include Pagy::Method

  # GET /from_addresses or /from_addresses.json
  def index
    # @from_addresses = FromAddress.all
    @pagy, @from_addresses = pagy(current_user.from_addresses, limit: 20)
  end

  # GET /from_addresses/1 or /from_addresses/1.json
  def show
  end

  # GET /from_addresses/new
  def new
    @from_address = FromAddress.new
  end

  # GET /from_addresses/1/edit
  def edit
  end

  # POST /from_addresses or /from_addresses.json
  #   def create
  #     @from_address = FromAddress.new(from_address_params)
  #
  #     respond_to do |format|
  #       if @from_address.save
  #         format.html { redirect_to @from_address, notice: "From address was successfully created." }
  #         format.json { render :show, status: :created, location: @from_address }
  #       else
  #         format.html { render :new, status: :unprocessable_content }
  #         format.json { render json: @from_address.errors, status: :unprocessable_content }
  #       end
  #     end
  #   end
  # 覆盖 scaffold 的 create，支持批量生成
  def create
    count    = params[:count].to_i
    password = params[:encryption_password]

    if params[:encryption_password] != params[:encryption_password_confirmation]
      return redirect_to from_addresses_path, alert: "两次密码不一致"
    end

    if count < 1 || count > 500 || password.to_s.length < 8
      return redirect_to from_addresses_path, alert: "数量 1~500 且密码 ≥ 8 位"
    end

    generation = current_user.address_generations.create!(
      address_type: "from", count: count, status: :pending
    )
    Rails.cache.write("generation_pwd:#{generation.id}", password, expires_in: 1.hour)
    AddressGenerationJob.perform_later(generation.id)

    redirect_to address_generation_path(generation),
                notice: "已提交生成 #{count} 个分发地址，正在后台生成"
  rescue => e
    redirect_to from_addresses_path, alert: e.message
  end

  # PATCH/PUT /from_addresses/1 or /from_addresses/1.json
  def update
    respond_to do |format|
      if @from_address.update(from_address_params)
        format.html { redirect_to @from_address, notice: "From address was successfully updated.", status: :see_other }
        format.json { render :show, status: :ok, location: @from_address }
      else
        format.html { render :edit, status: :unprocessable_content }
        format.json { render json: @from_address.errors, status: :unprocessable_content }
      end
    end
  end

  # DELETE /from_addresses/1 or /from_addresses/1.json
  def destroy
    @from_address.destroy!
    AuditService.log!(
      action: "from_address_deleted",
      user: current_user,
      auditable: @from_address,
      metadata: { address: @from_address.address },
      request: request
    )

    respond_to do |format|
      format.html { redirect_to from_addresses_path, notice: "From address was successfully destroyed.", status: :see_other }
      format.json { head :no_content }
    end
  end

  # 单条导入
  def import
    # GET 显示导入表单
  end

  def do_import
    private_key = params[:private_key].to_s.strip
    password    = params[:encryption_password]

    if private_key.blank? || password.to_s.length < 8
      return redirect_to from_addresses_path, alert: "私钥与密码不能为空，密码 ≥ 8 位"
    end

    data = WalletService.import_one(private_key_hex: private_key, password: password)
    FromAddress.create!(data.merge(user: current_user))

    AuditService.log!(
      action: "from_address_imported",
      user: current_user,
      request: request,
      auditable: @from_address,
      metadata: { address: data[:address] }
    )
    redirect_to from_addresses_path, notice: "导入成功"
  rescue => e
    redirect_to from_addresses_path, alert: "导入失败：#{e.message}"
  end

  # 批量刷新余额（后台任务 + 进度页）
  def refresh_balances
    ids = Array(params[:ids]).reject(&:blank?).map(&:to_i).uniq
    scope = current_user.from_addresses
    scope = scope.where(id: ids) if ids.any?

    if scope.empty?
      return redirect_to from_addresses_path, alert: "没有可刷新的分发地址"
    end

    refresh = current_user.balance_refreshes.create!(
      address_type: "from",
      address_ids: ids.any? ? ids : nil,
      total_count: scope.count,
      status: :pending
    )
    BalanceRefreshJob.perform_later(refresh.id)
    redirect_to balance_refresh_path(refresh), notice: "已提交 #{refresh.total_count} 个分发地址余额刷新，正在后台处理"
  end

  def qr
    render json: { address: @record.address }
  end

  def backup_keystore
    password = params[:execution_password].to_s

    if password.length < 8
      return redirect_to from_addresses_path, alert: "执行密码至少 8 位"
    end

    scope = current_user.from_addresses.where.not(keystore: nil)
    if scope.empty?
      return redirect_to from_addresses_path, alert: "没有可备份的地址（全部无加密私钥）"
    end

    backup = current_user.keystore_backups.create!(
      address_type: "from", total_count: scope.count, status: :pending
    )
    Rails.cache.write("keystore_backup_pwd:#{backup.id}", password, expires_in: 30.minutes)
    KeystoreBackupJob.perform_later(backup.id)
    redirect_to keystore_backup_path(backup), notice: "已提交备份，正在后台解密生成 CSV"
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_from_address
      @from_address = FromAddress.find(params.expect(:id))
    end

    # Only allow a list of trusted parameters through.
    def from_address_params
      params.expect(from_address: [ :address, :keystore, :label, :bnb_balance, :token_balances, :balance_checked_at ])
    end
end
