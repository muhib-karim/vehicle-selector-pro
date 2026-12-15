#![allow(clippy::missing_safety_doc)]

use base64::engine::general_purpose::STANDARD as B64_STANDARD;
use base64::Engine;
use hmac::{Hmac, Mac};
use rustc_hash::{FxHashMap, FxHashSet};
use serde::Serialize;
use sha2::Sha256;
use std::collections::{BTreeMap, BTreeSet};
use std::ffi::{c_char, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;
use subtle::ConstantTimeEq;

type HmacSha256 = Hmac<Sha256>;
type TrimEngineSets = (BTreeSet<String>, BTreeSet<String>);
type ModelTree = BTreeMap<String, TrimEngineSets>;
type MakeTree = BTreeMap<String, ModelTree>;

const GID_PREFIX: &str = "gid://shopify/Product/";
const MAX_PAGE_SIZE: usize = 100;
const VERSION_CSTR: &[u8] = b"0.1.0\0";

#[derive(Clone, Debug)]
struct SpecificEntry {
    trim_lower: String,
    engine_lower: String,
    product_id: String,
}

#[derive(Default)]
struct ShopIndex {
    years: Vec<i32>,
    makes_by_year: FxHashMap<i32, Vec<String>>,
    models_by_ym: FxHashMap<(i32, String), Vec<String>>,
    trims_by_ymm: FxHashMap<(i32, String, String), Vec<String>>,
    engines_by_ymm: FxHashMap<(i32, String, String), Vec<String>>,
    engines_by_ymmt: FxHashMap<(i32, String, String, String), Vec<String>>,
    specific_by_ymm: FxHashMap<(i32, String, String), Vec<SpecificEntry>>,
    universal_products: Vec<String>,
    universal_set: FxHashSet<String>,
}

pub struct VspFitmentIndex {
    shops: FxHashMap<u64, ShopIndex>,
    total_rows: u64,
}

#[derive(Clone)]
struct OeRecord {
    oe_upper: String,
    oe_compact: String,
    product_id: String,
}

pub struct VspOeIndex {
    shops: FxHashMap<u64, Vec<OeRecord>>,
}

unsafe fn slice_from_raw<'a>(ptr: *const c_char, len: usize) -> Option<&'a [u8]> {
    if len == 0 {
        return Some(&[]);
    }
    if ptr.is_null() {
        return None;
    }
    Some(slice::from_raw_parts(ptr.cast::<u8>(), len))
}

fn str_from_raw<'a>(ptr: *const c_char, len: usize) -> Option<std::borrow::Cow<'a, str>> {
    let bytes = unsafe { slice_from_raw(ptr, len)? };
    Some(String::from_utf8_lossy(bytes))
}

fn into_c_string(s: String) -> *mut c_char {
    let clean = if s.as_bytes().contains(&0) {
        s.replace('\0', "")
    } else {
        s
    };
    match CString::new(clean) {
        Ok(c) => c.into_raw(),
        Err(_) => std::ptr::null_mut(),
    }
}

fn product_id_variants(pid: &str) -> (String, String) {
    let trimmed = pid.trim();
    if let Some(stripped) = trimmed.strip_prefix(GID_PREFIX) {
        (trimmed.to_string(), stripped.to_string())
    } else {
        (trimmed.to_string(), format!("{GID_PREFIX}{trimmed}"))
    }
}

fn numeric_product_id(pid: &str) -> String {
    pid.strip_prefix(GID_PREFIX).unwrap_or(pid).to_string()
}

fn compact_oe(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() {
            out.push((b.to_ascii_uppercase()) as char);
        }
    }
    out
}

fn push_unique_str(vec: &mut Vec<String>, val: &str) {
    if !vec.iter().any(|s| s == val) {
        vec.push(val.to_string());
    }
}

fn build_shop_index_finalize(shop: &mut ShopIndex) {
    shop.years.sort_unstable_by(|a, b| b.cmp(a));
    shop.years.dedup();

    for v in shop.makes_by_year.values_mut() {
        v.sort();
        v.dedup();
    }
    for v in shop.models_by_ym.values_mut() {
        v.sort();
        v.dedup();
    }
    for v in shop.trims_by_ymm.values_mut() {
        v.sort();
        v.dedup();
    }
    for v in shop.engines_by_ymm.values_mut() {
        v.sort();
        v.dedup();
    }
    for v in shop.engines_by_ymmt.values_mut() {
        v.sort();
        v.dedup();
    }
    shop.universal_products.sort();
    shop.universal_products.dedup();
}

pub fn build_fitment_index_from_tsv(tsv: &str) -> VspFitmentIndex {
    let mut shops: FxHashMap<u64, ShopIndex> = FxHashMap::default();
    let mut total_rows: u64 = 0;

    for raw_line in tsv.lines() {
        if raw_line.is_empty() {
            continue;
        }
        let mut parts = raw_line.split('\t');
        let Some(shop_s) = parts.next() else { continue };
        let Some(year_s) = parts.next() else { continue };
        let Some(make_s) = parts.next() else { continue };
        let Some(model_s) = parts.next() else { continue };
        let Some(trim_s) = parts.next() else { continue };
        let Some(engine_s) = parts.next() else { continue };
        let Some(product_id_s) = parts.next() else { continue };
        let universal_s = parts.next().unwrap_or("0");

        let Ok(shop_id) = shop_s.trim().parse::<u64>() else { continue };
        let year = year_s.trim().parse::<i32>().unwrap_or(0);
        let make = make_s.trim();
        let model = model_s.trim();
        let trim = trim_s.trim();
        let engine = engine_s.trim();
        let product_id = product_id_s.trim();
        let is_universal = matches!(universal_s.trim(), "1" | "true" | "TRUE" | "yes" | "universal");

        if product_id.is_empty() {
            continue;
        }

        total_rows += 1;
        let shop = shops.entry(shop_id).or_default();

        if is_universal {
            if shop.universal_set.insert(product_id.to_string()) {
                shop.universal_products.push(product_id.to_string());
            }
            continue;
        }

        if year <= 0 || make.is_empty() || model.is_empty() {
            continue;
        }

        let make_lower = make.to_lowercase();
        let model_lower = model.to_lowercase();
        let trim_lower = trim.to_lowercase();
        let engine_lower = engine.to_lowercase();

        let makes_entry = shop.makes_by_year.entry(year).or_insert_with(|| {
            shop.years.push(year);
            Vec::new()
        });
        push_unique_str(makes_entry, make);

        let ym_key = (year, make_lower.clone());
        push_unique_str(shop.models_by_ym.entry(ym_key).or_default(), model);

        let ymm_key = (year, make_lower, model_lower);
        if !trim.is_empty() {
            push_unique_str(shop.trims_by_ymm.entry(ymm_key.clone()).or_default(), trim);
        }
        if !engine.is_empty() {
            push_unique_str(shop.engines_by_ymm.entry(ymm_key.clone()).or_default(), engine);
            if !trim.is_empty() {
                let ymmt_key = (ymm_key.0, ymm_key.1.clone(), ymm_key.2.clone(), trim_lower.clone());
                push_unique_str(shop.engines_by_ymmt.entry(ymmt_key).or_default(), engine);
            }
        }

        shop.specific_by_ymm
            .entry(ymm_key)
            .or_default()
            .push(SpecificEntry {
                trim_lower,
                engine_lower,
                product_id: product_id.to_string(),
            });
    }

    for shop in shops.values_mut() {
        build_shop_index_finalize(shop);
    }

    VspFitmentIndex { shops, total_rows }
}

