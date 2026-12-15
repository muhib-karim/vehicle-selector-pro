# Changelog

All notable changes to Vehicle Selector Pro are documented here.

## [Unreleased]

Security & correctness audit pass plus optional fat-LTO Rust C-ABI acceleration via Ruby stdlib `Fiddle`.

### Added
- **Fat-LTO Rust C-ABI accelerator (`rust/fitment-fast`)** with C99 header (`rust/fitment-fast/include/fitment_fast.h`), loaded from Ruby via stdlib `Fiddle` (zero additional gem dependencies) and wired through `FitmentFast` (`app/services/fitment_fast.rb` and `app/services/fitment_fast/*`) with an automatic 100%-parity pure-Ruby fallback toggled via `VSP_DISABLE_RUST=1`.
- Accelerated hot paths wired into `BulkFitmentImporter`, `VehicleHierarchyService`, `AppProxySignatureVerifier`, and `Webhooks::BaseController`, delivering **1.30x–17.12x** speedups across multi-tenant YMMTE index build (7.54x), batch fitment search (1.30x), global YMM hierarchy tree generation (17.12x), RFC-4180 bulk CSV normalization & deduplication (8.65x), shop-scoped OE part-number cross-reference batch search (8.37x), and Shopify App Proxy HMAC batch verification (9.04x).
- **Standalone dual-mode Minitest suite** (`spec/standalone/fitment_fast_parity_test.rb`) verifying strict Rust-vs-Ruby parity, multi-tenant isolation, `VSP_DISABLE_RUST=1` toggle, and audit regressions with zero Rails/Bundler dependencies.
- **Reproducible benchmark** (`benchmarks/bench_rust_accel.rb`) comparing native `Fiddle` Rust against the pure-Ruby fallback with strict parity assertions on every kernel.

### Security & Fixed
- **`MarkdownRenderer` XSS hardening**: HTML-escape `"` and `'` alongside `&`/`<`/`>`, restrict links to safe schemes (`https://`, `http://`, `mailto:`, `#`, single-slash `/`), add `rel="noopener noreferrer"`, and guard separator-only tables against `NoMethodError`.
- **Admin SQL `LIKE` wildcard escaping**: sanitize search queries with `sanitize_sql_like` + `ESCAPE '\'` in `Admin::VehiclesController`, `Admin::ProductFitmentsController`, and `Admin::OeNumbersController`.
- **Admin CSV & bulk hardening**: added UTF-8 BOM stripping, case-insensitive headers, `CSV::MalformedCSVError` handling, and 10 MB upload caps to `Admin::OeNumbersController#import` and `Admin::BulkImportsController#create`; clamped `over_plan_limit?` `import_size >= 0`; validated and capped integer `vehicle_ids` in `Admin::ProductFitmentsController#bulk_assign`.
- **App Proxy hardening & scalability**: replaced `params.permit!` in `AppProxy::BaseController#response_etag` with a SHA-256 digest over `request.query_parameters.sort`; capped `AppProxy::GarageController` to 50 active integer vehicle IDs; replaced full-catalog `product_id` pluck in `FitmentSearchService#search_products` with SQL `COUNT(DISTINCT product_id)`.
- **Analytics universal metric fix**: `AppProxy::FitmentsController#record_analytics` now checks `fitment_type == "universal"` before `fits` so universal fitment checks record under the `"universal"` metric instead of being shadowed by `"fits"`.
- **Storefront widget (`vehicle-selector.js`)**: fixed exponential duplicate event listener stacking when clicking Reset (extracted `populateYears()`), bounded API cache (`MAX_CACHE_ENTRIES = 200`) while skipping failed responses, validated `localStorage` vehicle/garage shapes, and sanitized `collectionHandle`. Expanded `scripts/check_vehicle_selector.js` to 6 automated checks.

### Verification
- `cargo clippy --all-targets -- -D warnings`: 0 warnings; `cargo test --release`: 5 passed, 0 failed; `gcc -std=c99 -Wall -Wextra -Werror -fsyntax-only`: clean.
- Dual-mode Ruby parity & audit suite: 12 runs, 321 assertions (Rust `Fiddle`) and 12 runs, 322 assertions (`VSP_DISABLE_RUST=1` pure Ruby), 0 failures, 0 errors, 0 skips.
- `node --check` + `node scripts/check_vehicle_selector.js`: 6 checks passed; `python3 scripts/check_links.py`: 0 problems.

## [1.4.0] - 2026-10-22

CI repair and release-readiness pass. v1.4.0 follows v1.3.0; the existing
v1.0.0 tag and release (2026-08-30) are left untouched.

