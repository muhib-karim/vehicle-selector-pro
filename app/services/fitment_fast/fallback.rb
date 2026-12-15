require "base64"
require "csv"
require "openssl"
require "set"
require "uri"

module FitmentFast
  class Fallback
    BYTE_ORDER_MARK = [0xFEFF].pack("U").freeze
    UNIVERSAL_TRUTHY = %w[true 1 yes y universal].freeze
    REQUIRED_IDENT_HEADERS = %w[product_id product_handle sku].freeze
    EXCLUDED_PROXY_KEYS = %w[signature action controller format].freeze
    MISSING_HEADER_ERROR = "CSV must contain at least one of: 'product_id', 'product_handle', or 'sku'".freeze

    class << self
      def normalize_dedup_csv(csv_content)
        normalized = normalize_utf8(csv_content)
        parsed = CSV.parse(normalized, headers: true, header_converters: ->(h) { h.to_s.strip.downcase })
        headers = parsed.headers.is_a?(Array) ? parsed.headers.compact : []
        return fatal_csv_result(MISSING_HEADER_ERROR) unless headers.intersect?(REQUIRED_IDENT_HEADERS)

        process_csv_rows(parsed)
      rescue CSV::MalformedCSVError => e
        fatal_csv_result("Malformed CSV: #{e.message}")
      end

      def build_ymm_tree(rows)
        grouped = group_tree_rows(rows)
        grouped.keys.sort.reverse.each_with_object({}) do |year, out|
          out[year] = sort_makes_map(grouped[year])
        end
      end

      def verify_proxy_signature(canonical_message, provided_signature, secret)
        sec = secret.to_s
        sig = provided_signature.to_s.downcase
        return false if sec.empty? || sig.empty?

        expected = OpenSSL::HMAC.hexdigest("SHA256", sec, canonical_message.to_s)
        secure_compare_bytes?(expected, sig)
      end

      def verify_proxy_batch(query_strings, secret)
        sec = secret.to_s
        query_strings.map { |q| verify_proxy_query_string?(q.to_s, sec) }
      end

      def verify_webhook_hmac(raw_body, provided_hmac, secret)
        sec = secret.to_s
        sig = provided_hmac.to_s
        return false if sec.empty? || sig.empty?

        expected = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", sec, raw_body.to_s))
        secure_compare_bytes?(expected, sig)
      end

      def compact_oe(value)
        value.to_s.upcase.gsub(/[^A-Z0-9]/, "")
      end

      def product_id_variants(product_id)
        pid = product_id.to_s.strip
        return [] if pid.empty?

        prefix = "gid://shopify/Product/"
        pid.start_with?(prefix) ? [pid, pid.delete_prefix(prefix)] : [pid, "#{prefix}#{pid}"]
      end

      def numeric_product_id(product_id)
        product_id.to_s.delete_prefix("gid://shopify/Product/")
      end

      private

      def normalize_utf8(content)
        content.to_s.dup.force_encoding(Encoding::UTF_8).scrub.delete_prefix(BYTE_ORDER_MARK)
      end

      def fatal_csv_result(message)
        {
          ok: false,
          fatal_error: message,
          total_rows: 0,
          unique_rows: 0,
          duplicates_removed: 0,
          error_count: 1,
          errors: [message],
          columns: FitmentFast::CSV_COLUMNS,
          rows: []
        }
      end

      def process_csv_rows(parsed)
        errors = []
        out_rows = []
        seen = {}
        duplicates = 0
        total = 0

        parsed.each_with_index do |row, idx|
          total += 1
          status, key, packed = normalize_single_row(row, idx + 2)
          if status == :error
            errors << packed
          elsif seen.key?(key)
            out_rows[seen[key]] = packed
            duplicates += 1
          else
            seen[key] = out_rows.length
            out_rows << packed
          end
        end

        build_csv_summary(total, out_rows, duplicates, errors)
      end

      def build_csv_summary(total, out_rows, duplicates, errors)
        {
          ok: true,
          fatal_error: nil,
          total_rows: total,
          unique_rows: out_rows.length,
          duplicates_removed: duplicates,
          error_count: errors.length,
          errors: errors,
          columns: FitmentFast::CSV_COLUMNS,
          rows: out_rows
        }
      end

      def normalize_single_row(row, line_num)
        pid = first_present(row["product_id"], row["product_handle"], row["sku"])
        return [:error, nil, "Row #{line_num}: Missing product identifier"] if pid.empty?

        universal = UNIVERSAL_TRUTHY.include?(row["universal"].to_s.strip.downcase)
        return pack_universal_row(row, pid) if universal

        pack_specific_row(row, pid, line_num)
      end

      def pack_universal_row(row, pid)
        packed = [
          pid, present_str(row["product_handle"]), present_str(row["product_title"]), present_str(row["sku"]),
          nil, "", "", "", "", true,
          first_present(row["fitment_type"], "direct_fit"),
          (row["notes"] || row["fitment_notes"]).to_s,
          row["position"].to_s,
          first_present(row["image"], row["image_url"]),
          row["drivetrain"].to_s.strip,
          row["body_style"].to_s.strip
        ]
        [:ok, [:universal, pid], packed]
      end

      def pack_specific_row(row, pid, line_num)
        year = row["year"].to_i
        make = row["make"].to_s.strip
        model = row["model"].to_s.strip
        if year <= 0 || make.empty? || model.empty?
          return [:error, nil, "Row #{line_num}: Non-universal fitment requires Year, Make, and Model"]
        end

        trim = row["trim"].to_s.strip
        engine = row["engine"].to_s.strip
        key = [:specific, pid, year, make.downcase, model.downcase, trim.downcase, engine.downcase]
        packed = [
          pid, present_str(row["product_handle"]), present_str(row["product_title"]), present_str(row["sku"]),
          year, make, model, trim, engine, false,
          first_present(row["fitment_type"], "direct_fit"),
          (row["notes"] || row["fitment_notes"]).to_s,
          row["position"].to_s,
          first_present(row["image"], row["image_url"]),
          row["drivetrain"].to_s.strip,
          row["body_style"].to_s.strip
        ]
        [:ok, key, packed]
      end

      def present_str(value)
        str = value.to_s
        str.strip.empty? ? "" : str
      end

      def first_present(*values)
        values.each do |val|
          str = present_str(val)
          return str unless str.empty?
        end
        ""
      end

      def group_tree_rows(rows)
        grouped = {}
        rows.each do |row|
          year = row[0].to_i
          make = row[1].to_s.strip
          model = row[2].to_s.strip
          next if year <= 0 || make.empty? || model.empty?

          grouped[year] ||= {}
          grouped[year][make] ||= {}
          specs = (grouped[year][make][model] ||= { trims: Set.new, engines: Set.new })
          trim = row[3].to_s.strip
          engine = row[4].to_s.strip
          specs[:trims] << trim unless trim.empty?
          specs[:engines] << engine unless engine.empty?
        end
        grouped
      end

      def sort_makes_map(makes)
        makes.keys.sort.each_with_object({}) do |make, make_out|
          models = makes[make]
          make_out[make] = models.keys.sort.each_with_object({}) do |model, model_out|
            specs = models[model]
            model_out[model] = { trims: specs[:trims].to_a.sort, engines: specs[:engines].to_a.sort }
          end
        end
      end

      def verify_proxy_query_string?(query, secret)
        return false if secret.empty? || query.empty?

        provided = nil
        pairs = []
        query.split("&").each do |part|
          next if part.empty?

          k_raw, v_raw = part.split("=", 2)
          key = decode_component(k_raw.to_s)
          val = decode_component(v_raw.to_s)
          if key == "signature"
            provided = val
          elsif !EXCLUDED_PROXY_KEYS.include?(key)
            pairs << [key, val]
          end
        end
        return false if provided.to_s.empty?

        message = pairs.sort_by(&:first).map { |k, v| "#{k}=#{v}" }.join
        verify_proxy_signature(message, provided, secret)
      end

      def decode_component(str)
        URI.decode_www_form_component(str)
      rescue ArgumentError
        str
      end

      def secure_compare_bytes?(left, right)
        a = left.to_s.b
        b = right.to_s.b
        return false unless a.bytesize == b.bytesize

        OpenSSL.fixed_length_secure_compare(a, b)
      end
    end
  end
end