#[derive(Serialize)]
struct SearchResultJson {
    total_count: usize,
    page: usize,
    page_size: usize,
    product_ids: Vec<String>,
    numeric_product_ids: Vec<String>,
}

#[derive(Serialize)]
struct CheckFitmentJson {
    fits: bool,
    fitment_type: &'static str,
    matched_product_id: Option<String>,
}

#[derive(Serialize)]
struct TreeSpecsJson {
    trims: Vec<String>,
    engines: Vec<String>,
}

#[allow(clippy::too_many_arguments)]
fn search_shop_products(
    index: &VspFitmentIndex,
    shop_id: u64,
    year: i32,
    make_lower: &str,
    model_lower: &str,
    trim_lower: &str,
    engine_lower: &str,
    limit: u32,
    page: u32,
) -> SearchResultJson {
    let page_size = (limit as usize).clamp(1, MAX_PAGE_SIZE);
    let page_num = (page as usize).max(1);
    let offset = (page_num - 1) * page_size;

    if year <= 0 || make_lower.is_empty() || model_lower.is_empty() {
        return SearchResultJson {
            total_count: 0,
            page: page_num,
            page_size,
            product_ids: Vec::new(),
            numeric_product_ids: Vec::new(),
        };
    }

    let Some(shop) = index.shops.get(&shop_id) else {
        return SearchResultJson {
            total_count: 0,
            page: page_num,
            page_size,
            product_ids: Vec::new(),
            numeric_product_ids: Vec::new(),
        };
    };

    let key = (year, make_lower.to_string(), model_lower.to_string());
    let specific = shop.specific_by_ymm.get(&key);
    let cap = shop.universal_products.len() + specific.map_or(0, Vec::len);
    let mut merged: Vec<&str> = Vec::with_capacity(cap);
    for pid in &shop.universal_products {
        merged.push(pid.as_str());
    }
    if let Some(entries) = specific {
        for e in entries {
            if !trim_lower.is_empty() && e.trim_lower != trim_lower {
                continue;
            }
            if !engine_lower.is_empty() && e.engine_lower != engine_lower {
                continue;
            }
            merged.push(e.product_id.as_str());
        }
    }
    merged.sort_unstable();
    merged.dedup();

    let total_count = merged.len();
    let product_ids: Vec<String> = merged
        .into_iter()
        .skip(offset)
        .take(page_size)
        .map(ToString::to_string)
        .collect();
    let numeric_product_ids: Vec<String> = product_ids.iter().map(|p| numeric_product_id(p)).collect();

    SearchResultJson {
        total_count,
        page: page_num,
        page_size,
        product_ids,
        numeric_product_ids,
    }
}

fn serialize_tree(tree: BTreeMap<i32, MakeTree>) -> String {
    let mut out = String::with_capacity(256);
    out.push('{');
    for (yi, (year, makes)) in tree.into_iter().rev().enumerate() {
        if yi > 0 {
            out.push(',');
        }
        out.push('"');
        out.push_str(&year.to_string());
        out.push_str("\":{");
        for (mi, (make, models)) in makes.into_iter().enumerate() {
            if mi > 0 {
                out.push(',');
            }
            out.push_str(&serde_json::to_string(&make).unwrap_or_else(|_| "\"\"".to_string()));
            out.push_str(":{");
            for (moi, (model, (trims, engines))) in models.into_iter().enumerate() {
                if moi > 0 {
                    out.push(',');
                }
                let specs = TreeSpecsJson {
                    trims: trims.into_iter().collect(),
                    engines: engines.into_iter().collect(),
                };
                out.push_str(&serde_json::to_string(&model).unwrap_or_else(|_| "\"\"".to_string()));
                out.push(':');
                out.push_str(&serde_json::to_string(&specs).unwrap_or_else(|_| "{}".to_string()));
            }
            out.push('}');
        }
        out.push('}');
    }
    out.push('}');
    out
}

fn merge_shop_into_tree(shop: &ShopIndex, tree: &mut BTreeMap<i32, MakeTree>) {
    for (&year, makes) in &shop.makes_by_year {
        let make_tree = tree.entry(year).or_default();
        for make in makes {
            let make_l = make.to_lowercase();
            let model_tree = make_tree.entry(make.clone()).or_default();
            if let Some(models) = shop.models_by_ym.get(&(year, make_l.clone())) {
                for model in models {
                    let model_l = model.to_lowercase();
                    let specs = model_tree.entry(model.clone()).or_default();
                    let ymm = (year, make_l.clone(), model_l);
                    if let Some(trims) = shop.trims_by_ymm.get(&ymm) {
                        for t in trims {
                            specs.0.insert(t.clone());
                        }
                    }
                    if let Some(engines) = shop.engines_by_ymm.get(&ymm) {
                        for e in engines {
                            specs.1.insert(e.clone());
                        }
                    }
                }
            }
        }
    }
}

