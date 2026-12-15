require "set"

module FitmentFast
  class Index
    MAX_PAGE_SIZE = 100
    TRUTHY_UNIVERSAL = %w[1 true TRUE yes universal].freeze

    attr_reader :backend

    def self.from_tsv(tsv)
      new(tsv.to_s)
    end

    def self.from_rows(rows)
      tsv = rows.map { |r| r.join("\t") }.join("\n")
      new(tsv)
    end

    def initialize(tsv)
      if FitmentFast.available?
        @backend = :rust
        @handle = Native.new_index_from_tsv(tsv)
        ObjectSpace.define_finalizer(self, self.class.finalizer_for(@handle)) if @handle && !@handle.null?
      else
        @backend = :ruby
        @handle = nil
        build_ruby_index(tsv)
      end
    end

    def self.finalizer_for(handle)
      proc { Native.free_index(handle) }
    end

    def native?
      @backend == :rust
    end

    def close
      return unless @handle && !@handle.null?

      ObjectSpace.undefine_finalizer(self)
      Native.free_index(@handle)
      @handle = nil
    end

    def row_count
      return Native.index_row_count(@handle) if native?

      @total_rows
    end

    def years(shop_id)
      return Native.index_cascading_options(@handle, shop_id: shop_id, level: 0) if native?

      shop = @shops[shop_id.to_i]
      shop ? shop[:years] : []
    end

    def makes(shop_id, year:)
      return [] if year.to_i <= 0
      return Native.index_cascading_options(@handle, shop_id: shop_id, level: 1, year: year) if native?

      shop = @shops[shop_id.to_i]
      shop ? (shop[:makes_by_year][year.to_i] || []) : []
    end

    def models(shop_id, year:, make:)
      mk = make.to_s.strip
      return [] if year.to_i <= 0 || mk.empty?
      return Native.index_cascading_options(@handle, shop_id: shop_id, level: 2, year: year, make: mk) if native?

      shop = @shops[shop_id.to_i]
      shop ? (shop[:models_by_ym][[year.to_i, mk.downcase]] || []) : []
    end

    def trims(shop_id, year:, make:, model:)
      mk = make.to_s.strip
      md = model.to_s.strip
      return [] if year.to_i <= 0 || mk.empty? || md.empty?

      if native?
        return Native.index_cascading_options(@handle, shop_id: shop_id, level: 3, year: year, make: mk, model: md)
      end

      shop = @shops[shop_id.to_i]
      shop ? (shop[:trims_by_ymm][[year.to_i, mk.downcase, md.downcase]] || []) : []
    end

    def engines(shop_id, year:, make:, model:, trim: nil)
      mk = make.to_s.strip
      md = model.to_s.strip
      tr = trim.to_s.strip
      return [] if year.to_i <= 0 || mk.empty? || md.empty?

      if native?
        return Native.index_cascading_options(
          @handle, shop_id: shop_id, level: 4, year: year, make: mk, model: md, trim: tr
        )
      end

      ruby_engines(shop_id.to_i, year.to_i, mk.downcase, md.downcase, tr.downcase)
    end

    def search_products(shop_id, year:, make:, model:, trim: nil, engine: nil, limit: 50, page: 1)
      query = { year: year, make: make, model: model, trim: trim, engine: engine }
      if native?
        return Native.index_search_products(@handle, shop_id: shop_id, query: query, limit: limit, page: page)
      end

      ruby_search_products(shop_id.to_i, query, limit: limit, page: page)
    end

    def search_products_batch(queries)
      return [] if queries.empty?
      return Native.index_search_products_batch(@handle, queries) if native?

      queries.map do |q|
        ruby_search_products(
          q[:shop_id].to_i, q,
          limit: q[:limit] || 50, page: q[:page] || 1
        )
      end
    end

    def check_fitment(shop_id, product_id:, year: nil, make: nil, model: nil, trim: nil, engine: nil)
      query = { year: year, make: make, model: model, trim: trim, engine: engine }
      if native?
        return Native.index_check_fitment(@handle, shop_id: shop_id, product_id: product_id, query: query)
      end

      ruby_check_fitment(shop_id.to_i, product_id.to_s.strip, query)
    end

    def ymm_tree(shop_id = 0)
      return Native.index_ymm_tree(@handle, shop_id) if native?

      rows = if shop_id.to_i.zero?
               @shops.values.flat_map { |s| s[:ymm_tree_rows] }
             else
               shop = @shops[shop_id.to_i]
               shop ? shop[:ymm_tree_rows] : []
             end
      Fallback.build_ymm_tree(rows)
    end

    private

    def build_ruby_index(tsv)
      @shops = {}
      @total_rows = 0

      tsv.each_line do |raw_line|
        line = raw_line.chomp
        next if line.empty?

        ingest_tsv_line(line)
      end

      @shops.each_value { |shop| finalize_shop!(shop) }
    end

    def ingest_tsv_line(line)
      parts = line.split("\t", -1)
      return if parts.length < 7

      shop_id = Integer(parts[0].strip, 10)
      product_id = parts[6].strip
      return if product_id.empty?

      @total_rows += 1
      shop = (@shops[shop_id] ||= new_shop_bucket)
      if TRUTHY_UNIVERSAL.include?(parts[7].to_s.strip)
        shop[:universal_set] << product_id
        return
      end

      ingest_specific_row(shop, parts, product_id)
    rescue ArgumentError
      nil
    end

    def ingest_specific_row(shop, parts, product_id)
      year = parts[1].to_i
      make = parts[2].to_s.strip
      model = parts[3].to_s.strip
      return if year <= 0 || make.empty? || model.empty?

      trim = parts[4].to_s.strip
      engine = parts[5].to_s.strip
      mk_l = make.downcase
      md_l = model.downcase
      tr_l = trim.downcase

      record_cascading!(shop, year, make, model, trim, engine, mk_l, md_l, tr_l)
      shop[:known_ymm] << [year, mk_l, md_l]
      shop[:ymm_tree_rows] << [year, make, model, trim, engine]
      (shop[:specific_by_ymm][[year, mk_l, md_l]] ||= []) << [tr_l, engine.downcase, product_id]
    end

    def record_cascading!(shop, year, make, model, trim, engine, mk_l, md_l, tr_l)
      shop[:years] << year
      (shop[:makes_by_year][year] ||= []) << make
      (shop[:models_by_ym][[year, mk_l]] ||= []) << model
      (shop[:trims_by_ymm][[year, mk_l, md_l]] ||= []) << trim unless trim.empty?
      return if engine.empty?

      (shop[:engines_by_ymm][[year, mk_l, md_l]] ||= []) << engine
      (shop[:engines_by_ymmt][[year, mk_l, md_l, tr_l]] ||= []) << engine unless trim.empty?
    end

    def new_shop_bucket
      {
        years: [], makes_by_year: {}, models_by_ym: {}, trims_by_ymm: {},
        engines_by_ymm: {}, engines_by_ymmt: {}, specific_by_ymm: {},
        universal_set: Set.new, universal_products: [], known_ymm: Set.new, ymm_tree_rows: []
      }
    end

    def finalize_shop!(shop)
      shop[:years] = shop[:years].uniq.sort.reverse
      %i[makes_by_year models_by_ym trims_by_ymm engines_by_ymm engines_by_ymmt].each do |field|
        shop[field].transform_values! { |arr| arr.uniq.sort }
      end
      shop[:universal_products] = shop[:universal_set].to_a.sort
    end

    def ruby_engines(shop_id, year, mk_l, md_l, tr_l)
      shop = @shops[shop_id]
      return [] unless shop

      if tr_l.empty?
        shop[:engines_by_ymm][[year, mk_l, md_l]] || []
      else
        shop[:engines_by_ymmt][[year, mk_l, md_l, tr_l]] || []
      end
    end

    def ruby_search_products(shop_id, query, limit:, page:)
      page_size = limit.to_i.clamp(1, MAX_PAGE_SIZE)
      page_num = [page.to_i, 1].max
      year = query[:year].to_i
      mk_l = query[:make].to_s.strip.downcase
      md_l = query[:model].to_s.strip.downcase
      shop = @shops[shop_id]
      if year <= 0 || mk_l.empty? || md_l.empty? || shop.nil?
        return empty_search_result(page_num, page_size)
      end

      merged = merge_matching_products(shop, year, mk_l, md_l, query)
      slice = merged.slice((page_num - 1) * page_size, page_size) || []
      {
        total_count: merged.length,
        page: page_num,
        page_size: page_size,
        product_ids: slice,
        numeric_product_ids: slice.map { |pid| Fallback.numeric_product_id(pid) }
      }
    end

    def merge_matching_products(shop, year, mk_l, md_l, query)
      tr_l = query[:trim].to_s.strip.downcase
      en_l = query[:engine].to_s.strip.downcase
      merged = Set.new(shop[:universal_products])
      (shop[:specific_by_ymm][[year, mk_l, md_l]] || []).each do |entry|
        next if !tr_l.empty? && entry[0] != tr_l
        next if !en_l.empty? && entry[1] != en_l

        merged << entry[2]
      end
      merged.to_a.sort
    end

    def empty_search_result(page_num, page_size)
      { total_count: 0, page: page_num, page_size: page_size, product_ids: [], numeric_product_ids: [] }
    end

    def ruby_check_fitment(shop_id, pid, query)
      return { fits: false, fitment_type: "none", matched_product_id: nil } if pid.empty?

      shop = @shops[shop_id]
      return { fits: false, fitment_type: "vehicle_not_specified", matched_product_id: nil } unless shop

      variants = Fallback.product_id_variants(pid)
      universal_hit = variants.find { |v| shop[:universal_set].include?(v) }
      return { fits: true, fitment_type: "universal", matched_product_id: universal_hit } if universal_hit

      check_specific_fitment(shop, variants, query)
    end

    def check_specific_fitment(shop, variants, query)
      year = query[:year].to_i
      mk_l = query[:make].to_s.strip.downcase
      md_l = query[:model].to_s.strip.downcase
      key = [year, mk_l, md_l]
      if year <= 0 || mk_l.empty? || md_l.empty? || !shop[:known_ymm].include?(key)
        return { fits: false, fitment_type: "vehicle_not_specified", matched_product_id: nil }
      end

      matched = find_specific_match(shop[:specific_by_ymm][key] || [], variants, query)
      if matched
        { fits: true, fitment_type: "direct_fit", matched_product_id: matched }
      else
        { fits: false, fitment_type: "none", matched_product_id: nil }
      end
    end

    def find_specific_match(entries, variants, query)
      tr_l = query[:trim].to_s.strip.downcase
      en_l = query[:engine].to_s.strip.downcase
      entries.each do |entry|
        next if !tr_l.empty? && entry[0] != tr_l
        next if !en_l.empty? && entry[1] != en_l
        return entry[2] if variants.include?(entry[2])
      end
      nil
    end
  end
end
