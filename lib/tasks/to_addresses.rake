namespace :to_addresses do
  desc "一次性隐藏已有成功分发记录的接收地址（可重复执行）"
  task hide_distributed: :environment do
    ids = Transfer.confirmed.distinct.pluck(:to_address_id)
    scope = ToAddress.where(id: ids, hidden: false)
    count = scope.update_all(hidden: true, updated_at: Time.current)

    puts "有成功分发记录的接收地址 #{ids.size} 个，本次隐藏 #{count} 个"
  end
end
