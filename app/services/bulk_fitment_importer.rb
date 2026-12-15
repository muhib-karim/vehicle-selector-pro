require "csv"

class BulkFitmentImporter
  REQUIRED_HEADERS = %w[product_id year make model].freeze
  BYTE_ORDER_MARK = [0xFEFF].pack("U").freeze

  attr_reader :shop, :file_content, :results

  # Uploads arrive as binary strings, and spreadsheet exports ("CSV UTF-8" in
  # Excel) start with a byte-order mark that would otherwise become part of
  # the first header name and hide the product_id column.
  def self.normalize(content)
    content.to_s.dup.force_encoding(Encoding::UTF_8).scrub.delete_prefix(BYTE_ORDER_MARK)
  end

  def initialize(shop, file_content)
    @shop = if defined?(Shop) && shop.is_a?(String)
              Shop.find_by!(shopify_domain: shop.to_s)
            else
              shop
            end
    @file_content = self.class.normalize(file_content)
    @results = { success_count: 0, error_count: 0, duplicates_removed: 0, errors: [], product_ids: Set.new }
  end

  def import!
    parsed = FitmentFast.normalize_dedup_csv(file_content)
    return fail_import(parsed[:fatal_error]) unless parsed[:ok]

    @results[:duplicates_removed] = parsed[:duplicates_removed]
    @results[:errors].concat(parsed[:errors])
    @results[:error_count] += parsed[:error_count]

    parsed[:rows].each_with_index do |row, index|
      persist_normalized_row(row, index + 2)
    end

    enqueue_metafield_sync
    @results
  rescue StandardError => e
    fail_import("Unexpected error: #{e.message}")
  end

  private

  def enqueue_metafield_sync
    return unless @results[:product_ids].any? && defined?(Metafields::BatchSyncJob)

    Metafields::BatchSyncJob.perform_later(@shop.id, @results[:product_ids].to_a)
  end

  # A whole-file failure counts as an error like a bad row does, so callers
  # that check error_count never report a rejected file as a clean import.
  def fail_import(message)
    @results[:errors] << message
    @results[:error_count] += 1
    @results
  end

  def persist_normalized_row(row, line_num)
    if row[9]
      save_universal_fitment(row)
    else
      save_specific_fitment(row)
    end
  rescue StandardError => e
    @results[:errors] << "Row #{line_num}: #{e.message}"
    @results[:error_count] += 1
  end

  def save_universal_fitment(row)
    product_id = row[0]
    fitment = @shop.vehicle_product_fitments.find_or_initialize_by(product_id: product_id, universal_fit: true)
    assign_common_attributes(fitment, row)
    fitment.save!
    @results[:success_count] += 1
    @results[:product_ids] << product_id
  end

  def save_specific_fitment(row)
    product_id = row[0]
    vehicle = resolve_vehicle(row)
    fitment = @shop.vehicle_product_fitments.find_or_initialize_by(product_id: product_id, vehicle: vehicle)
    assign_common_attributes(fitment, row)
    fitment.universal_fit = false
    fitment.fitment_type = row[10].empty? ? "direct_fit" : row[10]
    fitment.save!
    @results[:success_count] += 1
    @results[:product_ids] << product_id
  end

  def assign_common_attributes(fitment, row)
    fitment.product_handle = row[1] unless row[1].empty?
    fitment.product_title = row[2] unless row[2].empty?
    fitment.sku = row[3] unless row[3].empty?
    # Keep the image already synced from Shopify when the CSV has no image column.
    fitment.product_image = row[13] unless row[13].empty?
    fitment.fitment_notes = row[11].empty? ? nil : row[11]
    fitment.position = row[12].empty? ? nil : row[12]
  end

  def resolve_vehicle(row)
    return nil unless defined?(Vehicle)

    find_or_create_vehicle(
      year: row[4], make: row[5], model: row[6],
      trim: row[7].empty? ? nil : row[7],
      engine: row[8].empty? ? nil : row[8],
      drivetrain: row[14].empty? ? nil : row[14],
      body_style: row[15].empty? ? nil : row[15]
    )
  end

  # find_or_create_by! can lose a concurrent-insert race on the unique YMMTE
  # index (validation passes, INSERT raises RecordInvalid). When that happens
  # the vehicle exists — look it up again instead of failing the row.
  def find_or_create_vehicle(year:, make:, model:, trim:, engine:, drivetrain:, body_style:)
    Vehicle.find_or_create_by!(year: year, make: make, model: model, trim: trim, engine: engine) do |v|
      v.drivetrain = drivetrain
      v.body_style = body_style
      v.active = true
    end
  rescue ActiveRecord::RecordInvalid
    Vehicle.find_by!(year: year, make: make, model: model, trim: trim, engine: engine)
  end
end
