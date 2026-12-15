/*
 * Vehicle Selector Pro - Native Rust Fitment Engine C ABI (libfitment_fast)
 *
 * All functions are safe to call from C or Ruby Fiddle:
 * - No Rust panics unwind across the FFI boundary.
 * - Returned heap-allocated UTF-8 strings MUST be released with vsp_free_string().
 * - Returned opaque index handles MUST be released with vsp_index_free() /
 *   vsp_oe_index_free().
 * - All string pointer/length arguments accept UTF-8 byte slices; passing
 *   NULL with len == 0 is treated as an empty string.
 */

#ifndef VEHICLE_SELECTOR_PRO_FITMENT_FAST_H
#define VEHICLE_SELECTOR_PRO_FITMENT_FAST_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct VspFitmentIndex VspFitmentIndex;
typedef struct VspOeIndex VspOeIndex;

/* Library metadata & memory management */
const char *vsp_version(void);
void vsp_free_string(char *ptr);

/* Multi-tenant YMMTE Fitment Index */
VspFitmentIndex *vsp_index_new_tsv(const char *tsv_ptr, size_t tsv_len);
void vsp_index_free(VspFitmentIndex *idx);
uint64_t vsp_index_row_count(const VspFitmentIndex *idx);

/*
 * Cascading dropdown options for a shop.
 * level:
 *   0 = years (JSON array of integers, descending)
 *   1 = makes (requires year)
 *   2 = models (requires year, make)
 *   3 = trims (requires year, make, model)
 *   4 = engines (requires year, make, model; optional trim)
 */
char *vsp_index_cascading_options(
    const VspFitmentIndex *idx,
    uint64_t shop_id,
    uint32_t level,
    int32_t year,
    const char *make_ptr,
    size_t make_len,
    const char *model_ptr,
    size_t model_len,
    const char *trim_ptr,
    size_t trim_len
);

/*
 * Multi-tenant vehicle-to-product search (specific UNION universal, deduped,
 * sorted ascending by product_id, paginated).
 * Returns JSON: {"total_count", "page", "page_size", "product_ids", "numeric_product_ids"}.
 */
char *vsp_index_search_products(
    const VspFitmentIndex *idx,
    uint64_t shop_id,
    int32_t year,
    const char *make_ptr,
    size_t make_len,
    const char *model_ptr,
    size_t model_len,
    const char *trim_ptr,
    size_t trim_len,
    const char *engine_ptr,
    size_t engine_len,
    uint32_t limit,
    uint32_t page
);

/*
 * Batch multi-tenant vehicle-to-product search.
 * Each newline-delimited TSV record: shop_id\tyear\tmake\tmodel\ttrim\tengine\tlimit\tpage
 * Returns JSON array of search result objects matching vsp_index_search_products.
 */
char *vsp_index_search_products_batch(
    const VspFitmentIndex *idx,
    const char *queries_tsv_ptr,
    size_t queries_tsv_len
);

/*
 * Multi-tenant fitment check supporting both numeric and gid://shopify/Product/<id>.
 * Returns JSON: {"fits", "fitment_type", "matched_product_id"}.
 */
char *vsp_index_check_fitment(
    const VspFitmentIndex *idx,
    uint64_t shop_id,
    const char *product_id_ptr,
    size_t product_id_len,
    int32_t year,
    const char *make_ptr,
    size_t make_len,
    const char *model_ptr,
    size_t model_len,
    const char *trim_ptr,
    size_t trim_len,
    const char *engine_ptr,
    size_t engine_len
);

/*
 * Build deduplicated Year -> Make -> Model -> {trims, engines} JSON tree.
 * shop_id == 0 builds the global tree across all indexed rows; shop_id > 0
 * scopes to that shop.
 */
char *vsp_index_ymm_tree(const VspFitmentIndex *idx, uint64_t shop_id);

/*
 * Build global YMM tree directly from raw vehicle TSV lines:
 *   year\tmake\tmodel\ttrim\tengine\n
 */
char *vsp_build_ymm_tree_tsv(const char *tsv_ptr, size_t tsv_len);

/*
 * Bulk CSV fitment normalization, validation & O(N) deduplication.
 * Strips UTF-8 BOM, parses RFC-4180 CSV, validates product/vehicle fields,
 * collapses duplicate fitments (last-write-wins at first-seen order), and
 * returns JSON with normalized compact rows + error list.
 */
char *vsp_normalize_dedup_csv(const char *csv_ptr, size_t csv_len);

/* Multi-tenant OE part-number cross-reference index */
VspOeIndex *vsp_oe_index_new_tsv(const char *tsv_ptr, size_t tsv_len);
void vsp_oe_index_free(VspOeIndex *idx);
char *vsp_oe_index_search_batch(
    const VspOeIndex *idx,
    uint64_t shop_id,
    const char *queries_nl_ptr,
    size_t queries_nl_len,
    uint32_t limit
);

/* Constant-time Shopify App Proxy & Webhook HMAC-SHA256 verification */
int32_t vsp_verify_proxy_signature(
    const char *canonical_pairs_ptr,
    size_t canonical_pairs_len,
    const char *provided_sig_ptr,
    size_t provided_sig_len,
    const char *secret_ptr,
    size_t secret_len
);

int32_t vsp_verify_webhook_hmac(
    const char *body_ptr,
    size_t body_len,
    const char *provided_b64_ptr,
    size_t provided_b64_len,
    const char *secret_ptr,
    size_t secret_len
);

/*
 * Batch Shopify App Proxy signature verification.
 * Each newline-delimited record is a raw URL query string (k1=v1&k2=v2&signature=...).
 * Returns JSON array of booleans matching each input line.
 */
char *vsp_verify_proxy_batch(
    const char *queries_nl_ptr,
    size_t queries_nl_len,
    const char *secret_ptr,
    size_t secret_len
);

#ifdef __cplusplus
}
#endif

#endif /* VEHICLE_SELECTOR_PRO_FITMENT_FAST_H */
