<div align="center">

<img src="docs/assets/brand/banner.png" alt="Vehicle Selector Pro" width="100%">



<!-- vet-brand-kit:start -->
<p align="center">
  <img src="docs/assets/brand/logo.svg" alt="Vehicle Selector Pro logo" width="60" height="60">
</p>

<p align="center">
  <a href="https://muhib-karim.github.io/vehicle-selector-pro/"><img src="docs/assets/brand/btn-site.svg" alt="Live Showcase"></a>
  <a href="#quick-start"><img src="docs/assets/brand/btn-quickstart.svg" alt="Quickstart"></a>
  <a href="#architecture"><img src="docs/assets/brand/btn-architecture.svg" alt="Architecture"></a>
  <a href="SECURITY.md"><img src="docs/assets/brand/btn-security.svg" alt="Security"></a>
</p>
<!-- vet-brand-kit:end -->
**Year / Make / Model / Trim / Engine fitment for Shopify stores**

[![CI](https://github.com/muhib-karim/vehicle-selector-pro/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/muhib-karim/vehicle-selector-pro/actions/workflows/ci.yml?query=branch%3Amain)
[![Security scans](https://img.shields.io/badge/security-brakeman%20%C2%B7%20bundler--audit%20%C2%B7%20gitleaks-blue)](.github/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/muhib-karim/vehicle-selector-pro?color=brightgreen)](https://github.com/muhib-karim/vehicle-selector-pro/releases)
[![Ruby 3.4.11](https://img.shields.io/badge/ruby-3.4.11-CC342D?logo=ruby&logoColor=white)](.ruby-version)
[![Rails 7.2](https://img.shields.io/badge/rails-7.2-D30001?logo=rubyonrails&logoColor=white)](Gemfile)
[![License: MIT](https://img.shields.io/github/license/muhib-karim/vehicle-selector-pro?color=brightgreen)](LICENSE)
[![Total Downloads](https://img.shields.io/github/downloads/muhib-karim/vehicle-selector-pro/total?style=for-the-badge&color=22C55E&label=Total%20Downloads)](https://github.com/muhib-karim/vehicle-selector-pro/releases)
[![GitHub Stars](https://img.shields.io/github/stars/muhib-karim/vehicle-selector-pro?style=for-the-badge&color=FBBF24&label=Stars)](https://github.com/muhib-karim/vehicle-selector-pro/stargazers)
[![GitHub Forks](https://img.shields.io/github/forks/muhib-karim/vehicle-selector-pro?style=for-the-badge&color=38BDF8&label=Forks)](https://github.com/muhib-karim/vehicle-selector-pro/network/members)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-Support-FFDD00?style=for-the-badge&logo=buymeacoffee&logoColor=071222&labelColor=0B192E)](https://buymeacoffee.com/muhib.karim)

[Project report](https://muhib-karim.github.io/vehicle-selector-pro/) · [Demo videos](https://muhib-karim.github.io/vehicle-selector-pro/demo/videos.html) · [Interactive walkthrough](https://muhib-karim.github.io/vehicle-selector-pro/demo/index.html) · [Architecture diagram](https://muhib-karim.github.io/vehicle-selector-pro/architecture.html) · [Changelog](CHANGELOG.md)

</div>

---


<!-- vet-poster:start -->
<p align="center">
  <img src="docs/assets/brand/poster.png" alt="Vehicle Selector Pro architecture overview" width="100%">
</p>
<!-- vet-poster:end -->

## What it is

Vehicle Selector Pro is a multi-tenant **Shopify app** for automotive parts stores, built with **Ruby on Rails 7.2**. Merchants attach Year / Make / Model / Trim / Engine (YMMTE) fitment data to products. Shoppers pick their vehicle from cascading dropdowns on the storefront and see a **"Guaranteed Exact Fit" / "Does NOT Fit" / "Universal Fit"** badge on every product page.

The app has three parts:

- a **Rails backend** (admin UI, App Proxy API, webhooks, background jobs),
- a **Shopify Theme App Extension** (Liquid blocks + vanilla JS) that renders the widget and badges in the merchant's theme,
- a **public demo harness** (`/demo`, `/demo/admin`) that renders the storefront and admin with seeded demo data and no Shopify install.

## Key features

- **Cascading YMMTE selector.** Year → Make → Model → Trim → Engine dropdowns served by HMAC-verified App Proxy endpoints (`app/controllers/app_proxy/`).
- **Product fitment badges.** Exact fit / no fit / universal fit on product pages (`extensions/.../blocks/product_fitment_badge.liquid`).
- **My Garage.** Shoppers save several vehicles in `localStorage` and switch between them across pages.
- **OE part-number search.** Look up parts by factory OE number (`OeNumber` model, admin CSV import).
- **Merchant admin.** Dashboard, vehicle library, product-fitment matrix, bulk CSV import, widget settings, sync monitor.
- **Metafield sync.** Fitment JSON is written to `custom.vehicle_fitment` with the GraphQL `metafieldsSet` mutation in batches of 25 (`Shopify::MetafieldSyncService`), handling throttling and retries.
- **Webhook pipeline.** 8 webhook endpoints (`products/create|update|delete`, `app/uninstalled`, `shop/update`, 3 GDPR topics), processed asynchronously with Sidekiq and replay protection (`WebhookDelivery`).
- **Plans & billing.** 3 tiers (Free / Pro / Pro Plus) through the Shopify Billing API with trial periods, and plan limits on bulk imports (`BillingPlan`, `Shopify::BillingService`).
- **Storefront analytics.** Daily fitment checks, fit rate, and checks-by-make over 7/30/90-day ranges, built from async daily aggregates.
- **Ops.** `/up` and `/health/deep` health checks, structured JSON logging, Sentry, CSP and security headers, Rack::Attack throttling, encrypted shop tokens.

<a id="demo"></a>

## Showcase

Two narrated walkthroughs, one per audience. Click a poster to open the video gallery.

<table>
<tr>
<td width="50%"><a href="https://muhib-karim.github.io/vehicle-selector-pro/demo/videos.html"><img src="demo/vehicle-selector-shopper-poster.jpg" alt="Shopper walkthrough video: picking a vehicle and browsing parts with fitment badges"></a><br><b>Shopper journey</b>: pick a vehicle, browse parts, save it to My Garage.</td>
<td width="50%"><a href="https://muhib-karim.github.io/vehicle-selector-pro/demo/videos.html"><img src="demo/vehicle-selector-merchant-poster.jpg" alt="Merchant walkthrough video: fitment matrix, bulk import and metafield sync in the admin"></a><br><b>Merchant admin</b>: fitment matrix, bulk CSV import, sync monitor, billing.</td>
</tr>
</table>

The screenshots below are captures of the app's `/demo` and `/demo/admin` routes running against the seed data. They are committed under [`demo/autoplay/frames_live/`](demo/autoplay/frames_live).

<div align="center">

**Storefront: cascading selector**

<img src="demo/autoplay/frames_live/04_storefront_home.png" alt="Storefront home with cascading Year/Make/Model/Trim/Engine selector and shop-by-category tiles" width="100%">

**Vehicle-filtered results with fitment badges**

<img src="demo/autoplay/frames_live/07_storefront_collection.png" alt="Collection page filtered to a 2023 Ford F-150 showing parts with Guaranteed Exact Fit badges" width="100%">

**Merchant admin: product fitment matrix**

<img src="demo/autoplay/frames_live/03_fitment_rules.png" alt="Admin product fitment matrix with product-to-vehicle mappings and sync status" width="100%">

</div>

More screenshots (PDP, garage, dashboard, vehicles, settings, imports, sync, analytics, billing, OE numbers) are in [`demo/autoplay/frames_live/`](demo/autoplay/frames_live).

Narrated walkthrough videos and the project report are published on GitHub Pages by [`pages.yml`](.github/workflows/pages.yml): [video gallery](https://muhib-karim.github.io/vehicle-selector-pro/demo/videos.html) · [interactive walkthrough](https://muhib-karim.github.io/vehicle-selector-pro/demo/index.html) · [project report](https://muhib-karim.github.io/vehicle-selector-pro/).

> **Hosted demo status.** [`deploy.yml`](.github/workflows/deploy.yml) targets a Fly.io app at `vehicle-selector-pro.fly.dev`. When this README was last updated, that hostname did not resolve, so don't treat it as live. To see the demo, run it locally (below).

## Quick start

Requirements: Ruby 3.4.11 (pinned in [`.ruby-version`](.ruby-version), which `rbenv` reads as-is; `asdf`, `mise` and `chruby` can be configured to), Bundler 2.6, and SQLite for development. Redis is needed only if you run Sidekiq jobs.

```bash
git clone https://github.com/muhib-karim/vehicle-selector-pro.git
cd vehicle-selector-pro
bundle install
cp .env.example .env          # set SHOPIFY_API_KEY, SHOPIFY_API_SECRET, SHOPIFY_STORE_DOMAIN, HOST
bundle exec rails db:prepare
bundle exec rails db:seed     # loads the demo catalog
bundle exec rails server
```

Then open:

| URL | What you get |
|---|---|
| `http://localhost:3000/demo` | Public storefront preview (selector, collection, PDP, garage) |
| `http://localhost:3000/demo/admin` | Read-only merchant admin preview |
| `http://localhost:3000/up` | Liveness check |

Background jobs (webhooks, metafield sync, analytics) need Redis and a worker:

```bash
bundle exec sidekiq -C config/sidekiq.yml
```

Environment variables. Local values go in `.env` (see [`.env.example`](.env.example)); production values are Fly secrets.

| Variable | Needed | Purpose |
|---|---|---|
| `SHOPIFY_API_KEY`, `SHOPIFY_API_SECRET` | Always | App credentials. The secret also verifies webhook and App Proxy signatures |
| `SHOPIFY_STORE_DOMAIN` | Optional | Shop used by the seeds and the public `/demo` pages (defaults to the bundled demo store) |
| `HOST` | Real installs | Public URL of the app, used for OAuth and billing return URLs |
| `DATABASE_URL`, `SECRET_KEY_BASE` | Production | Postgres connection and Rails secret. The app does not boot without them |
| `ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY`, `ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY`, `ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT` | Production | Encrypt Shopify access tokens at rest |
| `REDIS_URL` | Production | Sidekiq queues, and the cache store when set (Solid Cache otherwise) |
| `SHOPIFY_BILLING_TEST` | Production | Only the literal `true` creates test charges. Unset or any other value creates real charges |
| `SENTRY_DSN` | Optional | Error tracking; dormant when unset |
| `VSP_DISABLE_RUST` | Optional | Set to `1` to force the 100%-parity pure-Ruby fallback instead of the native Rust `Fiddle` library |
| `VSP_RUST_LIB_PATH` | Optional | Override path to compiled `libfitment_fast.{so,dylib,dll}` shared library |

To install on a real store, see the [setup guide](docs/SETUP.md) and [merchant installation](docs/MERCHANT_INSTALL.md). This is a custom (unlisted) app, so it installs through a Shopify Partners distribution link.

## Usage

App Proxy API (called by the theme extension through `/apps/vehicle-selector/*`, HMAC-signed by Shopify):

| Endpoint | Purpose |
|---|---|
| `GET years`, `makes`, `models`, `trims`, `engines` | Cascading dropdown values |
| `GET search` | Products matching a selected vehicle |
| `GET check_fitment` | Fit / no-fit / universal for one product + vehicle |
| `GET product_fitments`, `GET garage` | Fitment list for a product; garage data |

Full reference: [docs/API.md](docs/API.md).

## Architecture

<a href="https://muhib-karim.github.io/vehicle-selector-pro/architecture.html"><img src="docs/assets/architecture-overview.png" alt="Architecture: theme extension calls the Shopify App Proxy, HMAC-verified AppProxy controllers query FitmentSearchService (Rails.cache, fitment database); merchants use admin controllers that write fitments and enqueue Sidekiq jobs, which push metafields to the Shopify GraphQL Admin API; Shopify webhooks hit HMAC-verified webhook controllers that enqueue jobs" width="100%"></a>

Every box in the diagram cites the source lines it came from: open the [interactive version](https://muhib-karim.github.io/vehicle-selector-pro/architecture.html) and select a node to see them. It is generated with Archify from [`docs/architecture.archify.json`](docs/architecture.archify.json).

- **Storefront path:** the theme extension calls `/apps/vehicle-selector/*`. Shopify signs the query, `AppProxy::BaseController` rejects anything whose HMAC does not verify, and `FitmentSearchService` answers from `Rails.cache` (Solid Cache, or Redis when `REDIS_URL` is set) or SQL.
- **Merchant path:** admin controllers write fitments, then enqueue Sidekiq jobs. `MetafieldSyncService` pushes `custom.vehicle_fitment` through `metafieldsSet` in batches of 25.
- **Webhooks:** HMAC-verified, de-duplicated by `WebhookDelivery`, processed asynchronously.

```mermaid
flowchart LR
  shopper([Shopper]) --> ext[Theme app extension]
  ext -->|/apps/vehicle-selector| proxy[Shopify App Proxy]
  proxy -->|signed query| storefront[AppProxy controllers]
  merchant([Merchant]) -->|embedded admin| admin[Admin controllers]
  shopify[Shopify] -->|HMAC-signed webhooks| hooks[Webhooks controllers]
  storefront --> search[FitmentSearchService]
  search --> cache[(Rails.cache)]
  search --> db[(Postgres)]
  admin --> db
  admin --> jobs[Sidekiq]
  hooks --> jobs
  jobs -->|metafieldsSet| shopify
```

**Tenant isolation.** Every merchant-owned table carries `shop_id` and is reached through the shop's associations. The shop is never taken from input a caller controls:

| Entry point | The shop comes from |
|---|---|
| Embedded admin | The verified Shopify session (`Admin::BaseController`) |
| Storefront (App Proxy) | The `shop` parameter inside the query string Shopify signs |
| Webhooks | `X-Shopify-Shop-Domain`, once the body HMAC verifies |
| Public demo | The demo shop only (`DemoShopResolver`); never another shop outside local development |

The `vehicles` table is the exception: it is a catalog shared by all shops.

**Queues** (`config/sidekiq.yml`; a spec fails if a job uses a queue that is not listed):

| Queue | Jobs |
|---|---|
| `webhooks` | Product and uninstall webhooks |
| `sync` | Metafield sync, product backfill |
| `low_priority` | Fitment analytics, webhook-delivery pruning |

Deeper diagrams, the data model, and request lifecycles are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

| Layer | Technology |
|---|---|
| Framework | Ruby on Rails 7.2 (Puma) |
| Database | PostgreSQL (production) / SQLite (development, test) |
| Background jobs | Sidekiq + Redis |
| Shopify | `shopify_app`, `shopify_api`, Theme App Extension (Liquid + JS), App Proxy, GraphQL Admin API |
| Security | HMAC-SHA256 verification, Rack::Attack, ActiveRecord Encryption, CSP headers |
| Deployment | Dockerfile + `fly.toml` (Fly.io) |
| Native accel | Fat-LTO Rust C-ABI `cdylib` ([`rust/fitment-fast`](rust/fitment-fast/Cargo.toml)) via Ruby stdlib `Fiddle` + 100%-parity pure-Ruby fallback |

### Native Rust C-ABI Acceleration (`rust/fitment-fast`)

Heavy multi-tenant indexing, bulk CSV normalization/deduplication, OE cross-reference search, YMM hierarchy tree generation, and constant-time Shopify HMAC verification can be accelerated by the optional fat-LTO Rust C-ABI library [`rust/fitment-fast`](rust/fitment-fast/Cargo.toml) (C header: [`include/fitment_fast.h`](rust/fitment-fast/include/fitment_fast.h)), loaded directly via Ruby stdlib `Fiddle` with **zero extra gem dependencies**.

When the shared library is not built or `VSP_DISABLE_RUST=1` is set, [`FitmentFast`](app/services/fitment_fast.rb) falls back transparently to a 100%-parity pure-Ruby implementation.

```bash
# Build native fat-LTO cdylib (gitignored under rust/fitment-fast/target/release/)
cargo build --release --manifest-path rust/fitment-fast/Cargo.toml

# Verify Rust tests, clippy, and dual-mode Ruby parity suite (zero Rails/Bundler deps)
cargo test --release --manifest-path rust/fitment-fast/Cargo.toml
cargo clippy --all-targets --manifest-path rust/fitment-fast/Cargo.toml -- -D warnings
ruby spec/standalone/fitment_fast_parity_test.rb
VSP_DISABLE_RUST=1 ruby spec/standalone/fitment_fast_parity_test.rb

# Run reproducible benchmark with strict parity assertions
ruby benchmarks/bench_rust_accel.rb
```

Measured on Linux x86_64 (`rustc 1.100.1`, `opt-level = 3, lto = "fat", codegen-units = 1`, Ruby 3.2.3, 8 vCPUs):

| Benchmark | Pure Ruby | Rust FFI (`Fiddle`) | Speedup | Parity |
|---|---:|---:|---:|:---:|
| Fitment Index Build (30k rows, 10 shops) | 1705.88 ms | 226.26 ms | **7.54x** | PASS |
| Fitment Search Batch (600 queries) | 94.10 ms | 72.26 ms | **1.30x** | PASS |
| Global YMM Hierarchy Tree (30k index) | 330.21 ms | 19.28 ms | **17.12x** | PASS |
| Bulk CSV Normalize + Dedup (12k rows) | 1631.12 ms | 188.47 ms | **8.65x** | PASS |
| OE Part-Number Batch Search (25k x 200) | 1242.47 ms | 148.50 ms | **8.37x** | PASS |
| Shopify App Proxy HMAC Batch (3k reqs) | 439.22 ms | 48.57 ms | **9.04x** | PASS |

## Testing

The suite is RSpec (models, services, jobs, requests, config) plus Minitest App Proxy integration tests; `ruby spec/test_runner.rb` prints the current counts. `spec/config/toolchain_consistency_spec.rb` fails if the Gemfile, lockfile, Dockerfile or CI drift from `.ruby-version`.

```bash
bundle exec rails db:prepare RAILS_ENV=test
ruby spec/test_runner.rb          # RSpec + App Proxy integration; writes coverage/ (SimpleCov)
bundle exec rails zeitwerk:check  # eager-load check
bundle exec rubocop               # lint
bundle audit check --update       # dependency advisories (gem install bundler-audit)
brakeman                          # static security scan (gem install brakeman)
```

Checks that need no Ruby:

```bash
python3 scripts/check_links.py    # README/docs links; fails on missing local files/anchors
node --check extensions/vehicle-selector-pro-extension/assets/vehicle-selector.js
node scripts/check_vehicle_selector.js   # widget escapes its output and initialises once
gitleaks git .                    # secret scan over full history
```

CI ([`ci.yml`](.github/workflows/ci.yml)) runs on pushes to `main`, `upgrade/**` and `release/**`, on every pull request, and on demand:

| Job | What it checks |
|---|---|
| Tests (unit + integration) | Full suite on Ruby 3.4.11 and zeitwerk; uploads the `coverage-report` artifact (line + branch, kept 7 days) |
| RuboCop | Lint, Ruby 3.4 target |
| Dependency audit | bundler-audit and Brakeman; accepted risks are listed with reasons in [`.bundler-audit.yml`](.bundler-audit.yml) and [`config/brakeman.ignore`](config/brakeman.ignore) |
| Secret scan | gitleaks over full history; pinned historical false positives in [`.gitleaksignore`](.gitleaksignore) |
| Docker image build | The image Fly deploys builds from the Dockerfile |
| Docs + storefront JS | Link check, banner SVG, theme-extension JS syntax and behaviour check |

All six jobs are required on `main`, and every action is pinned to a commit SHA. Tests use dummy Shopify credentials, so no secrets are needed. Dependabot ([`dependabot.yml`](.github/dependabot.yml)) opens weekly patch and minor groups for gems plus GitHub Actions updates, resolving gems against `.ruby-version`; major upgrades are planned work and are not opened automatically.

## Project structure

```
app/
  controllers/   admin/, app_proxy/, webhooks/, demo + health controllers
  models/        Shop, Vehicle, VehicleProductFitment, OeNumber, FitmentAnalytic, ...
  services/      fitment search, hierarchy, bulk importer, Shopify GraphQL/billing/metafield sync
  jobs/          metafield sync, webhook processing, analytics rollups
extensions/vehicle-selector-pro-extension/   Shopify Theme App Extension (Liquid + JS + CSS)
config/          Rails config, routes, initializers
db/              schema, migrations, seeds (demo catalog), sample CSVs
spec/            RSpec suites + App Proxy integration test + test_runner.rb
docs/            setup, deployment, operations, API, architecture, privacy
demo/, report/   screenshots, walkthrough videos, project report (published via Pages)
rust/fitment-fast/   optional fat-LTO Rust C-ABI cdylib + C header (include/fitment_fast.h)
benchmarks/      reproducible Rust FFI vs pure-Ruby parity benchmark (bench_rust_accel.rb)
scripts/         link checker, report/demo generation helpers
```

See [PROJECT-STRUCTURE.md](PROJECT-STRUCTURE.md) for the full tree.

## Roadmap and limitations

- **Billing in production.** The Billing API flow is implemented and tested in test mode. In production, charges are real unless `SHOPIFY_BILLING_TEST=true`; going live also needs a production Partner app and App Store review.
- **Not listed on the Shopify App Store.** It installs as a custom app.
- **Embedded admin sessions.** The admin layout does not load App Bridge yet, so after the first page the session relies on a cookie inside the Shopify admin iframe. Browsers that block third-party cookies send the merchant back to login. Session-token auth is needed before an App Store submission.
- **Collection filtering on a real theme.** "Find Parts" redirects to a collection with a filter on the JSON fitment metafield, which Shopify's collection filters cannot read. Vehicle-filtered results are rendered by the app on the `/demo` storefront; a real theme needs a results block or a list-type metafield.
- **Shared vehicle catalog.** A CSV import can add rows to the `vehicles` table, which every shop sees in its vehicle library.
- **Billing changes made in Shopify.** A cancelled or changed subscription is picked up when the merchant next opens the billing page; there is no `app_subscriptions/update` webhook yet.
- **Planned:** supersession chains on top of the OE-number cross-reference, per-model/per-product analytics rollups, and white-label theming with translations.

- **Rails 8.0.5.2+ upgrade required.** Rails 7.2 left security support on 2026-08-09. Eighteen advisories published on 2026-11-09 against Rails 7.2.3.2 are fixed only in 8.0.5.2 and 8.1.4.1; there is no 7.2 patch. None is reachable in this app today, and [`.bundler-audit.yml`](.bundler-audit.yml) gives the reason for each. Those reasons hold only while the app does not load Active Storage, Action Mailbox, Action Text or Action Cable, keeps sessions in the cookie store, and avoids the affected helpers; `spec/config/framework_surface_spec.rb` fails if that changes. This is accepted risk with a deadline, not a fix.


## Documentation

[Setup](docs/SETUP.md) · [Merchant install](docs/MERCHANT_INSTALL.md) · [Deployment](docs/DEPLOYMENT.md) · [Operations](docs/OPERATIONS.md) · [API](docs/API.md) · [Architecture](docs/ARCHITECTURE.md) · [Privacy](docs/PRIVACY.md) · [App Store submission](docs/APP_STORE_SUBMISSION.md) · [Requirements verification](REQUIREMENTS-VERIFICATION.md)

## Support

<p align="center">
  If <strong>Vehicle Selector Pro</strong> saves you time, consider supporting ongoing development:
</p>
<p align="center">
  <a href="https://buymeacoffee.com/muhib.karim" target="_blank" rel="noopener noreferrer">
    <img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me a Coffee" height="48">
  </a>
</p>

<p align="center"><a href="https://github.com/muhib-karim/vehicle-selector-pro/issues">Open an issue</a></p>


## License

[MIT](LICENSE)
