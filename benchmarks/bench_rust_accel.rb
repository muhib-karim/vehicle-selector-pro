#!/usr/bin/env ruby
# Reproducible Rust C-ABI (Fiddle) vs Pure-Ruby benchmark for Vehicle Selector Pro.
# Verifies 100% output parity on every kernel before reporting timings.
#
# Usage:
#   ruby benchmarks/bench_rust_accel.rb

require "openssl"
require "uri"

ROOT = File.expand_path("..", __dir__)
require File.join(ROOT, "app/services/fitment_fast")
require File.join(ROOT, "app/services/fitment_fast/native")
require File.join(ROOT, "app/services/fitment_fast/fallback")
require File.join(ROOT, "app/services/fitment_fast/index")
require File.join(ROOT, "app/services/fitment_fast/oe_index")

def set_backend(mode)
  ENV["VSP_DISABLE_RUST"] = mode == :ruby ? "1" : "0"
  FitmentFast.reset_backend!
  actual = FitmentFast.backend
  raise "Expected backend #{mode}, got #{actual}. Build rust/fitment-fast with cargo build --release first." unless actual == mode
end

def measure_ms(iters)
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  result = nil
  iters.times { result = yield }
  elapsed = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000.0
  [elapsed, result]
end

# ---------------------------------------------------------------------------
# Deterministic Synthetic Automotive Datasets
# ---------------------------------------------------------------------------
MAKES = %w[Ford Toyota Chevrolet Honda Ram GMC Jeep Nissan Subaru BMW].freeze
MODELS = {
  "Ford" => %w[F-150 Mustang Bronco Explorer Ranger],
  "Toyota" => %w[Tacoma Tundra 4Runner Camry RAV4],
  "Chevrolet" => ["Silverado 1500", "Camaro", "Tahoe", "Colorado", "Corvette"],
  "Honda" => %w[Civic Accord CR-V Pilot Ridgeline],
  "Ram" => ["1500", "2500", "3500", "ProMaster", "Dakota"],
  "GMC" => ["Sierra 1500", "Yukon", "Canyon", "Acadia", "Terrain"],
  "Jeep" => ["Wrangler", "Grand Cherokee", "Gladiator", "Cherokee", "Compass"],
  "Nissan" => %w[Frontier Titan Altima Rogue Pathfinder],
  "Subaru" => %w[WRX Outback Forester Crosstrek Impreza],
  "BMW" => %w[M3 M4 X5 330i X3]
}.freeze
TRIMS = %w[Base XL XLT Lariat Limited Sport Pro Touring].freeze
ENGINES = ["2.0L Turbo I4", "2.7L EcoBoost V6", "3.5L V6", "5.0L V8", "6.2L V8"].freeze

# 1. Multi-tenant fitment catalog TSV (30,000 rows across 10 shops)
fitment_lines = []
30_000.times do |i|
  shop_id = (i % 10) + 1
  if (i % 25).zero?
    fitment_lines << "#{shop_id}\t0\t\t\t\t\tgid://shopify/Product/#{900_000 + (i % 120)}\t1\t40"
  else
    year = 2015 + (i % 11)
    make = MAKES[i % MAKES.length]
    model = MODELS[make][(i / 10) % 5]
    trim = TRIMS[(i / 50) % TRIMS.length]
    engine = ENGINES[(i / 100) % ENGINES.length]
    pid = "gid://shopify/Product/#{100_000 + (i % 1500)}"
    fitment_lines << "#{shop_id}\t#{year}\t#{make}\t#{model}\t#{trim}\t#{engine}\t#{pid}\t0\t90"
  end
end
FITMENT_TSV = fitment_lines.join("\n").freeze

# 2. Global vehicle rows for YMM hierarchy tree (20,000 vehicles)
VEHICLE_ROWS = Array.new(20_000) do |i|
  year = 2005 + (i % 22)
  make = MAKES[i % MAKES.length]
  model = MODELS[make][(i / 10) % 5]
  trim = TRIMS[(i / 50) % TRIMS.length]
  engine = ENGINES[(i / 100) % ENGINES.length]
  [year, make, model, trim, engine]
end.freeze

# 3. Bulk merchant CSV (12,000 rows with BOM, quoted fields, ~25% duplicates, ~3% invalid)
csv_lines = ["#{[0xFEFF].pack('U')}product_id,product_handle,product_title,sku,year,make,model,trim,engine,universal,notes,image"]
12_000.times do |i|
  if (i % 33).zero?
    csv_lines << "10#{i},bad-part,Bad Part,SKU-#{i},,,,,,false,Missing YMM,"
  elsif (i % 4).zero?
    # Intentional duplicate of an earlier row
    dup_i = i - 1
    year = 2018 + (dup_i % 8)
    make = MAKES[dup_i % MAKES.length]
    model = MODELS[make][(dup_i / 10) % 5]
    csv_lines << "gid://shopify/Product/#{20_000 + dup_i},part-#{dup_i},\"Performance Part, Rev 2\",SKU-#{dup_i},#{year},#{make.downcase},#{model.downcase},Lariat,3.5L V6,false,\"Updated \"\"direct\"\" fit\",https://cdn.example/#{dup_i}.jpg"
  else
    year = 2018 + (i % 8)
    make = MAKES[i % MAKES.length]
    model = MODELS[make][(i / 10) % 5]
    csv_lines << "gid://shopify/Product/#{20_000 + i},part-#{i},\"Performance Part, Gen 1\",SKU-#{i},#{year},#{make},#{model},Lariat,3.5L V6,false,\"Fits \"\"all\"\" trims\",https://cdn.example/#{i}.jpg"
  end
