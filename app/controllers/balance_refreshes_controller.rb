class BalanceRefreshesController < ApplicationController
  before_action :authenticate_user!

  def show
    @refresh = current_user.balance_refreshes.find(params[:id])
  end
end
