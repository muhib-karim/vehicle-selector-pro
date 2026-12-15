#!/usr/bin/env ruby
# Standalone dual-mode parity & audit regression test suite for Vehicle Selector Pro.
# Runs on plain Ruby (>= 3.2) with zero Rails/Bundler dependencies:
#   ruby spec/standalone/fitment_fast_parity_test.rb
#   VSP_DISABLE_RUST=1 ruby spec/standalone/fitment_fast_parity_test.rb

require "minitest/autorun"
require "base64"
require "openssl"
require "set"
require "uri"

ROOT = File.expand_path("../..", __dir__)
require File.join(ROOT, "app/services/fitment_fast")
require File.join(ROOT, "app/services/fitment_fast/native")
require File.join(ROOT, "app/services/fitment_fast/fallback")
require File.join(ROOT, "app/services/fitment_fast/index")
require File.join(ROOT, "app/services/fitment_fast/oe_index")
require File.join(ROOT, "app/services/markdown_renderer")
require File.join(ROOT, "app/services/bulk_fitment_importer")
require File.join(ROOT, "app/services/app_proxy_signature_verifier")

# Minimal ActiveSupport-like #blank? for standalone AppProxySignatureVerifier execution.
unless "".respond_to?(:blank?)
  class Object
    def blank?
      respond_to?(:empty?) ? empty? : !self
    end
  end

  class String
    def blank?
      strip.empty?
    end
  end
end

