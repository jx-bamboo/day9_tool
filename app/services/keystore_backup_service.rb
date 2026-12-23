require "csv"

class KeystoreBackupService
  class << self
    def generate_csv(rows)
      CSV.generate(headers: true) do |csv|
        csv << [ "address", "private_key_hex", "label" ]
        rows.each { |row| csv << row }
      end
    end
  end
end