### Fixed
- **Red CI on Dependabot updates.** With no `.ruby-version` and
  `ruby ">= 3.2.0"` in the Gemfile, Dependabot resolved the lockfile against
  its own Ruby 4.0 and locked `rbs 4.2.0` (needs Ruby >= 3.3), while CI
  hard-coded Ruby 3.2, so `bundle install` exited with code 5 in RuboCop,
  Dependency audit and Tests (run 39296245242).

### Changed
- **Ruby 3.2 -> 3.4.11**, pinned in `.ruby-version` and read by the Gemfile
  (`ruby file:`), `ruby/setup-ruby`, the Dockerfile (`ruby:3.4.11-slim`) and
  Dependabot. Ruby 3.2 reached end of life in 2026.
- **Lockfile:** `x86_64-linux` platform added, Bundler 2.4.19 -> 2.6.9 (the
  version Ruby 3.4.11 ships), `openssl` gem pinned to the 3.3.3 default gem
  so nothing compiles it.
- RuboCop targets Ruby 3.4.
- CI also runs on `upgrade/**` and `release/**` pushes and on demand.
- Pages landing page: architecture, video and walkthrough links replace the
  dead hosted-demo link; dark mode, visible keyboard focus, AA contrast.
- README: showcase posters, code-backed architecture diagram, CI job table,
  Ruby 3.4.11 install notes.

### Added
- `spec/config/toolchain_consistency_spec.rb`: fails if the running Ruby,
  Gemfile, lockfile, openssl pin or Dockerfile (`FROM` tag, and copying
  `.ruby-version` before `bundle install`) drift from `.ruby-version`.
- Docker image build job in CI; the build would otherwise have broken on the
  new `ruby file:` Gemfile line, which no CI job exercised.
- SimpleCov line + branch coverage; CI uploads the `coverage-report` artifact.
- Brakeman (pinned to 8.1.0) in the Dependency audit job, with reasons for
  each accepted warning in `config/brakeman.ignore`; bundler-audit pinned to 0.9.3.
- Dependabot ignores the `openssl` gem, which follows `.ruby-version`.
- CI: read-only `permissions`, a concurrency group, and gitleaks tarball
  checksum verification.
- Secret-scan job (gitleaks 8.28.0, full history); historical dummy-secret
  hits pinned by fingerprint in `.gitleaksignore`.
- Interactive architecture diagram (Archify) on GitHub Pages, sourced from
  `docs/architecture.archify.json`.
- `HANDOFF.md`, `TASKS.md`, `SKILLS_USED.md`, `docs/PROJECT_BRAIN.md`.

### Removed
- Seven Active Storage advisory ignores from `.bundler-audit.yml`; none
  match Rails 7.2.3.2 any more.

### Verification
- 119 RSpec examples, 0 failures; 13 Minitest integration runs, 0 failures;
  line coverage 51.1%, branch 51.06%. RuboCop clean, zeitwerk green,
  bundler-audit and Brakeman clean (with the documented ignores), gitleaks clean.

## [1.3.2] — 2026-09-01

Presentation and demo-experience polish; catalog wave 4.

### Added
- **Catalog wave 4**: 20 new products (54 total) across Maintenance, Electrical, Wipers,
  Filters, Interior, Exterior, Armor, Towing, Chassis and Lighting — each with full
  descriptions, vehicle fitment mappings (318 fitments total) and manufacturer-style
  spec sheets on the product page. 19 freely-licensed photos fetched from Wikimedia
  Commons with curated picks and attribution in `public/demo-products/CREDITS.md`.
- **Demo billing walkthrough** (`/demo/admin/billing`): plan buttons now open an overlay
  explaining exactly what happens on a real store (Shopify's native plan-confirmation
  checkout, 14-day trial) and offer a clearly-labeled **simulated plan switch** so the
  CURRENT badge and import limits can be demonstrated without a Shopify session.
  A "DEMO PREVIEW" pill marks the page everywhere it appears.

### Fixed
- **README videos**: the inline players pointed at stale `user-attachments` uploads that
  no longer matched the final renders. Both videos now stream from GitHub Pages
  (`video/mp4`, byte-identical to the current renders, faststart for instant playback).
- **Seed bug**: the Mustang 2.3L intake matched `engine LIKE '%EcoBoost%'` (the trim, not
  the engine), leaving the product with zero fitments and invisible on the storefront.