class FitmentFastParityTest < Minitest::Test
  SAMPLE_TSV = [
    "1\t2024\tFord\tF-150\tLariat\t3.5L EcoBoost V6\tgid://shopify/Product/1001\t0\t90",
    "1\t2024\tFord\tF-150\tXLT\t2.7L EcoBoost V6\tgid://shopify/Product/1002\t0\t90",
    "1\t2024\tFord\tF-150\tLariat\t3.5L EcoBoost V6\tgid://shopify/Product/1003\t0\t90",
    "1\t2024\tFord\tF-150\tXL\t5.0L V8\tgid://shopify/Product/1001\t0\t90",
    "1\t2023\tToyota\tTacoma\tTRD Pro\t3.5L V6\tgid://shopify/Product/1004\t0\t100",
    "1\t2023\tToyota\tTacoma\t\t\tgid://shopify/Product/1005\t0\t90",
    "1\t0\t\t\t\t\tgid://shopify/Product/9001\t1\t40",
    "1\t0\t\t\t\t\tgid://shopify/Product/9002\t1\t40",
    "2\t2022\tHonda\tCivic\tTouring\t1.5L Turbo\tgid://shopify/Product/2001\t0\t90",
    "2\t0\t\t\t\t\tgid://shopify/Product/9999\t1\t40"
  ].join("\n").freeze

  def expected_backend
    %w[1 true yes on].include?(ENV.fetch("VSP_DISABLE_RUST", "").strip.downcase) ? :ruby : :rust
  end

  def with_forced_backend(mode)
    prev = ENV.fetch("VSP_DISABLE_RUST", nil)
    ENV["VSP_DISABLE_RUST"] = mode == :ruby ? "1" : "0"
    FitmentFast.reset_backend!
    yield
  ensure
    if prev.nil?
      ENV.delete("VSP_DISABLE_RUST")
    else
      ENV["VSP_DISABLE_RUST"] = prev
    end
    FitmentFast.reset_backend!
  end

  def sign_proxy_params(params, secret)
    filtered = params.reject { |k, _| %w[signature action controller format].include?(k.to_s) }
    msg = filtered.sort_by { |k, _| k.to_s }.map { |k, v| "#{k}=#{v}" }.join
    sig = OpenSSL::HMAC.hexdigest("SHA256", secret, msg)
    params.merge("signature" => sig)
  end

  def test_backend_mode_and_version
    assert_equal expected_backend, FitmentFast.backend
    if expected_backend == :rust
      assert_equal "0.1.0", FitmentFast.version
      assert FitmentFast.available?
      refute FitmentFast.disabled?
    else
      assert_equal "0.1.0-ruby", FitmentFast.version
      refute FitmentFast.available?
      assert FitmentFast.disabled?
    end
  end

  def test_multi_tenant_index_cascading_and_isolation
    idx = FitmentFast::Index.from_tsv(SAMPLE_TSV)
    assert_equal 10, idx.row_count
    assert_equal expected_backend, idx.backend

    assert_equal [2024, 2023], idx.years(1)
    assert_equal [2022], idx.years(2)
    assert_equal [], idx.years(999)

    assert_equal ["Ford"], idx.makes(1, year: 2024)
    assert_equal ["Toyota"], idx.makes(1, year: 2023)
    assert_equal [], idx.makes(1, year: 2022)
    assert_equal ["Honda"], idx.makes(2, year: 2022)

    assert_equal ["F-150"], idx.models(1, year: 2024, make: "ford")
    assert_equal %w[Lariat XL XLT], idx.trims(1, year: 2024, make: "Ford", model: "f-150")
    assert_equal ["2.7L EcoBoost V6", "3.5L EcoBoost V6", "5.0L V8"],
                 idx.engines(1, year: 2024, make: "Ford", model: "F-150")
    assert_equal ["3.5L EcoBoost V6"],
                 idx.engines(1, year: 2024, make: "Ford", model: "F-150", trim: "lariat")
    assert_equal [], idx.trims(1, year: 2023, make: "Toyota", model: "Tacoma") - ["TRD Pro"]
  ensure
    idx&.close
    idx&.close
  end

  def test_multi_tenant_search_dedup_universal_union_and_pagination
    idx = FitmentFast::Index.from_tsv(SAMPLE_TSV)

    p1 = idx.search_products(1, year: 2024, make: "ford", model: "f-150", limit: 2, page: 1)
    p2 = idx.search_products(1, year: 2024, make: "Ford", model: "F-150", limit: 2, page: 2)
    p3 = idx.search_products(1, year: 2024, make: "Ford", model: "F-150", limit: 2, page: 3)
    p4 = idx.search_products(1, year: 2024, make: "Ford", model: "F-150", limit: 2, page: 4)

    # 3 distinct specific (1001, 1002, 1003; 1001 deduped across Lariat+XL) + 2 universal (9001, 9002) = 5
    assert_equal 5, p1[:total_count]
    assert_equal ["gid://shopify/Product/1001", "gid://shopify/Product/1002"], p1[:product_ids]
    assert_equal %w[1001 1002], p1[:numeric_product_ids]
    assert_equal ["gid://shopify/Product/1003", "gid://shopify/Product/9001"], p2[:product_ids]
    assert_equal ["gid://shopify/Product/9002"], p3[:product_ids]
    assert_equal [], p4[:product_ids]
    assert_equal 5, p4[:total_count]

    # Trim filter excludes 1002 (XLT) and keeps Lariat (1001, 1003) + universal (9001, 9002)
    lariat = idx.search_products(1, year: 2024, make: "Ford", model: "F-150", trim: "Lariat", limit: 10, page: 1)
    assert_equal 4, lariat[:total_count]
    assert_equal %w[1001 1003 9001 9002], lariat[:numeric_product_ids]

    # Shop 2 never receives Shop 1's products
    shop2 = idx.search_products(2, year: 2024, make: "Ford", model: "F-150", limit: 10, page: 1)
    assert_equal 1, shop2[:total_count]
    assert_equal ["gid://shopify/Product/9999"], shop2[:product_ids]
  ensure
    idx&.close
  end

  def test_check_fitment_numeric_gid_universal_and_isolation
    idx = FitmentFast::Index.from_tsv(SAMPLE_TSV)

    exact_num = idx.check_fitment(1, product_id: "1001", year: 2024, make: "Ford", model: "F-150")
    assert_equal({ fits: true, fitment_type: "direct_fit", matched_product_id: "gid://shopify/Product/1001" }, exact_num)

    exact_gid = idx.check_fitment(1, product_id: "gid://shopify/Product/1002", year: 2024, make: "Ford", model: "F-150", trim: "XLT")
    assert_equal true, exact_gid[:fits]

    wrong_trim = idx.check_fitment(1, product_id: "1002", year: 2024, make: "Ford", model: "F-150", trim: "Lariat")
    assert_equal({ fits: false, fitment_type: "none", matched_product_id: nil }, wrong_trim)

    univ = idx.check_fitment(1, product_id: "9001")
    assert_equal({ fits: true, fitment_type: "universal", matched_product_id: "gid://shopify/Product/9001" }, univ)

    unknown = idx.check_fitment(1, product_id: "1001", year: 1999, make: "Saab", model: "900")
    assert_equal "vehicle_not_specified", unknown[:fitment_type]
    assert_equal false, unknown[:fits]

    cross_shop = idx.check_fitment(2, product_id: "1001", year: 2024, make: "Ford", model: "F-150")
    assert_equal false, cross_shop[:fits]
  ensure
    idx&.close
  end

  def test_ymm_tree_global_and_shop_scoped
    idx = FitmentFast::Index.from_tsv(SAMPLE_TSV)
    global_tree = idx.ymm_tree(0)
    assert_equal [2024, 2023, 2022], global_tree.keys
    assert_equal %w[Lariat XL XLT], global_tree[2024]["Ford"]["F-150"][:trims]
    assert_equal ["2.7L EcoBoost V6", "3.5L EcoBoost V6", "5.0L V8"], global_tree[2024]["Ford"]["F-150"][:engines]
    assert_equal ["Touring"], global_tree[2022]["Honda"]["Civic"][:trims]

    shop1_tree = idx.ymm_tree(1)
    assert_equal [2024, 2023], shop1_tree.keys
    refute shop1_tree.key?(2022)

    direct_tree = FitmentFast.build_ymm_tree([
      [2089, "Ford", "F-150", "Lariat", "3.5L"],
      [2089, "Ford", "F-150", "XLT", "2.7L"],
      [2088, "Toyota", "Tacoma", "TRD", "3.5L"]
    ])
    assert_equal [2089, 2088], direct_tree.keys
    assert_equal %w[Lariat XLT], direct_tree[2089]["Ford"]["F-150"][:trims]
    assert_equal %w[2.7L 3.5L], direct_tree[2089]["Ford"]["F-150"][:engines]
  ensure
    idx&.close
  end

  def test_csv_normalization_dedup_bom_quotes_and_errors
    bom = [0xFEFF].pack("U")
    csv = "#{bom} Product_ID , Year , Make , Model , Trim , Engine , Universal , Notes , Image \r\n" \
          "1001,2024,Ford,F-150,Lariat,3.5L,false,\"Initial, note\",https://cdn.example/a.jpg\r\n" \
          "1001,2024,ford,f-150,lariat,3.5l,false,\"Updated \"\"quoted\"\" note\",https://cdn.example/b.jpg\r\n" \
          "1002,,,,,,YES,Universal fit,\r\n" \
          "1002,,,,,,true,Universal override,\r\n" \
          "1003,,,,,,false,Missing vehicle,\r\n" \
          ",2024,Ford,F-150,,,false,Missing id,\r\n".b

    res = FitmentFast.normalize_dedup_csv(csv)
    assert_equal true, res[:ok]
    assert_nil res[:fatal_error]
    assert_equal 6, res[:total_rows]
    assert_equal 2, res[:unique_rows]
    assert_equal 2, res[:duplicates_removed]
    assert_equal 2, res[:error_count]
    assert_includes res[:errors][0], "Year, Make, and Model"
    assert_includes res[:errors][1], "Missing product identifier"
    assert_equal "Updated \"quoted\" note", res[:rows][0][11]
    assert_equal "https://cdn.example/b.jpg", res[:rows][0][13]
    assert_equal true, res[:rows][1][9]
    assert_equal "Universal override", res[:rows][1][11]

    no_cols = FitmentFast.normalize_dedup_csv("a,b\n1,2\n")
    assert_equal false, no_cols[:ok]
    assert_includes no_cols[:fatal_error], "CSV must contain at least one of"

    malformed = FitmentFast.normalize_dedup_csv("product_id,year,make,model\n\"1001,2024,Ford,F-150\n")
    assert_equal false, malformed[:ok]
    assert_includes malformed[:fatal_error], "Malformed CSV"
  end

  def test_oe_index_cross_reference_and_isolation
    tsv = [
      "1\t51372-TG7-A01\tgid://shopify/Product/10",
      "1\t51372-TG7-A01\tgid://shopify/Product/10",
      "1\t51372 TG7 A02\tgid://shopify/Product/11",
      "1\t1806-C41-A00\tgid://shopify/Product/20",
      "2\t51372-TG7-A01\tgid://shopify/Product/99"
    ].join("\n")
    oe = FitmentFast::OeIndex.from_tsv(tsv)

    assert_equal ["gid://shopify/Product/10", "gid://shopify/Product/11"], oe.search(1, "51372tg7")
    assert_equal [["gid://shopify/Product/10"], ["gid://shopify/Product/20"], []],
                 oe.search_batch(1, ["51372-tg7-a01", "c41", "unknown"])
    assert_equal ["gid://shopify/Product/99"], oe.search(2, "51372-TG7-A01")
    assert_equal [], oe.search(99, "51372-TG7-A01")
  ensure
    oe&.close
  end

  def test_hmac_proxy_and_webhook_verification
    secret = "my_super_secret_shopify_key_12345"
    p1 = sign_proxy_params({ "shop" => "apex.myshopify.com", "year" => "2024", "make" => "Ford" }, secret)
    p2 = p1.merge("controller" => "app_proxy/vehicle_filters", "action" => "years")
    tampered = p1.merge("year" => "2023")

    assert AppProxySignatureVerifier.valid?(p1, secret)
    assert AppProxySignatureVerifier.valid?(p2, secret)
    refute AppProxySignatureVerifier.valid?(tampered, secret)
    refute AppProxySignatureVerifier.valid?(p1, "wrong_secret")
    refute AppProxySignatureVerifier.valid?(p1, "")
    refute AppProxySignatureVerifier.valid?({ "shop" => "apex.myshopify.com" }, secret)

    q_valid = URI.encode_www_form(p1)
    q_tampered = URI.encode_www_form(tampered)
    assert_equal [true, false], FitmentFast.verify_proxy_batch([q_valid, q_tampered], secret)

    body = '{"id":42,"title":"Cold Air Intake"}'
    valid_b64 = Base64.strict_encode64(OpenSSL::HMAC.digest("SHA256", secret, body))
    assert FitmentFast.verify_webhook_hmac(body, valid_b64, secret)
    refute FitmentFast.verify_webhook_hmac("#{body} ", valid_b64, secret)
    refute FitmentFast.verify_webhook_hmac(body, valid_b64, "wrong")
    refute FitmentFast.verify_webhook_hmac(body, "", secret)
  end

  def test_strict_rust_vs_ruby_parity_across_all_kernels
    unless FitmentFast.available?
      assert_equal :ruby, FitmentFast.backend
      assert FitmentFast.disabled?
      return
    end

    bom_csv = "#{[0xFEFF].pack('U')}product_id,year,make,model,trim,engine,universal,notes\r\n" \
              "1001,2024,Ford,F-150,Lariat,3.5L,false,\"A, B\"\r\n" \
              "1001,2024,FORD,f-150,LARIAT,3.5l,false,\"C \"\"D\"\"\"\r\n" \
              "1002,,,,,,yes,All vehicles\r\n" \
              "1003,,,,,,false,Bad row\r\n"
    oe_tsv = "1\t51372-TG7-A01\tgid://shopify/Product/10\n1\t1806-C41-A00\tgid://shopify/Product/20\n"
    secret = "parity_secret"
    p_valid = sign_proxy_params({ "shop" => "demo.myshopify.com", "year" => "2024", "make" => "Ford" }, secret)
    queries = [URI.encode_www_form(p_valid), URI.encode_www_form(p_valid.merge("year" => "1999"))]

    results = {}
    %i[rust ruby].each do |mode|
      with_forced_backend(mode) do
        idx = FitmentFast::Index.from_tsv(SAMPLE_TSV)
        oe = FitmentFast::OeIndex.from_tsv(oe_tsv)
        results[mode] = {
          row_count: idx.row_count,
          years: idx.years(1),
          makes: idx.makes(1, year: 2024),
          models: idx.models(1, year: 2024, make: "ford"),
          trims: idx.trims(1, year: 2024, make: "ford", model: "f-150"),
          engines: idx.engines(1, year: 2024, make: "ford", model: "f-150", trim: "lariat"),
          search: idx.search_products(1, year: 2024, make: "Ford", model: "F-150", limit: 3, page: 1),
          search_batch: idx.search_products_batch([
            { shop_id: 1, year: 2024, make: "Ford", model: "F-150", limit: 2, page: 1 },
            { shop_id: 2, year: 2022, make: "Honda", model: "Civic", limit: 10, page: 1 }
          ]),
          check_exact: idx.check_fitment(1, product_id: "1001", year: 2024, make: "Ford", model: "F-150"),
          check_univ: idx.check_fitment(1, product_id: "9001"),
          check_none: idx.check_fitment(1, product_id: "1002", year: 2024, make: "Ford", model: "F-150", trim: "Lariat"),
          tree: idx.ymm_tree(0),
          csv: FitmentFast.normalize_dedup_csv(bom_csv),
          oe: oe.search_batch(1, %w[51372tg7 c41 missing]),
          proxy_batch: FitmentFast.verify_proxy_batch(queries, secret)
        }
        idx.close
        oe.close
      end
    end

    assert_equal results[:ruby], results[:rust]
  end

  def test_ponytail_audit_markdown_renderer_xss_and_edge_cases
    xss = <<~MD
      # Heading with "quotes" & <script>alert(1)</script>

      [Click](javascript:alert(1))
      [Data](data:text/html,<script>alert(1)</script>)
      [Proto](//evil.example/phish)
      [Breakout](https://example.com" onclick="evil)
      [Safe](https://example.com/privacy)
      [Mail](mailto:support@example.com)

      | --- | --- |
    MD

    html = MarkdownRenderer.new(xss).to_html
    refute_includes html, "<script>"
    refute_includes html, "javascript:"
    refute_includes html, "data:text/html"
    refute_includes html, "//evil.example"
    refute_includes html, 'onclick="evil"'
    assert_includes html, '&quot; onclick=&quot;evil'
    assert_includes html, '<a href="https://example.com/privacy" target="_blank" rel="noopener noreferrer">Safe</a>'
    assert_includes html, '<a href="mailto:support@example.com" target="_blank" rel="noopener noreferrer">Mail</a>'
  end

  def test_ponytail_audit_bulk_importer_integration
    fake_fitment_cls = Struct.new(
      :product_id, :universal_fit, :vehicle, :product_handle, :product_title,
      :sku, :product_image, :fitment_notes, :position, :fitment_type,
      keyword_init: true
    ) do
      def save!
        true
      end
    end

    records = []
    assoc = Object.new
    assoc.define_singleton_method(:find_or_initialize_by) do |attrs|
      found = records.find { |r| r.product_id == attrs[:product_id] && r.universal_fit == attrs[:universal_fit] }
      unless found
        found = fake_fitment_cls.new(attrs)
        records << found
      end
      found
    end
    shop = Struct.new(:id, :vehicle_product_fitments).new(1, assoc)

    csv = "product_id,product_title,universal,image\n1001,Mat A,true,https://cdn.example/1.jpg\n1001,Mat B,true,\n"
    res = BulkFitmentImporter.new(shop, csv).import!
    assert_equal 1, res[:success_count]
    assert_equal 1, res[:duplicates_removed]
    assert_equal 0, res[:error_count]
    assert_equal "Mat B", records.first.product_title

    bad = BulkFitmentImporter.new(shop, "a,b\n1,2\n").import!
    assert_equal 1, bad[:error_count]
    assert_includes bad[:errors].first, "CSV must contain at least one of"
  end

  def test_ponytail_audit_static_hardening_invariants
    base_ctrl = File.read(File.join(ROOT, "app/controllers/app_proxy/base_controller.rb"))
    refute_includes base_ctrl, "params.permit!"
    assert_includes base_ctrl, "Digest::SHA256.hexdigest"

    garage_ctrl = File.read(File.join(ROOT, "app/controllers/app_proxy/garage_controller.rb"))
    assert_includes garage_ctrl, "MAX_GARAGE_VEHICLES"
    assert_includes garage_ctrl, "Vehicle.active"

    %w[
      app/controllers/admin/vehicles_controller.rb
      app/controllers/admin/product_fitments_controller.rb
      app/controllers/admin/oe_numbers_controller.rb
    ].each do |rel|
      src = File.read(File.join(ROOT, rel))
      assert_includes src, "sanitize_sql_like", "#{rel} must escape SQL LIKE wildcards"
      assert_includes src, "ESCAPE", "#{rel} must declare LIKE ESCAPE clause"
    end

    search_svc = File.read(File.join(ROOT, "app/services/fitment_search_service.rb"))
    assert_includes search_svc, ".distinct.count(:product_id)"
    refute_includes search_svc, "total_ids.size"

    fitments_ctrl = File.read(File.join(ROOT, "app/controllers/app_proxy/fitments_controller.rb"))
    assert_operator fitments_ctrl.index('fitment_type] == "universal"'), :<,
                    fitments_ctrl.index("fitment_result[:fits]")

    forbidden = /ActionController::Live|send_stream|\.each_key\b|\bhighlight\(|\bsimple_format\b|\bstrip_tags\b|constantize/
    Dir.glob(File.join(ROOT, "app/**/*.{rb,erb}")).each do |file|
      refute_match forbidden, File.read(file), "Forbidden Rails 7.2 advisory API in #{file}"
    end
  end
end
