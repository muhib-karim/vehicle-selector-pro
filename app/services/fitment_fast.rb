module FitmentFast
  CSV_COLUMNS = %w[
    product_id product_handle product_title sku year make model trim engine
    universal fitment_type notes position image drivetrain body_style
  ].freeze

  DISABLE_VALUES = %w[1 true yes on].freeze

  module_function

  def disabled?
    DISABLE_VALUES.include?(ENV.fetch("VSP_DISABLE_RUST", "").strip.downcase)
  end

  def available?
    !disabled? && Native.loaded?
  end

  def backend
    available? ? :rust : :ruby
  end

  def reset_backend!
    Native.reset!
  end

  def version
    return Native.version if available?

    "0.1.0-ruby"
  end

  def normalize_dedup_csv(csv_content)
    return Native.normalize_dedup_csv(csv_content) if available?

    Fallback.normalize_dedup_csv(csv_content)
  end

  def build_ymm_tree(rows)
    return Native.build_ymm_tree(rows) if available?

    Fallback.build_ymm_tree(rows)
  end

  def verify_proxy_signature(canonical_message, provided_signature, secret)
    return Native.verify_proxy_signature(canonical_message, provided_signature, secret) if available?

    Fallback.verify_proxy_signature(canonical_message, provided_signature, secret)
  end

  def verify_proxy_batch(query_strings, secret)
    return Native.verify_proxy_batch(query_strings, secret) if available?

    Fallback.verify_proxy_batch(query_strings, secret)
  end

  def verify_webhook_hmac(raw_body, provided_hmac, secret)
    return Native.verify_webhook_hmac(raw_body, provided_hmac, secret) if available?

    Fallback.verify_webhook_hmac(raw_body, provided_hmac, secret)
  end
end