### Changed
- **Merchant UI motion polish**: shared easing curve, hover/focus/active transitions on
  buttons, nav, cards, stat tiles and table rows, a soft page-entrance animation and a
  breathing live-status dot — all disabled under `prefers-reduced-motion`.

### Verification
- 103 RSpec examples, 0 failures · RuboCop clean (134 files) · zeitwerk green.

## [1.3.1] — 2026-09-01

Rails 7.1.6 → 7.2.3.2 security upgrade.

### Changed
- **Rails 7.1.6 → 7.2.3.2**: resolves GHSA-v55j-83pf-r9cq (actionview XSS),
  GHSA-89vf-4333-qx8v (activesupport ReDoS) and GHSA-2j26-frm8-cmj9
  (activesupport SafeBuffer#% XSS) — removed from the bundler-audit whitelist.
  Framework defaults bumped to 7.2; the app's custom config (Sidekiq adapter,
  Active Record encryption, CSP, Solid Cache) preserved and verified.
- **Branch protection**: `main` now requires the CI check to pass and forbids
  force-pushes/deletions.

### Verification
- 101 RSpec examples, 0 failures · 12 integration runs · zeitwerk green ·
  RuboCop clean · bundler-audit: no vulnerabilities.

## [1.3.0] — 2026-09-01

Storefront analytics dashboard.

### Analytics
- **Admin analytics dashboard** (`/admin/analytics`) in the command-center UI: metric tiles
  (checks, guarantees fits, fit rate, no-fit, universal) and a zero-filled daily checks chart
  with a 7/30/90-day range selector.
- **Per-make breakdown**: the storefront check path now records a `make` dimension alongside
  the overall total, and the dashboard renders a checks-by-make bar list with per-make fit rates.
- **`FitmentAnalytic` query helpers** (`total`, `series`, `by_make`) over the daily aggregates,
  and a new `dimension_value` column so makes/values are stored as their own rows instead of
  colliding under a bare dimension name. All reads stay per-shop scoped.
- **Public demo routes** for the new pages: `/demo/admin/analytics`, `/demo/admin/billing`,
  and `/demo/admin/oe-numbers` render the real admin views read-only against the demo shop
  (billing never touches Shopify from the demo path).

## [1.2.0] — 2026-09-01

Shopify Billing API subscription flow with free trial + paid tiers.

### Billing
- **Multi-tier plan catalogue** (`BillingPlan`): Free (0, capped), Pro ($9.99, 14-day trial),
  and Pro Plus ($29.99, 14-day trial), each with a Shopify-native recurring subscription
  charge and a fitment ceiling for bulk imports.
- **`Shopify::BillingService`** creates subscriptions via the Shopify Billing GraphQL API
  (`appSubscriptionCreate`), redirects the merchant to Shopify's native checkout
  (`confirmationUrl`), and reconciles `shops.billing_plan` from the shop's
  `currentAppInstallation.activeSubscriptions` (test-mode aware).
- **Billing admin page** (`/admin/billing`): plan cards with price/trial, start-subscription
  CTA, and a return callback that marks the shop paid after checkout. Refuses to stack a
  second charge when a shop already has an active billable subscription.
- **Bulk import gating**: `Admin::BulkImportsController` rejects (and routes to billing) any
  import that would push the shop past its tier's plan ceiling; upgrading raises the limit.

## [1.1.0] — 2026-09-01

Production-grade hardening pass (Phases 1–5).

### Reliability
- **Solid Cache** (Postgres-backed) is now the production cache default when
  `REDIS_URL` is unset, replacing the per-machine memory fallback so
  `FitmentSearchService` cache invalidation stays correct across machines.
- **Webhook dedup**: every delivery is recorded against a unique
  `(shop_domain, webhook_id)` index, so Shopify replays ack with 200 without
  double-processing. Stale rows pruned automatically (7-day retention).
- **Metafield sync resilience**: each batch is marked synced immediately after
  it succeeds, and `sync_all` only replays `pending_sync` products — a partial
  failure never re-syncs the whole catalog. Sync logs now track failed counts.
- **Metafield sync debounce**: a 30s cache window coalesces per-product sync
  jobs during bulk imports, with a re-enqueue tail so the newest write always
  reaches Shopify.

### Performance
- Composite indexes on the fitment search hot paths (shop+universal+product,
  shop+synced+last_synced, product+shop, make+model, shop+fitment_type).
- Search pagination moved into SQL (`OR`-combined specific/universal query with
  LIMIT/OFFSET) so page requests no longer materialize the whole catalog.
- App Proxy responses now carry ETags so Shopify/browser caches return 304.

