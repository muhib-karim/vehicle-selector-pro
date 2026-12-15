require "set"

module FitmentFast
  class OeIndex
    attr_reader :backend

    def self.from_tsv(tsv)
      new(tsv.to_s)
    end

    def initialize(tsv)
      if FitmentFast.available?
        @backend = :rust
        @handle = Native.new_oe_index_from_tsv(tsv)
        ObjectSpace.define_finalizer(self, self.class.finalizer_for(@handle)) if @handle && !@handle.null?
      else
        @backend = :ruby
        @handle = nil
        build_ruby_index(tsv)
      end
    end

    def self.finalizer_for(handle)
      proc { Native.free_oe_index(handle) }
    end

    def native?
      @backend == :rust
    end

    def close
      return unless @handle && !@handle.null?

      ObjectSpace.undefine_finalizer(self)
      Native.free_oe_index(@handle)
      @handle = nil
    end

    def search(shop_id, query, limit: 50)
      search_batch(shop_id, [query], limit: limit).first || []
    end

    def search_batch(shop_id, queries, limit: 50)
      return [] if queries.empty?
      return Native.oe_index_search_batch(@handle, shop_id, queries, limit: limit) if native?

      cap = limit.to_i.clamp(1, 500)
      records = @shops[shop_id.to_i] || []
      queries.map { |q| ruby_search_single(records, q.to_s, cap) }
    end

    private

    def build_ruby_index(tsv)
      @shops = {}
      tsv.each_line do |raw_line|
        line = raw_line.chomp
        next if line.empty?

        parts = line.split("\t", -1)
        next if parts.length < 3

        shop_id = Integer(parts[0].strip, 10)
        oe = parts[1].strip
        pid = parts[2].strip
        next if oe.empty? || pid.empty?

        (@shops[shop_id] ||= []) << [oe.upcase, Fallback.compact_oe(oe), pid]
      rescue ArgumentError
        next
      end
    end

    def ruby_search_single(records, query, cap)
      q_upper = query.strip.upcase
      q_compact = Fallback.compact_oe(query)
      return [] if q_upper.empty?

      matched = Set.new
      records.each do |oe_upper, oe_compact, pid|
        if oe_upper.include?(q_upper) || (!q_compact.empty? && oe_compact.include?(q_compact))
          matched << pid
        end
      end
      matched.to_a.sort.first(cap)
    end
  end
end
