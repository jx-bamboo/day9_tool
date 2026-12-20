# 后台批量生成接收地址 / 分发地址，并实时推送进度
class AddressGenerationJob < ApplicationJob
  queue_as :default

  CHUNK_SIZE = 10

  def perform(generation_id)
    generation = AddressGeneration.find(generation_id)
    return unless generation.pending? || generation.running?

    password = Rails.cache.read("generation_pwd:#{generation.id}")
    unless password
      return fail_generation!(generation, "加密密码已过期，请重新生成")
    end

    generation.update!(status: :running, started_at: generation.started_at || Time.current)
    broadcast(generation)

    klass     = generation.to_address? ? ToAddress : FromAddress
    remaining = generation.count - generation.generated_count

    while remaining.positive?
      batch_count = [ remaining, CHUNK_SIZE ].min
      rows = WalletService.generate_batch(count: batch_count, password: password, user: generation.user)

      rows.each do |row|
        klass.create!(row.merge(user: generation.user))
        generation.increment!(:generated_count)
      end

      remaining -= batch_count
      broadcast(generation)
    end

    generation.update!(status: :completed, finished_at: Time.current)
    AuditService.log!(
      action: generation.to_address? ? "to_addresses_generated" : "from_address_created",
      user: generation.user,
      metadata: { count: generation.generated_count, generation_id: generation.id }
    )
    broadcast(generation)
  rescue => e
    Rails.logger.error("[AddressGenerationJob] generation=#{generation_id} #{e.class}: #{e.message}")
    fail_generation!(generation, e.message) if generation
  ensure
    broadcast(generation) if generation
    Rails.cache.delete("generation_pwd:#{generation.id}") if generation
  end

  private

  def fail_generation!(generation, reason)
    generation.update!(status: :failed, finished_at: Time.current, error_message: reason.to_s[0, 480])
  end

  def broadcast(generation)
    Turbo::StreamsChannel.broadcast_replace_to(
      "address_generation_#{generation.id}",
      target: "address_generation_progress",
      partial: "address_generations/progress",
      locals: { generation: generation }
    )
  rescue => e
    Rails.logger.warn("[AddressGenerationJob][broadcast] #{e.class}: #{e.message}")
  end
end