fn build_tree_json_from_iter<'a, I>(rows: I) -> String
where
    I: Iterator<Item = (i32, &'a str, &'a str, &'a str, &'a str)>,
{
    let mut tree: BTreeMap<i32, MakeTree> = BTreeMap::new();

    for (year, make, model, trim, engine) in rows {
        if year <= 0 || make.is_empty() || model.is_empty() {
            continue;
        }
        let specs = tree
            .entry(year)
            .or_default()
            .entry(make.to_string())
            .or_default()
            .entry(model.to_string())
            .or_default();
        if !trim.is_empty() {
            specs.0.insert(trim.to_string());
        }
        if !engine.is_empty() {
            specs.1.insert(engine.to_string());
        }
    }

    serialize_tree(tree)
}

fn parse_rfc4180_csv(input: &str) -> Result<Vec<Vec<String>>, String> {
    let bytes = input.as_bytes();
    let len = bytes.len();
    let mut i = 0usize;
    let mut rows: Vec<Vec<String>> = Vec::new();
    let mut current_row: Vec<String> = Vec::new();
    let mut line_num: usize = 1;

    while i < len {
        let mut field = String::new();
        if bytes[i] == b'"' {
            i += 1;
            let mut closed = false;
            while i < len {
                if bytes[i] == b'"' {
                    if i + 1 < len && bytes[i + 1] == b'"' {
                        field.push('"');
                        i += 2;
                    } else {
                        i += 1;
                        closed = true;
                        break;
                    }
                } else {
                    if bytes[i] == b'\n' {
                        line_num += 1;
                    }
                    let ch = input[i..].chars().next().unwrap();
                    field.push(ch);
                    i += ch.len_utf8();
                }
            }
            if !closed {
                return Err(format!("Unclosed quoted field in line {line_num}."));
            }
            if i < len && bytes[i] != b',' && bytes[i] != b'\n' && bytes[i] != b'\r' {
                return Err(format!("Illegal quoting in line {line_num}."));
            }
        } else {
            let start = i;
            while i < len && bytes[i] != b',' && bytes[i] != b'\n' && bytes[i] != b'\r' {
                if bytes[i] == b'"' {
                    return Err(format!("Illegal quoting in line {line_num}."));
                }
                i += 1;
            }
            field.push_str(&input[start..i]);
        }

        current_row.push(field);

        if i < len && bytes[i] == b',' {
            i += 1;
            if i == len {
                current_row.push(String::new());
                rows.push(std::mem::take(&mut current_row));
            }
        } else if i < len && (bytes[i] == b'\r' || bytes[i] == b'\n') {
            if bytes[i] == b'\r' && i + 1 < len && bytes[i + 1] == b'\n' {
                i += 2;
            } else {
                i += 1;
            }
            line_num += 1;
            rows.push(std::mem::take(&mut current_row));
        } else {
            rows.push(std::mem::take(&mut current_row));
        }
    }

    Ok(rows)
}

#[derive(Serialize)]
struct PackedCsvRow(
    String,      // 0: product_id
    String,      // 1: product_handle
    String,      // 2: product_title
    String,      // 3: sku
    Option<i32>, // 4: year
    String,      // 5: make
    String,      // 6: model
    String,      // 7: trim
    String,      // 8: engine
    bool,        // 9: universal
    String,      // 10: fitment_type
    String,      // 11: notes
    String,      // 12: position
    String,      // 13: image
    String,      // 14: drivetrain
    String,      // 15: body_style
);

#[derive(Serialize)]
struct CsvNormalizeResult {
    ok: bool,
    fatal_error: Option<String>,
    total_rows: usize,
    unique_rows: usize,
    duplicates_removed: usize,
    error_count: usize,
    errors: Vec<String>,
    rows: Vec<PackedCsvRow>,
}

#[derive(Hash, PartialEq, Eq)]
enum DedupKey {
    Universal(String),
    Specific(String, i32, String, String, String, String),
}

fn parse_ruby_to_i(s: &str) -> i32 {
    let trimmed = s.trim_start();
    let bytes = trimmed.as_bytes();
    if bytes.is_empty() {
        return 0;
    }
    let mut idx = 0;
    let neg = if bytes[0] == b'-' {
        idx = 1;
        true
    } else if bytes[0] == b'+' {
        idx = 1;
        false
    } else {
        false
    };
    let start = idx;
    while idx < bytes.len() && bytes[idx].is_ascii_digit() {
        idx += 1;
    }
    if idx == start {
        return 0;
    }
    let val = trimmed[start..idx].parse::<i64>().unwrap_or(0);
    let signed = if neg { -val } else { val };
    signed.clamp(i32::MIN as i64, i32::MAX as i64) as i32
}