### Observability & security
- Structured JSON request logging via **lograge** (health checks excluded).
- `GET /health/deep` checks DB + cache; wired into Fly machine checks and the
  deploy workflow's post-deploy verification.
- **Sentry** error tracking (Rails + Sidekiq, dead-job alerts) when `SENTRY_DSN`
  is set; release tagged with `GIT_SHA`.
- Security headers on every response: CSP with Shopify frame-ancestors,
  nosniff, referrer policy, permissions policy.
- **bundler-audit** job in CI + **Dependabot** for Ruby and Actions deps.
- `docs/OPERATIONS.md` runbook: health checks, Fly Postgres backups, restore
  procedure, logs/Sentry, incident checklist.

### Beyond-spec foundations (growth path)
- **Fitment confidence scoring** per fitment type (oem 1.0 / direct 0.9 /
  modified 0.5 / universal 0.4), exposed in API payloads.
- **OE-number cross-reference** (`oe_numbers` table) with `?oe=` app proxy
  search so shoppers can find parts by factory part number.
- **Billing foundation** (`billing_plan` / expiry columns + `on_paid_plan?`).
- **Analytics foundation** (daily `fitment_analytics` aggregates written
  off-request by a background job).

### OE number admin UI
- New **OE part numbers** page in the merchant admin (sidebar → Configure):
  add a single OE number per product, search the registry, remove entries,
  and bulk-import from CSV (`product_id,oe_number`, duplicates skipped) with
  a downloadable template. Searchable in the storefront via the existing
  `?oe=` app proxy endpoint.

### Security
- Upgraded **sqlite3 1.7 → 2.9.6** fixing two use-after-free advisories
  (GHSA-mwm8-39rw-8826, GHSA-28hh-pr2h-2w89).
- Added `.bundler-audit.yml` documenting the remaining advisories that are
  not exploitable in this deployment (Active Storage unused, Puma PROXY
  protocol not enabled, `current_shopify_domain` helper never used) and the
  tracked Rails 7.1→7.2 / shopify_app 22→23 upgrade; the CI audit job still
  fails on any advisory not whitelisted.

## [1.0.0] — 2026-08-30

First production release — deployed and verified end-to-end on Fly.io against a
live Shopify development store.

### Added
- Rails 7.1 multi-tenant application with shop-scoped models and encrypted tokens.
- Storefront Theme App Extension: cascading YMMTE **Vehicle Selector Filter** block
  and live **Product Fitment Badge** block (vanilla JS, no ScriptTag APIs).
- HMAC-SHA256 verified App Proxy API (`/apps/vehicle-selector/*`): years, makes,
  models, trims, engines, search, check_fitment (numeric + GID product IDs),
  product_fitments, garage. Per-shop cache versioning and Rack::Attack throttling.
- GraphQL Admin API synchronization of fitment data to `custom.vehicle_fitment`
  product metafields (JSON, pinned, storefront PUBLIC_READ) via `metafieldsSet`
  in batches of 25, with retry/backoff for throttled queries.
- Async webhook pipeline: HMAC-verified endpoints enqueueing Sidekiq jobs for
  `products/create|update|delete`, `app/uninstalled`, `shop/update` and the
  mandatory privacy topics.
- Polaris-styled merchant admin: dashboard, fitment rules, vehicle library,
  bulk CSV import, sync activity monitor, widget settings.
- Fly.io deployment: Puma web + Sidekiq worker + Postgres cluster + private Redis;
  `rails db:migrate` release command; `/up` health check.
- Test suites: isolated unit harness (11 runs / 35 assertions) and full-stack
  integration tests booting the real app (9 runs / 28 assertions).
- Storefront preview harness (`/storefront_preview`, development only) rendering
  the real extension assets against the live API.

### Fixed during production hardening
- Pinned `connection_pool ~> 2.4` (3.x breaks Rails 7.1 redis cache store boot).
- Created `tmp/pids` in the image (Puma pidfile crash on boot).
- `CreateAppSettings` migration duplicate-index failure on Postgres (`index: false`).
- Dummy `DATABASE_URL` build arg so `assets:precompile` can boot during image build.
- Zeitwerk eager-load failures: per-file Shopify error classes + inflections;
  removed five unrouted skeleton controllers.
- Mounted `ShopifyApp::Engine` after application routes so webhook POSTs reach
  the app's controllers instead of raising `NoWebhookHandler`.

[1.4.0]: https://github.com/muhib-karim/vehicle-selector-pro/releases/tag/v1.4.0
[1.0.0]: https://github.com/muhib-karim/vehicle-selector-pro/releases/tag/v1.0.0
