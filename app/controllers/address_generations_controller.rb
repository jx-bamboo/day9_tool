class AddressGenerationsController < ApplicationController
  before_action :authenticate_user!

  def show
    @generation = current_user.address_generations.find(params[:id])
  end
end