fn normalize_dedup_csv_impl(raw_bytes: &[u8]) -> CsvNormalizeResult {
    let text_cow = String::from_utf8_lossy(raw_bytes);
    let text = text_cow.strip_prefix('\u{FEFF}').unwrap_or(&text_cow);

    let parsed = match parse_rfc4180_csv(text) {
        Ok(r) => r,
        Err(msg) => {
            return CsvNormalizeResult {
                ok: false,
                fatal_error: Some(format!("Malformed CSV: {msg}")),
                total_rows: 0,
                unique_rows: 0,
                duplicates_removed: 0,
                error_count: 1,
                errors: vec![format!("Malformed CSV: {msg}")],
                rows: Vec::new(),
            };
        }
    };

    if parsed.is_empty() {
        let msg = "CSV must contain at least one of: 'product_id', 'product_handle', or 'sku'".to_string();
        return CsvNormalizeResult {
            ok: false,
            fatal_error: Some(msg.clone()),
            total_rows: 0,
            unique_rows: 0,
            duplicates_removed: 0,
            error_count: 1,
            errors: vec![msg],
            rows: Vec::new(),
        };
    }

    let mut col_idx: FxHashMap<String, usize> = FxHashMap::default();
    for (idx, h) in parsed[0].iter().enumerate() {
        let key = h.trim().to_lowercase();
        if !key.is_empty() {
            col_idx.entry(key).or_insert(idx);
        }
    }

    let has_ident = col_idx.contains_key("product_id")
        || col_idx.contains_key("product_handle")
        || col_idx.contains_key("sku");
    if !has_ident {
        let msg = "CSV must contain at least one of: 'product_id', 'product_handle', or 'sku'".to_string();
        return CsvNormalizeResult {
            ok: false,
            fatal_error: Some(msg.clone()),
            total_rows: 0,
            unique_rows: 0,
            duplicates_removed: 0,
            error_count: 1,
            errors: vec![msg],
            rows: Vec::new(),
        };
    }

    let i_pid = col_idx.get("product_id").copied();
    let i_handle = col_idx.get("product_handle").copied();
    let i_title = col_idx.get("product_title").copied();
    let i_sku = col_idx.get("sku").copied();
    let i_year = col_idx.get("year").copied();
    let i_make = col_idx.get("make").copied();
    let i_model = col_idx.get("model").copied();
    let i_trim = col_idx.get("trim").copied();
    let i_engine = col_idx.get("engine").copied();
    let i_universal = col_idx.get("universal").copied();
    let i_fitment_type = col_idx.get("fitment_type").copied();
    let i_notes = col_idx.get("notes").copied();
    let i_fitment_notes = col_idx.get("fitment_notes").copied();
    let i_position = col_idx.get("position").copied();
    let i_image = col_idx.get("image").copied();
    let i_image_url = col_idx.get("image_url").copied();
    let i_drivetrain = col_idx.get("drivetrain").copied();
    let i_body_style = col_idx.get("body_style").copied();

    fn get_raw(row: &[String], idx: Option<usize>) -> Option<&str> {
        idx.and_then(|k| row.get(k)).map(String::as_str)
    }
    fn get_present(row: &[String], idx: Option<usize>) -> Option<&str> {
        get_raw(row, idx).filter(|s| !s.trim().is_empty())
    }

    let data_rows = &parsed[1..];
    let total_rows = data_rows.len();
    let mut errors: Vec<String> = Vec::new();
    let mut out_rows: Vec<PackedCsvRow> = Vec::with_capacity(total_rows);
    let mut seen: FxHashMap<DedupKey, usize> = FxHashMap::default();
    let mut duplicates_removed: usize = 0;

    for (idx, row) in data_rows.iter().enumerate() {
        let line_num = idx + 2;
        let product_id = get_present(row, i_pid)
            .or_else(|| get_present(row, i_handle))
            .or_else(|| get_present(row, i_sku));

        let Some(product_id) = product_id else {
            errors.push(format!("Row {line_num}: Missing product identifier"));
            continue;
        };

        let universal_raw = get_raw(row, i_universal).unwrap_or("").trim().to_lowercase();
        let is_universal = matches!(universal_raw.as_str(), "true" | "1" | "yes" | "y" | "universal");

        let product_handle = get_present(row, i_handle).unwrap_or("");
        let product_title = get_present(row, i_title).unwrap_or("");
        let sku = get_present(row, i_sku).unwrap_or("");
        let image = get_present(row, i_image)
            .or_else(|| get_present(row, i_image_url))
            .unwrap_or("");
        let notes = get_raw(row, i_notes)
            .or_else(|| get_raw(row, i_fitment_notes))
            .unwrap_or("");
        let position = get_raw(row, i_position).unwrap_or("");
        let fitment_type = get_present(row, i_fitment_type).unwrap_or("direct_fit");
        let drivetrain = get_raw(row, i_drivetrain).unwrap_or("").trim();
        let body_style = get_raw(row, i_body_style).unwrap_or("").trim();

        let (year_opt, make, model, trim, engine, dedup_key) = if is_universal {
            (None, "", "", "", "", DedupKey::Universal(product_id.to_string()))
        } else {
            let y = parse_ruby_to_i(get_raw(row, i_year).unwrap_or(""));
            let mk = get_raw(row, i_make).unwrap_or("").trim();
            let md = get_raw(row, i_model).unwrap_or("").trim();
            let tr = get_raw(row, i_trim).unwrap_or("").trim();
            let en = get_raw(row, i_engine).unwrap_or("").trim();

            if y <= 0 || mk.is_empty() || md.is_empty() {
                errors.push(format!(
                    "Row {line_num}: Non-universal fitment requires Year, Make, and Model"
                ));
                continue;
            }
            (
                Some(y),
                mk,
                md,
                tr,
                en,
                DedupKey::Specific(
                    product_id.to_string(),
                    y,
                    mk.to_lowercase(),
                    md.to_lowercase(),
                    tr.to_lowercase(),
                    en.to_lowercase(),
                ),
            )
        };

        let packed = PackedCsvRow(
            product_id.to_string(),
            product_handle.to_string(),
            product_title.to_string(),
            sku.to_string(),
            year_opt,
            make.to_string(),
            model.to_string(),
            trim.to_string(),
            engine.to_string(),
            is_universal,
            fitment_type.to_string(),
            notes.to_string(),
            position.to_string(),
            image.to_string(),
            drivetrain.to_string(),
            body_style.to_string(),
        );

        if let Some(&slot) = seen.get(&dedup_key) {
            out_rows[slot] = packed;
            duplicates_removed += 1;
        } else {
            let slot = out_rows.len();
            seen.insert(dedup_key, slot);
            out_rows.push(packed);
        }
    }

    let error_count = errors.len();
    let unique_rows = out_rows.len();
    CsvNormalizeResult {
        ok: true,
        fatal_error: None,
        total_rows,
        unique_rows,
        duplicates_removed,
        error_count,
        errors,
        rows: out_rows,
    }
}

pub fn build_oe_index_from_tsv(tsv: &str) -> VspOeIndex {
    let mut shops: FxHashMap<u64, Vec<OeRecord>> = FxHashMap::default();
    for line in tsv.lines() {
        if line.is_empty() {
            continue;
        }
        let mut parts = line.split('\t');
        let Some(shop_s) = parts.next() else { continue };
        let Some(oe_s) = parts.next() else { continue };
        let Some(pid_s) = parts.next() else { continue };

        let Ok(shop_id) = shop_s.trim().parse::<u64>() else { continue };
        let oe = oe_s.trim();
        let pid = pid_s.trim();
        if oe.is_empty() || pid.is_empty() {
            continue;
        }
        shops.entry(shop_id).or_default().push(OeRecord {
            oe_upper: oe.to_uppercase(),
            oe_compact: compact_oe(oe),
            product_id: pid.to_string(),
        });
    }
    VspOeIndex { shops }
}

