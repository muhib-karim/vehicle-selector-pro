require "fiddle"
require "json"

module FitmentFast
  class Native
    LIB_NAMES = %w[libfitment_fast.so libfitment_fast.dylib fitment_fast.dll].freeze
    REPO_ROOT = File.expand_path("../../..", __dir__)

    class << self
      def loaded?
        !library.nil?
      end

      def reset!
        @checked = false
        @library = nil
        @funcs = nil
      end

      def library
        return @library if @checked

        @checked = true
        @library = load_shared_library
        @funcs = build_functions(@library) if @library
        @library
      end

      def version
        ptr = call_fn(:vsp_version)
        ptr.null? ? "unknown" : ptr.to_s
      end

      def new_index_from_tsv(tsv)
        str = tsv.to_s.b
        call_fn(:vsp_index_new_tsv, str, str.bytesize)
      end

      def free_index(handle)
        return if handle.nil? || handle.null?

        call_fn(:vsp_index_free, handle)
      end

      def index_row_count(handle)
        return 0 if handle.nil? || handle.null?

        call_fn(:vsp_index_row_count, handle)
      end

      def index_cascading_options(handle, shop_id:, level:, year: 0, make: "", model: "", trim: "")
        mk = make.to_s.b
        md = model.to_s.b
        tr = trim.to_s.b
        raw = take_json_string(
          call_fn(:vsp_index_cascading_options, handle, shop_id.to_i, level.to_i, year.to_i,
                  mk, mk.bytesize, md, md.bytesize, tr, tr.bytesize)
        )
        raw.is_a?(Array) ? raw : []
      end

      def index_search_products(handle, shop_id:, query:, limit: 50, page: 1)
        mk, md, tr, en = encode_vehicle_strings(query)
        raw = take_json_string(
          call_fn(:vsp_index_search_products, handle, shop_id.to_i, query[:year].to_i,
                  mk, mk.bytesize, md, md.bytesize, tr, tr.bytesize, en, en.bytesize,
                  limit.to_i, page.to_i)
        )
        symbolize_search_result(raw)
      end

      def index_search_products_batch(handle, queries)
        return [] if queries.empty?

        payload = queries.map do |q|
          [q[:shop_id], q[:year], q[:make], q[:model], q[:trim], q[:engine], q[:limit] || 50, q[:page] || 1].join("\t")
        end.join("\n").b
        raw = take_json_string(call_fn(:vsp_index_search_products_batch, handle, payload, payload.bytesize))
        raw.is_a?(Array) ? raw.map { |item| symbolize_search_result(item) } : []
      end

      def index_check_fitment(handle, shop_id:, product_id:, query:)
        pid = product_id.to_s.b
        mk, md, tr, en = encode_vehicle_strings(query)
        raw = take_json_string(
          call_fn(:vsp_index_check_fitment, handle, shop_id.to_i, pid, pid.bytesize,
                  query[:year].to_i, mk, mk.bytesize, md, md.bytesize,
                  tr, tr.bytesize, en, en.bytesize)
        )
        {
          fits: raw["fits"] == true,
          fitment_type: raw["fitment_type"].to_s,
          matched_product_id: raw["matched_product_id"]
        }
      end

      def index_ymm_tree(handle, shop_id = 0)
        raw = take_json_string(call_fn(:vsp_index_ymm_tree, handle, shop_id.to_i))
        normalize_tree_keys(raw)
      end

      def build_ymm_tree(rows)
        tsv = rows.map { |r| "#{r[0]}\t#{r[1]}\t#{r[2]}\t#{r[3]}\t#{r[4]}" }.join("\n").b
        raw = take_json_string(call_fn(:vsp_build_ymm_tree_tsv, tsv, tsv.bytesize))
        normalize_tree_keys(raw)
      end

      def normalize_dedup_csv(csv_content)
        raw_bytes = csv_content.to_s.b
        parsed = take_json_string(call_fn(:vsp_normalize_dedup_csv, raw_bytes, raw_bytes.bytesize))
        {
          ok: parsed["ok"] == true,
          fatal_error: parsed["fatal_error"],
          total_rows: parsed["total_rows"].to_i,
          unique_rows: parsed["unique_rows"].to_i,
          duplicates_removed: parsed["duplicates_removed"].to_i,
          error_count: parsed["error_count"].to_i,
          errors: parsed["errors"] || [],
          columns: FitmentFast::CSV_COLUMNS,
          rows: parsed["rows"] || []
        }
      end

      def new_oe_index_from_tsv(tsv)
        str = tsv.to_s.b
        call_fn(:vsp_oe_index_new_tsv, str, str.bytesize)
      end

      def free_oe_index(handle)
        return if handle.nil? || handle.null?

        call_fn(:vsp_oe_index_free, handle)
      end

      def oe_index_search_batch(handle, shop_id, queries, limit: 50)
        return [] if queries.empty?

        payload = queries.map(&:to_s).join("\n").b
        raw = take_json_string(
          call_fn(:vsp_oe_index_search_batch, handle, shop_id.to_i, payload, payload.bytesize, limit.to_i)
        )
        raw.is_a?(Array) ? raw : []
      end

      def verify_proxy_signature(canonical_message, provided_signature, secret)
        msg = canonical_message.to_s.b
        sig = provided_signature.to_s.b
        sec = secret.to_s.b
        call_fn(:vsp_verify_proxy_signature, msg, msg.bytesize, sig, sig.bytesize, sec, sec.bytesize) == 1
      end

      def verify_proxy_batch(query_strings, secret)
        return [] if query_strings.empty?

        payload = query_strings.map(&:to_s).join("\n").b
        sec = secret.to_s.b
        raw = take_json_string(call_fn(:vsp_verify_proxy_batch, payload, payload.bytesize, sec, sec.bytesize))
        raw.is_a?(Array) ? raw : []
      end

      def verify_webhook_hmac(raw_body, provided_hmac, secret)
        body = raw_body.to_s.b
        sig = provided_hmac.to_s.b
        sec = secret.to_s.b
        call_fn(:vsp_verify_webhook_hmac, body, body.bytesize, sig, sig.bytesize, sec, sec.bytesize) == 1
      end

      private

      def encode_vehicle_strings(query)
        [query[:make].to_s.b, query[:model].to_s.b, query[:trim].to_s.b, query[:engine].to_s.b]
      end

      def symbolize_search_result(raw)
        {
          total_count: raw["total_count"].to_i,
          page: raw["page"].to_i,
          page_size: raw["page_size"].to_i,
          product_ids: raw["product_ids"] || [],
          numeric_product_ids: raw["numeric_product_ids"] || []
        }
      end

      def normalize_tree_keys(raw)
        return {} unless raw.is_a?(Hash)

        raw.each_with_object({}) do |(year_str, makes), out|
          out[year_str.to_i] = makes.transform_values do |models|
            models.transform_values do |specs|
              { trims: specs["trims"] || [], engines: specs["engines"] || [] }
            end
          end
        end
      end

      def take_json_string(ptr)
        return {} if ptr.nil? || ptr.null?

        json_str = ptr.to_s.force_encoding(Encoding::UTF_8)
        JSON.parse(json_str)
      ensure
        call_fn(:vsp_free_string, ptr) if ptr && !ptr.null?
      end

      def call_fn(name, *args)
        library unless @funcs
        @funcs.fetch(name).call(*args)
      end

      def candidate_paths
        paths = []
        env_path = ENV.fetch("VSP_RUST_LIB_PATH", "").strip
        paths << env_path unless env_path.empty?
        release_dir = File.join(REPO_ROOT, "rust", "fitment-fast", "target", "release")
        LIB_NAMES.each { |name| paths << File.join(release_dir, name) }
        paths
      end

      def load_shared_library
        candidate_paths.each do |path|
          next unless File.file?(path)

          return Fiddle.dlopen(path)
        rescue Fiddle::DLError
          next
        end
        nil
      end

      def build_functions(lib)
        t_ptr = Fiddle::TYPE_VOIDP
        t_sz = Fiddle::TYPE_SIZE_T
        t_u64 = Fiddle::TYPE_UINT64_T
        t_u32 = Fiddle::TYPE_UINT32_T
        t_i32 = Fiddle::TYPE_INT32_T
        t_void = Fiddle::TYPE_VOID

        specs = {
          vsp_version: [[], t_ptr],
          vsp_free_string: [[t_ptr], t_void],
          vsp_index_new_tsv: [[t_ptr, t_sz], t_ptr],
          vsp_index_free: [[t_ptr], t_void],
          vsp_index_row_count: [[t_ptr], t_u64],
          vsp_index_cascading_options: [[t_ptr, t_u64, t_u32, t_i32, t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz], t_ptr],
          vsp_index_search_products: [
            [t_ptr, t_u64, t_i32, t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz, t_u32, t_u32], t_ptr
          ],
          vsp_index_search_products_batch: [[t_ptr, t_ptr, t_sz], t_ptr],
          vsp_index_check_fitment: [
            [t_ptr, t_u64, t_ptr, t_sz, t_i32, t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz], t_ptr
          ],
          vsp_index_ymm_tree: [[t_ptr, t_u64], t_ptr],
          vsp_build_ymm_tree_tsv: [[t_ptr, t_sz], t_ptr],
          vsp_normalize_dedup_csv: [[t_ptr, t_sz], t_ptr],
          vsp_oe_index_new_tsv: [[t_ptr, t_sz], t_ptr],
          vsp_oe_index_free: [[t_ptr], t_void],
          vsp_oe_index_search_batch: [[t_ptr, t_u64, t_ptr, t_sz, t_u32], t_ptr],
          vsp_verify_proxy_signature: [[t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz], t_i32],
          vsp_verify_webhook_hmac: [[t_ptr, t_sz, t_ptr, t_sz, t_ptr, t_sz], t_i32],
          vsp_verify_proxy_batch: [[t_ptr, t_sz, t_ptr, t_sz], t_ptr]
        }

        specs.each_with_object({}) do |(sym, (args, ret)), map|
          map[sym] = Fiddle::Function.new(lib[sym.to_s], args, ret)
        end
      end
    end
  end
end
