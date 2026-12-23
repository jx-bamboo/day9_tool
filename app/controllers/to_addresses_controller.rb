class ToAddressesController < ApplicationController
  before_action :authenticate_user!
  include Pagy::Method
  before_action :set_to_address, only: %i[ show edit update destroy hide unhide ]

  # GET /to_addresses or /to_addresses.json
  def index
    @show_hidden = params[:hidden].to_s == "1"

    scope = current_user.to_addresses
    @visible_count = scope.visible.count
    @hidden_count  = scope.hidden.count

    list = @show_hidden ? scope.hidden : scope.visible
    @pagy, @to_addresses = pagy(list.order(:id), limit: 50)
  end

  # GET /to_addresses/1 or /to_addresses/1.json
  def show
  end

  # GET /to_addresses/new
  def new
    @to_address = ToAddress.new
  end

  # GET /to_addresses/1/edit
  def edit
  end

  # POST /to_addresses or /to_addresses.json
  #   def create
  #     @to_address = ToAddress.new(to_address_params)
  #
  #     respond_to do |format|
  #       if @to_address.save
  #         format.html { redirect_to @to_address, notice: "To address was successfully created." }
  #         format.json { render :show, status: :created, location: @to_address }
  #       else
  #         format.html { render :new, status: :unprocessable_content }
  #         format.json { render json: @to_address.errors, status: :unprocessable_content }
  #       end
  #     end
  #   end
  def create
    count    = params[:count].to_i
    password = params[:encryption_password]

    if params[:encryption_password] != params[:encryption_password_confirmation]
      return redirect_to to_addresses_path, alert: "两次密码不一致"
    end

    if count < 1 || count > 500 || password.to_s.length < 8
      return redirect_to to_addresses_path, alert: "数量 1~500 且密码 ≥ 8 位"
    end

    generation = current_user.address_generations.create!(
      address_type: "to", count: count, status: :pending
    )
    Rails.cache.write("generation_pwd:#{generation.id}", password, expires_in: 1.hour)
    AddressGenerationJob.perform_later(generation.id)

    redirect_to address_generation_path(generation),
                notice: "已提交生成 #{count} 个接收地址，正在后台生成"
  rescue => e
    redirect_to to_addresses_path, alert: e.message
  end

  # PATCH/PUT /to_addresses/1 or /to_addresses/1.json
  def update
    respond_to do |format|
      if @to_address.update(to_address_params)
        format.html { redirect_to @to_address, notice: "To address was successfully updated.", status: :see_other }
        format.json { render :show, status: :ok, location: @to_address }
      else
        format.html { render :edit, status: :unprocessable_content }
        format.json { render json: @to_address.errors, status: :unprocessable_content }
      end
    end
  end

  # DELETE /to_addresses/1 or /to_addresses/1.json
  def destroy
    @to_address.destroy!
    AuditService.log!(
      action: "to_address_deleted",
      user: current_user,
      auditable: @to_address,
      metadata: { address: @to_address.address },
      request: request
    )

    respond_to do |format|
      format.html { redirect_to to_addresses_path, notice: "To address was successfully destroyed.", status: :see_other }
      format.json { head :no_content }
    end
  end

  # PATCH /to_addresses/:id/hide
  def hide
    set_hidden(@to_address, true)
    redirect_back_or_to to_addresses_path, notice: "已隐藏该接收地址"
  end

  # PATCH /to_addresses/:id/unhide
  def unhide
    set_hidden(@to_address, false)
    redirect_back_or_to to_addresses_path(hidden: 1), notice: "已取消隐藏该接收地址"
  end

  # PATCH /to_addresses/bulk_hide
  def bulk_hide
    bulk_set_hidden(true)
  end

  # PATCH /to_addresses/bulk_unhide
  def bulk_unhide
    bulk_set_hidden(false)
  end

  # 单条导入
  def import
    # GET 显示导入表单
  end

  def do_import
    private_key = params[:private_key].to_s.strip
    password    = params[:encryption_password]

    if private_key.blank? || password.to_s.length < 8
      return redirect_to to_addresses_path, alert: "私钥与密码不能为空，密码 ≥ 8 位"
    end

    data = WalletService.import_one(private_key_hex: private_key, password: password)
    ToAddress.create!(data.merge(user: current_user))

    AuditService.log!(
      action: "to_address_imported",
      user: current_user,
      request: request,
      auditable: @to_address,
      metadata: { address: data[:address] }
    )
    redirect_to to_addresses_path, notice: "导入成功"
  rescue => e
    redirect_to to_addresses_path, alert: "导入失败：#{e.message}"
  end

  # 批量刷新余额（后台任务 + 进度页）
  def refresh_balances
    ids = Array(params[:ids]).reject(&:blank?).map(&:to_i).uniq
    scope = current_user.to_addresses
    scope = scope.where(id: ids) if ids.any?

    if scope.empty?
      return redirect_to to_addresses_path, alert: "没有可刷新的接收地址"
    end

    refresh = current_user.balance_refreshes.create!(
      address_type: "to",
      address_ids: ids.any? ? ids : nil,
      total_count: scope.count,
      status: :pending
    )
    BalanceRefreshJob.perform_later(refresh.id)
    redirect_to balance_refresh_path(refresh), notice: "已提交 #{refresh.total_count} 个接收地址余额刷新，正在后台处理"
  end

  def qr
    render json: { address: @record.address }
  end

  def backup_keystore
    password = params[:execution_password].to_s

    if password.length < 8
      return redirect_to to_addresses_path, alert: "执行密码至少 8 位"
    end

    scope = current_user.to_addresses.where.not(keystore: nil)
    if scope.empty?
      return redirect_to to_addresses_path, alert: "没有可备份的地址（全部无加密私钥）"
    end

    backup = current_user.keystore_backups.create!(
      address_type: "to", total_count: scope.count, status: :pending
    )
    Rails.cache.write("keystore_backup_pwd:#{backup.id}", password, expires_in: 30.minutes)
    KeystoreBackupJob.perform_later(backup.id)
    redirect_to keystore_backup_path(backup), notice: "已提交备份，正在后台解密生成 CSV"
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_to_address
      @to_address = ToAddress.find(params.expect(:id))
    end

    def set_hidden(record, hidden)
      record.update!(hidden: hidden)
      AuditService.log!(
        action: hidden ? "to_address_hidden" : "to_address_unhidden",
        user: current_user,
        auditable: record,
        metadata: { address: record.address },
        request: request
      )
    end

    def bulk_set_hidden(hidden)
      ids = Array(params[:ids]).reject(&:blank?).map(&:to_i).uniq
      fallback = hidden ? to_addresses_path : to_addresses_path(hidden: 1)

      if ids.empty?
        return redirect_back_or_to fallback, alert: "请先选择接收地址"
      end

      # 只处理当前用户、且状态确实需要变更的记录
      scope = current_user.to_addresses.where(id: ids, hidden: !hidden)
      count = scope.update_all(hidden: hidden, updated_at: Time.current)

      AuditService.log!(
        action: hidden ? "to_addresses_bulk_hidden" : "to_addresses_bulk_unhidden",
        user: current_user,
        metadata: { count: count, ids: ids },
        request: request
      )
      redirect_back_or_to fallback, notice: "已#{hidden ? '隐藏' : '取消隐藏'} #{count} 个接收地址"
    end

    # Only allow a list of trusted parameters through.
    def to_address_params
      params.expect(to_address: [ :address, :keystore, :label, :bnb_balance, :token_balances, :balance_checked_at ])
    end
end