fn search_oe_single(records: &[OeRecord], query: &str, limit: usize) -> Vec<String> {
    let q_upper = query.trim().to_uppercase();
    let q_compact = compact_oe(query);
    if q_upper.is_empty() {
        return Vec::new();
    }
    let mut matched: Vec<&str> = Vec::new();
    for rec in records {
        if rec.oe_upper.contains(&q_upper)
            || (!q_compact.is_empty() && rec.oe_compact.contains(&q_compact))
        {
            matched.push(rec.product_id.as_str());
        }
    }
    matched.sort_unstable();
    matched.dedup();
    matched.into_iter().take(limit).map(ToString::to_string).collect()
}

fn hex_encode_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

fn verify_hmac_hex(message: &[u8], provided_hex: &[u8], secret: &[u8]) -> bool {
    if secret.is_empty() || provided_hex.is_empty() {
        return false;
    }
    let Ok(mut mac) = HmacSha256::new_from_slice(secret) else {
        return false;
    };
    mac.update(message);
    let expected = hex_encode_lower(&mac.finalize().into_bytes());
    let provided_lower: Vec<u8> = provided_hex.iter().map(|b| b.to_ascii_lowercase()).collect();
    expected.as_bytes().ct_eq(&provided_lower).into()
}

fn verify_hmac_b64(body: &[u8], provided_b64: &[u8], secret: &[u8]) -> bool {
    if secret.is_empty() || provided_b64.is_empty() {
        return false;
    }
    let Ok(mut mac) = HmacSha256::new_from_slice(secret) else {
        return false;
    };
    mac.update(body);
    let expected = B64_STANDARD.encode(mac.finalize().into_bytes());
    expected.as_bytes().ct_eq(provided_b64).into()
}

fn url_decode_component(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b'%' if i + 2 < bytes.len() => {
                let h1 = (bytes[i + 1] as char).to_digit(16);
                let h2 = (bytes[i + 2] as char).to_digit(16);
                if let (Some(a), Some(b)) = (h1, h2) {
                    out.push(((a << 4) | b) as u8);
                    i += 3;
                } else {
                    out.push(b'%');
                    i += 1;
                }
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn verify_proxy_query_line(query: &str, secret: &[u8]) -> bool {
    if secret.is_empty() || query.is_empty() {
        return false;
    }
    let mut provided_sig: Option<String> = None;
    let mut pairs: Vec<(String, String)> = Vec::new();

    for part in query.split('&') {
        if part.is_empty() {
            continue;
        }
        let (k_raw, v_raw) = match part.split_once('=') {
            Some((k, v)) => (k, v),
            None => (part, ""),
        };
        let k = url_decode_component(k_raw);
        let v = url_decode_component(v_raw);
        if k == "signature" {
            provided_sig = Some(v);
        } else if matches!(k.as_str(), "action" | "controller" | "format") {
            continue;
        } else {
            pairs.push((k, v));
        }
    }

    let Some(sig) = provided_sig else {
        return false;
    };
    if sig.is_empty() {
        return false;
    }

    pairs.sort_by(|a, b| a.0.cmp(&b.0));
    let mut message = String::new();
    for (k, v) in pairs {
        message.push_str(&k);
        message.push('=');
        message.push_str(&v);
    }
    verify_hmac_hex(message.as_bytes(), sig.as_bytes(), secret)
}

// =========================================================================
// C ABI Exports
// =========================================================================

#[no_mangle]
pub extern "C" fn vsp_version() -> *const c_char {
    VERSION_CSTR.as_ptr().cast::<c_char>()
}

#[no_mangle]
pub unsafe extern "C" fn vsp_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = CString::from_raw(ptr);
    }
}