end
MERCHANT_CSV = "#{csv_lines.join("\r\n")}\r\n".freeze

# 4. Multi-tenant OE cross-reference TSV (25,000 rows across 5 shops)
oe_lines = []
25_000.times do |i|
  shop_id = (i % 5) + 1
  oe_num = format("%05d-%s-%03d", 10_000 + (i % 4000), %w[TG7 C41 A12 BRK F15][i % 5], i % 100)
  oe_lines << "#{shop_id}\t#{oe_num}\tgid://shopify/Product/#{50_000 + (i % 2000)}"
end
OE_TSV = oe_lines.join("\n").freeze
OE_QUERIES = Array.new(200) do |i|
  format("%05d%s", 10_000 + ((i * 19) % 4000), %w[tg7 c41 a12 brk f15][i % 5])
end.freeze

# 5. Batch Shopify App Proxy signed queries (3,000 requests)
SECRET = "vsp_benchmark_shopify_secret_2026".freeze
PROXY_QUERIES = Array.new(3_000) do |i|
  params = {
    "shop" => "apex-motors-#{i % 20}.myshopify.com",
    "timestamp" => (1_725_000_000 + i).to_s,
    "year" => (2018 + (i % 8)).to_s,
    "make" => MAKES[i % MAKES.length],
    "model" => MODELS[MAKES[i % MAKES.length]][i % 5],
    "logged_in_customer_id" => ""
  }
  msg = params.sort_by(&:first).map { |k, v| "#{k}=#{v}" }.join
  sig = OpenSSL::HMAC.hexdigest("SHA256", SECRET, msg)
  params["year"] = "1900" if (i % 7).zero? # tamper every 7th request
  URI.encode_www_form(params.merge("signature" => sig))
end.freeze

# ---------------------------------------------------------------------------
# Run Benchmarks + Strict Parity Checks
# ---------------------------------------------------------------------------
puts "Vehicle Selector Pro - Rust C-ABI (Fiddle) vs Pure-Ruby Benchmark"
puts "Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}) | Native lib: #{FitmentFast.version}"
puts "=" * 92

benchmarks = [
  {
    name: "Fitment Index Build (30k rows, 10 shops)",
    iters: 3,
    run: -> { idx = FitmentFast::Index.from_tsv(FITMENT_TSV); c = [idx.row_count, idx.years(1)]; idx.close; c }
  },
  {
    name: "Fitment Search Batch (600 queries)",
    iters: 3,
    setup: lambda {
      idx = FitmentFast::Index.from_tsv(FITMENT_TSV)
      queries = Array.new(600) do |i|
        make = MAKES[i % MAKES.length]
        { shop_id: (i % 10) + 1, year: 2015 + (i % 11), make: make,
          model: MODELS[make][(i / 10) % 5], limit: 25, page: 1 }
      end
      [idx, queries]
    },
    teardown: ->(ctx) { ctx[0].close },
    run: ->(ctx) { ctx[0].search_products_batch(ctx[1]) }
  },
  {
    name: "Global YMM Hierarchy Tree (30k index)",
    iters: 5,
    setup: -> { FitmentFast::Index.from_tsv(FITMENT_TSV) },
    teardown: ->(idx) { idx.close },
    run: ->(idx) { idx.ymm_tree(0) }
  },
  {
    name: "Bulk CSV Normalize + Dedup (12k rows)",
    iters: 2,
    run: -> { FitmentFast.normalize_dedup_csv(MERCHANT_CSV) }
  },
  {
    name: "OE Part-Number Batch Search (25k x 200)",
    iters: 2,
    setup: -> { FitmentFast::OeIndex.from_tsv(OE_TSV) },
    teardown: ->(oe) { oe.close },
    run: ->(oe) { oe.search_batch(1, OE_QUERIES, limit: 50) }
  },
  {
    name: "Shopify App Proxy HMAC Batch (3k reqs)",
    iters: 3,
    run: -> { FitmentFast.verify_proxy_batch(PROXY_QUERIES, SECRET) }
  }
]

header = format("%-42s %11s %11s %10s %8s", "Benchmark", "Pure Ruby", "Rust FFI", "Speedup", "Parity")
puts header
puts "-" * header.length

benchmarks.each do |b|
  # Pure-Ruby run
  set_backend(:ruby)
  ctx_rb = b[:setup] ? b[:setup].call : nil
  rb_ms, rb_out = measure_ms(b[:iters]) { ctx_rb ? b[:run].call(ctx_rb) : b[:run].call }
  b[:teardown]&.call(ctx_rb)

  # Native Rust Fiddle run
  set_backend(:rust)
  ctx_rs = b[:setup] ? b[:setup].call : nil
  # Warmup 1 call if setup is reused? Measure cold-free steady state identically for both
  rs_ms, rs_out = measure_ms(b[:iters]) { ctx_rs ? b[:run].call(ctx_rs) : b[:run].call }
  b[:teardown]&.call(ctx_rs)

  parity = rb_out == rs_out
  raise "PARITY MISMATCH on #{b[:name]}!" unless parity

  speedup = rb_ms / rs_ms
  puts format("%-42s %8.2f ms %8.2f ms %9.2fx %8s", b[:name], rb_ms, rs_ms, speedup, parity ? "PASS" : "FAIL")
end

puts "=" * 92
puts "All 6 benchmarks passed 100% parity assertions."