#[no_mangle]
pub unsafe extern "C" fn vsp_index_new_tsv(tsv_ptr: *const c_char, tsv_len: usize) -> *mut VspFitmentIndex {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(tsv) = str_from_raw(tsv_ptr, tsv_len) else {
            return std::ptr::null_mut();
        };
        Box::into_raw(Box::new(build_fitment_index_from_tsv(&tsv)))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_index_free(idx: *mut VspFitmentIndex) {
    if !idx.is_null() {
        let _ = Box::from_raw(idx);
    }
}

#[no_mangle]
pub unsafe extern "C" fn vsp_index_row_count(idx: *const VspFitmentIndex) -> u64 {
    if idx.is_null() {
        return 0;
    }
    (*idx).total_rows
}

#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub unsafe extern "C" fn vsp_index_cascading_options(
    idx: *const VspFitmentIndex,
    shop_id: u64,
    level: u32,
    year: i32,
    make_ptr: *const c_char,
    make_len: usize,
    model_ptr: *const c_char,
    model_len: usize,
    trim_ptr: *const c_char,
    trim_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if idx.is_null() {
            return into_c_string("[]".to_string());
        }
        let index = &*idx;
        let Some(shop) = index.shops.get(&shop_id) else {
            return into_c_string("[]".to_string());
        };
        let make = str_from_raw(make_ptr, make_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let model = str_from_raw(model_ptr, model_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let trim = str_from_raw(trim_ptr, trim_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();

        let json = match level {
            0 => serde_json::to_string(&shop.years).unwrap_or_else(|_| "[]".to_string()),
            1 => {
                if year <= 0 {
                    "[]".to_string()
                } else {
                    shop.makes_by_year
                        .get(&year)
                        .and_then(|v| serde_json::to_string(v).ok())
                        .unwrap_or_else(|| "[]".to_string())
                }
            }
            2 => {
                if year <= 0 || make.is_empty() {
                    "[]".to_string()
                } else {
                    shop.models_by_ym
                        .get(&(year, make))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .unwrap_or_else(|| "[]".to_string())
                }
            }
            3 => {
                if year <= 0 || make.is_empty() || model.is_empty() {
                    "[]".to_string()
                } else {
                    shop.trims_by_ymm
                        .get(&(year, make, model))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .unwrap_or_else(|| "[]".to_string())
                }
            }
            4 => {
                if year <= 0 || make.is_empty() || model.is_empty() {
                    "[]".to_string()
                } else if !trim.is_empty() {
                    shop.engines_by_ymmt
                        .get(&(year, make, model, trim))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .unwrap_or_else(|| "[]".to_string())
                } else {
                    shop.engines_by_ymm
                        .get(&(year, make, model))
                        .and_then(|v| serde_json::to_string(v).ok())
                        .unwrap_or_else(|| "[]".to_string())
                }
            }
            _ => "[]".to_string(),
        };
        into_c_string(json)
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub unsafe extern "C" fn vsp_index_search_products(
    idx: *const VspFitmentIndex,
    shop_id: u64,
    year: i32,
    make_ptr: *const c_char,
    make_len: usize,
    model_ptr: *const c_char,
    model_len: usize,
    trim_ptr: *const c_char,
    trim_len: usize,
    engine_ptr: *const c_char,
    engine_len: usize,
    limit: u32,
    page: u32,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if idx.is_null() {
            let page_size = (limit as usize).clamp(1, MAX_PAGE_SIZE);
            let page_num = (page as usize).max(1);
            let empty = SearchResultJson {
                total_count: 0,
                page: page_num,
                page_size,
                product_ids: Vec::new(),
                numeric_product_ids: Vec::new(),
            };
            return into_c_string(serde_json::to_string(&empty).unwrap_or_else(|_| "{}".to_string()));
        }
        let make = str_from_raw(make_ptr, make_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let model = str_from_raw(model_ptr, model_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let trim = str_from_raw(trim_ptr, trim_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let engine = str_from_raw(engine_ptr, engine_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();

        let res = search_shop_products(&*idx, shop_id, year, &make, &model, &trim, &engine, limit, page);
        into_c_string(serde_json::to_string(&res).unwrap_or_else(|_| "{}".to_string()))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_index_search_products_batch(
    idx: *const VspFitmentIndex,
    queries_tsv_ptr: *const c_char,
    queries_tsv_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if idx.is_null() {
            return into_c_string("[]".to_string());
        }
        let Some(tsv) = str_from_raw(queries_tsv_ptr, queries_tsv_len) else {
            return into_c_string("[]".to_string());
        };
        if tsv.is_empty() {
            return into_c_string("[]".to_string());
        }
        let index = &*idx;
        let results: Vec<SearchResultJson> = tsv
            .split('\n')
            .map(|line| {
                let mut parts = line.split('\t');
                let shop_id = parts.next().unwrap_or("0").trim().parse::<u64>().unwrap_or(0);
                let year = parts.next().unwrap_or("0").trim().parse::<i32>().unwrap_or(0);
                let make = parts.next().unwrap_or("").trim().to_lowercase();
                let model = parts.next().unwrap_or("").trim().to_lowercase();
                let trim = parts.next().unwrap_or("").trim().to_lowercase();
                let engine = parts.next().unwrap_or("").trim().to_lowercase();
                let limit = parts.next().unwrap_or("50").trim().parse::<u32>().unwrap_or(50);
                let page = parts.next().unwrap_or("1").trim().parse::<u32>().unwrap_or(1);
                search_shop_products(index, shop_id, year, &make, &model, &trim, &engine, limit, page)
            })
            .collect();
        into_c_string(serde_json::to_string(&results).unwrap_or_else(|_| "[]".to_string()))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[allow(clippy::too_many_arguments)]
#[no_mangle]
pub unsafe extern "C" fn vsp_index_check_fitment(
    idx: *const VspFitmentIndex,
    shop_id: u64,
    product_id_ptr: *const c_char,
    product_id_len: usize,
    year: i32,
    make_ptr: *const c_char,
    make_len: usize,
    model_ptr: *const c_char,
    model_len: usize,
    trim_ptr: *const c_char,
    trim_len: usize,
    engine_ptr: *const c_char,
    engine_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let make_resp = |fits: bool, fitment_type: &'static str, matched: Option<String>| {
            let r = CheckFitmentJson {
                fits,
                fitment_type,
                matched_product_id: matched,
            };
            into_c_string(serde_json::to_string(&r).unwrap_or_else(|_| "{}".to_string()))
        };

        if idx.is_null() {
            return make_resp(false, "vehicle_not_specified", None);
        }
        let pid = str_from_raw(product_id_ptr, product_id_len)
            .map(|s| s.trim().to_string())
            .unwrap_or_default();
        if pid.is_empty() {
            return make_resp(false, "none", None);
        }

        let index = &*idx;
        let Some(shop) = index.shops.get(&shop_id) else {
            return make_resp(false, "vehicle_not_specified", None);
        };

        let (v1, v2) = product_id_variants(&pid);
        if shop.universal_set.contains(&v1) {
            return make_resp(true, "universal", Some(v1));
        }
        if shop.universal_set.contains(&v2) {
            return make_resp(true, "universal", Some(v2));
        }

        let make = str_from_raw(make_ptr, make_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let model = str_from_raw(model_ptr, model_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let trim = str_from_raw(trim_ptr, trim_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();
        let engine = str_from_raw(engine_ptr, engine_len)
            .map(|s| s.trim().to_lowercase())
            .unwrap_or_default();

        if year <= 0 || make.is_empty() || model.is_empty() {
            return make_resp(false, "vehicle_not_specified", None);
        }

        let key = (year, make, model);
        let Some(entries) = shop.specific_by_ymm.get(&key) else {
            return make_resp(false, "vehicle_not_specified", None);
        };

        for e in entries {
            if !trim.is_empty() && e.trim_lower != trim {
                continue;
            }
            if !engine.is_empty() && e.engine_lower != engine {
                continue;
            }
            if e.product_id == v1 || e.product_id == v2 {
                return make_resp(true, "direct_fit", Some(e.product_id.clone()));
            }
        }

        make_resp(false, "none", None)
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_index_ymm_tree(idx: *const VspFitmentIndex, shop_id: u64) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if idx.is_null() {
            return into_c_string("{}".to_string());
        }
        let index = &*idx;
        let mut tree: BTreeMap<i32, MakeTree> = BTreeMap::new();
        if shop_id == 0 {
            for shop in index.shops.values() {
                merge_shop_into_tree(shop, &mut tree);
            }
        } else if let Some(shop) = index.shops.get(&shop_id) {
            merge_shop_into_tree(shop, &mut tree);
        }
        into_c_string(serialize_tree(tree))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_build_ymm_tree_tsv(tsv_ptr: *const c_char, tsv_len: usize) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(tsv) = str_from_raw(tsv_ptr, tsv_len) else {
            return into_c_string("{}".to_string());
        };
        let iter = tsv.lines().filter_map(|line| {
            if line.is_empty() {
                return None;
            }
            let mut parts = line.split('\t');
            let year = parts.next()?.trim().parse::<i32>().ok()?;
            let make = parts.next()?.trim();
            let model = parts.next()?.trim();
            let trim = parts.next().unwrap_or("").trim();
            let engine = parts.next().unwrap_or("").trim();
            Some((year, make, model, trim, engine))
        });
        into_c_string(build_tree_json_from_iter(iter))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_normalize_dedup_csv(csv_ptr: *const c_char, csv_len: usize) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(bytes) = slice_from_raw(csv_ptr, csv_len) else {
            return std::ptr::null_mut();
        };
        let res = normalize_dedup_csv_impl(bytes);
        into_c_string(serde_json::to_string(&res).unwrap_or_else(|_| "{}".to_string()))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_oe_index_new_tsv(tsv_ptr: *const c_char, tsv_len: usize) -> *mut VspOeIndex {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(tsv) = str_from_raw(tsv_ptr, tsv_len) else {
            return std::ptr::null_mut();
        };
        Box::into_raw(Box::new(build_oe_index_from_tsv(&tsv)))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_oe_index_free(idx: *mut VspOeIndex) {
    if !idx.is_null() {
        let _ = Box::from_raw(idx);
    }
}

#[no_mangle]
pub unsafe extern "C" fn vsp_oe_index_search_batch(
    idx: *const VspOeIndex,
    shop_id: u64,
    queries_nl_ptr: *const c_char,
    queries_nl_len: usize,
    limit: u32,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        if idx.is_null() {
            return into_c_string("[]".to_string());
        }
        let Some(queries_str) = str_from_raw(queries_nl_ptr, queries_nl_len) else {
            return into_c_string("[]".to_string());
        };
        let index = &*idx;
        let cap = (limit as usize).clamp(1, 500);
        let records = index.shops.get(&shop_id).map(Vec::as_slice).unwrap_or(&[]);

        let results: Vec<Vec<String>> = queries_str
            .split('\n')
            .map(|q| search_oe_single(records, q, cap))
            .collect();

        into_c_string(serde_json::to_string(&results).unwrap_or_else(|_| "[]".to_string()))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[no_mangle]
pub unsafe extern "C" fn vsp_verify_proxy_signature(
    canonical_pairs_ptr: *const c_char,
    canonical_pairs_len: usize,
    provided_sig_ptr: *const c_char,
    provided_sig_len: usize,
    secret_ptr: *const c_char,
    secret_len: usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(msg) = slice_from_raw(canonical_pairs_ptr, canonical_pairs_len) else {
            return -1;
        };
        let Some(sig) = slice_from_raw(provided_sig_ptr, provided_sig_len) else {
            return -1;
        };
        let Some(secret) = slice_from_raw(secret_ptr, secret_len) else {
            return -1;
        };
        i32::from(verify_hmac_hex(msg, sig, secret))
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vsp_verify_webhook_hmac(
    body_ptr: *const c_char,
    body_len: usize,
    provided_b64_ptr: *const c_char,
    provided_b64_len: usize,
    secret_ptr: *const c_char,
    secret_len: usize,
) -> i32 {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(body) = slice_from_raw(body_ptr, body_len) else {
            return -1;
        };
        let Some(sig) = slice_from_raw(provided_b64_ptr, provided_b64_len) else {
            return -1;
        };
        let Some(secret) = slice_from_raw(secret_ptr, secret_len) else {
            return -1;
        };
        i32::from(verify_hmac_b64(body, sig, secret))
    }))
    .unwrap_or(-1)
}

#[no_mangle]
pub unsafe extern "C" fn vsp_verify_proxy_batch(
    queries_nl_ptr: *const c_char,
    queries_nl_len: usize,
    secret_ptr: *const c_char,
    secret_len: usize,
) -> *mut c_char {
    catch_unwind(AssertUnwindSafe(|| {
        let Some(queries) = str_from_raw(queries_nl_ptr, queries_nl_len) else {
            return into_c_string("[]".to_string());
        };
        let Some(secret) = slice_from_raw(secret_ptr, secret_len) else {
            return into_c_string("[]".to_string());
        };
        if queries.is_empty() {
            return into_c_string("[]".to_string());
        }
        let flags: Vec<bool> = queries
            .split('\n')
            .map(|q| verify_proxy_query_line(q, secret))
            .collect();
        into_c_string(serde_json::to_string(&flags).unwrap_or_else(|_| "[]".to_string()))
    }))
    .unwrap_or(std::ptr::null_mut())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    unsafe fn take_c_string(ptr: *mut c_char) -> String {
        assert!(!ptr.is_null());
        let s = CStr::from_ptr(ptr).to_string_lossy().into_owned();
        vsp_free_string(ptr);
        s
    }

    #[test]
    fn multi_tenant_index_cascading_search_and_batch() {
        let tsv = concat!(
            "1\t2024\tFord\tF-150\tLariat\t3.5L EcoBoost\tgid://shopify/Product/1001\t0\t90\n",
            "1\t2024\tFord\tF-150\tXLT\t2.7L EcoBoost\tgid://shopify/Product/1002\t0\t90\n",
            "1\t0\t\t\t\t\tgid://shopify/Product/9001\t1\t40\n",
            "2\t1999\tHonda\tCivic\tEX\t1.6L\tgid://shopify/Product/2001\t0\t90\n"
        );
        let idx = unsafe { vsp_index_new_tsv(tsv.as_ptr().cast(), tsv.len()) };
        assert!(!idx.is_null());
        assert_eq!(unsafe { vsp_index_row_count(idx) }, 4);

        unsafe {
            let years1 = take_c_string(vsp_index_cascading_options(
                idx, 1, 0, 0, std::ptr::null(), 0, std::ptr::null(), 0, std::ptr::null(), 0,
            ));
            assert_eq!(years1, "[2024]");

            let batch_q = "1\t2024\tford\tf-150\t\t\t2\t1\n2\t1999\thonda\tcivic\t\t\t10\t1";
            let batch: serde_json::Value = serde_json::from_str(&take_c_string(
                vsp_index_search_products_batch(idx, batch_q.as_ptr().cast(), batch_q.len()),
            ))
            .unwrap();
            assert_eq!(batch[0]["total_count"], 3);
            assert_eq!(batch[0]["numeric_product_ids"], serde_json::json!(["1001", "1002"]));
            assert_eq!(batch[1]["total_count"], 1);
            assert_eq!(batch[1]["numeric_product_ids"], serde_json::json!(["2001"]));

            let check_num: serde_json::Value = serde_json::from_str(&take_c_string(
                vsp_index_check_fitment(
                    idx,
                    1,
                    b"1001".as_ptr().cast(),
                    4,
                    2024,
                    b"Ford".as_ptr().cast(),
                    4,
                    b"F-150".as_ptr().cast(),
                    5,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                ),
            ))
            .unwrap();
            assert_eq!(check_num["fits"], true);
            assert_eq!(check_num["fitment_type"], "direct_fit");

            let check_iso: serde_json::Value = serde_json::from_str(&take_c_string(
                vsp_index_check_fitment(
                    idx,
                    2,
                    b"1001".as_ptr().cast(),
                    4,
                    2024,
                    b"Ford".as_ptr().cast(),
                    4,
                    b"F-150".as_ptr().cast(),
                    5,
                    std::ptr::null(),
                    0,
                    std::ptr::null(),
                    0,
                ),
            ))
            .unwrap();
            assert_eq!(check_iso["fits"], false);

            let tree_json = take_c_string(vsp_index_ymm_tree(idx, 0));
            assert!(tree_json.find("\"2024\"").unwrap() < tree_json.find("\"1999\"").unwrap());
        }

        unsafe { vsp_index_free(idx) };
    }

    #[test]
    fn csv_bom_quotes_dedup_and_malformed() {
        let csv = "\u{FEFF}product_id,year,make,model,trim,universal,notes\r\n\
1001,2024,Ford,F-150,Lariat,false,\"First, note\"\r\n\
1001,2024,ford,f-150,lariat,false,\"Updated \"\"quoted\"\" note\"\r\n\
1002,,,,,true,Universal mat\r\n\
1003,,,,,\r\n";
        let res = normalize_dedup_csv_impl(csv.as_bytes());
        assert!(res.ok);
        assert_eq!(res.total_rows, 4);
        assert_eq!(res.unique_rows, 2);
        assert_eq!(res.duplicates_removed, 1);
        assert_eq!(res.error_count, 1);
        assert!(res.errors[0].contains("Year, Make, and Model"));
        assert_eq!(res.rows[0].11, "Updated \"quoted\" note");

        let bad = "product_id,year,make,model\n\"1001,2024,Ford,F-150\n";
        let bad_res = normalize_dedup_csv_impl(bad.as_bytes());
        assert!(!bad_res.ok);
        assert!(bad_res.fatal_error.unwrap().contains("Malformed CSV"));
    }

    #[test]
    fn oe_index_is_shop_scoped_and_normalizes() {
        let tsv = "1\t51372-TG7-A01\tgid://shopify/Product/10\n\
                   1\t1806-C41-A00\tgid://shopify/Product/20\n\
                   2\t51372-TG7-A01\tgid://shopify/Product/99\n";
        let idx = unsafe { vsp_oe_index_new_tsv(tsv.as_ptr().cast(), tsv.len()) };
        let queries = "51372tg7\nc41";
        let json = unsafe {
            take_c_string(vsp_oe_index_search_batch(
                idx,
                1,
                queries.as_ptr().cast(),
                queries.len(),
                50,
            ))
        };
        let parsed: Vec<Vec<String>> = serde_json::from_str(&json).unwrap();
        assert_eq!(parsed[0], vec!["gid://shopify/Product/10"]);
        assert_eq!(parsed[1], vec!["gid://shopify/Product/20"]);
        unsafe { vsp_oe_index_free(idx) };
    }

    #[test]
    fn proxy_and_webhook_hmac_verification() {
        let secret = b"shopify_secret_123";
        let msg = b"make=Fordshop=demo.myshopify.comyear=2024";
        let mut mac = HmacSha256::new_from_slice(secret).unwrap();
        mac.update(msg);
        let hex_sig = hex_encode_lower(&mac.finalize().into_bytes());

        assert_eq!(
            unsafe {
                vsp_verify_proxy_signature(
                    msg.as_ptr().cast(),
                    msg.len(),
                    hex_sig.as_ptr().cast(),
                    hex_sig.len(),
                    secret.as_ptr().cast(),
                    secret.len(),
                )
            },
            1
        );

        let batch_q = format!(
            "year=2024&shop=demo.myshopify.com&make=Ford&signature={hex_sig}\n\
             year=2023&shop=demo.myshopify.com&make=Ford&signature={hex_sig}"
        );
        let batch_json = unsafe {
            take_c_string(vsp_verify_proxy_batch(
                batch_q.as_ptr().cast(),
                batch_q.len(),
                secret.as_ptr().cast(),
                secret.len(),
            ))
        };
        assert_eq!(batch_json, "[true,false]");

        let body = br#"{"id":42}"#;
        let mut wmac = HmacSha256::new_from_slice(secret).unwrap();
        wmac.update(body);
        let b64 = B64_STANDARD.encode(wmac.finalize().into_bytes());
        assert_eq!(
            unsafe {
                vsp_verify_webhook_hmac(
                    body.as_ptr().cast(),
                    body.len(),
                    b64.as_ptr().cast(),
                    b64.len(),
                    secret.as_ptr().cast(),
                    secret.len(),
                )
            },
            1
        );
    }

    #[test]
    fn ymm_tree_builds_sorted_descending_years() {
        let tsv = "2023\tToyota\tTacoma\tTRD\t3.5L\n\
                   2024\tFord\tF-150\tXLT\t2.7L\n\
                   2024\tFord\tF-150\tLariat\t3.5L\n";
        let json = unsafe { take_c_string(vsp_build_ymm_tree_tsv(tsv.as_ptr().cast(), tsv.len())) };
        assert!(json.find("\"2024\"").unwrap() < json.find("\"2023\"").unwrap());
        let v: serde_json::Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v["2024"]["Ford"]["F-150"]["trims"], serde_json::json!(["Lariat", "XLT"]));
        assert_eq!(v["2023"]["Toyota"]["Tacoma"]["engines"], serde_json::json!(["3.5L"]));
    }
}
