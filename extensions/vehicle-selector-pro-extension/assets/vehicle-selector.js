/**
 * Vehicle Selector Pro - Storefront Client
 * Pure Vanilla JavaScript ES6+ Theme App Extension Controller
 */

(function() {
  'use strict';

  // A page can load this file more than once (two app blocks, or a theme that
  // also includes it by hand). A second run would attach every listener and
  // send every fitment request twice.
  if (window.__vspLoaded) return;
  window.__vspLoaded = true;

  const STORAGE_KEY_ACTIVE = 'vsp_active_vehicle';
  const STORAGE_KEY_GARAGE = 'vsp_customer_garage';
  const MAX_CACHE_ENTRIES = 200;
  // On a real storefront, Shopify's App Proxy signs requests to
  // /apps/vehicle-selector. On the public /demo pages (served directly by the
  // Rails app, no proxy in between), the widget uses the read-only demo API.
  const ON_DEMO_PAGE = window.location.pathname.startsWith('/demo');
  const PROXY_BASE_URL = ON_DEMO_PAGE ? '/demo/api' : '/apps/vehicle-selector';

  class VehicleSelectorClient {
    constructor() {
      this.cache = new Map();
      this.activeVehicle = this.loadActiveVehicle();
      this.garage = this.loadGarage();

      this.initWidgets();
      this.initPdpFitmentBadges();
      this.bindGlobalEvents();
    }

    // --- Storage & Garage Management ---

    loadActiveVehicle() {
      try {
        const item = localStorage.getItem(STORAGE_KEY_ACTIVE);
        const parsed = item ? JSON.parse(item) : null;
        return isValidVehicle(parsed) ? parsed : null;
      } catch (e) {
        return null;
      }
    }

    saveActiveVehicle(vehicle) {
      this.activeVehicle = vehicle;
      try {
        if (vehicle) {
          localStorage.setItem(STORAGE_KEY_ACTIVE, JSON.stringify(vehicle));
          this.addToGarage(vehicle);
        } else {
          localStorage.removeItem(STORAGE_KEY_ACTIVE);
        }
      } catch (e) {
        console.warn('[VSP] LocalStorage write error', e);
      }

      // Dispatch Custom Event for theme/other apps
      window.dispatchEvent(new CustomEvent('vsp:vehicleChanged', { detail: { vehicle } }));
      this.updateAllPdpBadges();
      this.renderAllActiveVehicleBars();
    }

    loadGarage() {
      try {
        const list = localStorage.getItem(STORAGE_KEY_GARAGE);
        const parsed = list ? JSON.parse(list) : [];
        return Array.isArray(parsed) ? parsed.filter(isValidVehicle).slice(0, 5) : [];
      } catch (e) {
        return [];
      }
    }

    addToGarage(vehicle) {
      if (!vehicle) return;
      let list = this.loadGarage();
      // Remove duplicate if already present
      list = list.filter(v => !(v.year === vehicle.year && v.make.toLowerCase() === vehicle.make.toLowerCase() && v.model.toLowerCase() === vehicle.model.toLowerCase()));
      list.unshift(vehicle);
      if (list.length > 5) list = list.slice(0, 5); // max 5
      this.garage = list;
      try {
        localStorage.setItem(STORAGE_KEY_GARAGE, JSON.stringify(list));
      } catch (e) {}
    }

    removeFromGarage(index) {
      this.garage.splice(index, 1);
      try {
        localStorage.setItem(STORAGE_KEY_GARAGE, JSON.stringify(this.garage));
      } catch (e) {}
      this.renderGarageDropdowns();
    }

    // --- Network & Cache Layer ---

    async fetchApi(endpoint, params = {}) {
      // On a live storefront, Shopify's App Proxy injects the HMAC signature.
      // For the local storefront preview (served by the Rails app itself)
      // there is no proxy, so use the development-only verification bypass.
      const host = window.location.hostname;
      if (host === 'localhost' || host === '127.0.0.1') {
        params = Object.assign({ skip_proxy_verify: 'true' }, params);
      }
      const query = new URLSearchParams(params).toString();
      const url = `${PROXY_BASE_URL}/${endpoint}${query ? '?' + query : ''}`;

      if (this.cache.has(url)) {
        return this.cache.get(url);
      }

      try {
        const res = await fetch(url, {
          headers: { 'Accept': 'application/json' }
        });
        if (!res.ok) throw new Error(`HTTP error ${res.status}`);
        const data = await res.json();
        if (data && data.success) {
          if (this.cache.size >= MAX_CACHE_ENTRIES) {
            const oldestKey = this.cache.keys().next().value;
            if (oldestKey !== undefined) this.cache.delete(oldestKey);
          }
          this.cache.set(url, data);
        }
        return data;
      } catch (err) {
        console.error(`[VSP] Failed fetching ${endpoint}:`, err);
        return { success: false, error: err.message };
      }
    }

    // --- Filter Widget Initialization ---

    initWidgets() {
      const widgets = document.querySelectorAll('.vsp-widget-container');
      widgets.forEach(widget => this.setupWidget(widget));
    }

    async setupWidget(widget) {
      const yearSelect = widget.querySelector('.vsp-select-year');
      const makeSelect = widget.querySelector('.vsp-select-make');
      const modelSelect = widget.querySelector('.vsp-select-model');
      const trimSelect = widget.querySelector('.vsp-select-trim');
      const engineSelect = widget.querySelector('.vsp-select-engine');
      const searchBtn = widget.querySelector('.vsp-btn-search');
      const resetBtn = widget.querySelector('.vsp-btn-reset');
      const garageBtn = widget.querySelector('.vsp-garage-btn');
      const garageDropdown = widget.querySelector('.vsp-garage-dropdown');

      // Populate Years
      await this.populateYears(yearSelect);

      // Year Change Listener
      yearSelect.addEventListener('change', async () => {
        const year = yearSelect.value;
        this.resetSelect(makeSelect, 'Select Make');
        this.resetSelect(modelSelect, 'Select Model');
        if (trimSelect) this.resetSelect(trimSelect, 'Select Trim');
        if (engineSelect) this.resetSelect(engineSelect, 'Select Engine');
        if (searchBtn) searchBtn.disabled = true;

        if (!year) return;

        makeSelect.disabled = true;
        const res = await this.fetchApi('makes', { year });
        makeSelect.disabled = false;

        if (res.success && res.makes) {
          makeSelect.innerHTML = optionsHtml('Select Make', res.makes);
        }
      });

      // Make Change Listener
      makeSelect.addEventListener('change', async () => {
        const year = yearSelect.value;
        const make = makeSelect.value;
        this.resetSelect(modelSelect, 'Select Model');
        if (trimSelect) this.resetSelect(trimSelect, 'Select Trim');
        if (engineSelect) this.resetSelect(engineSelect, 'Select Engine');
        if (searchBtn) searchBtn.disabled = true;

        if (!year || !make) return;

        modelSelect.disabled = true;
        const res = await this.fetchApi('models', { year, make });
        modelSelect.disabled = false;

        if (res.success && res.models) {
          modelSelect.innerHTML = optionsHtml('Select Model', res.models);
        }
      });

      // Model Change Listener
      modelSelect.addEventListener('change', async () => {
        const year = yearSelect.value;
        const make = makeSelect.value;
        const model = modelSelect.value;
        if (trimSelect) this.resetSelect(trimSelect, 'Select Trim');
        if (engineSelect) this.resetSelect(engineSelect, 'Select Engine');

        if (!year || !make || !model) {
          if (searchBtn) searchBtn.disabled = true;
          return;
        }

        if (searchBtn) searchBtn.disabled = false;

        if (trimSelect) {
          trimSelect.disabled = true;
          const res = await this.fetchApi('trims', { year, make, model });
          trimSelect.disabled = false;
          if (res.success && res.trims && res.trims.length > 0) {
            trimSelect.innerHTML = optionsHtml('All Trims', res.trims);
          } else {
            trimSelect.innerHTML = `<option value="">Standard</option>`;
          }
        }
      });

      // Trim Change Listener
      if (trimSelect) {
        trimSelect.addEventListener('change', async () => {
          const year = yearSelect.value;
          const make = makeSelect.value;
          const model = modelSelect.value;
          const trim = trimSelect.value;

          if (engineSelect && year && make && model) {
            engineSelect.disabled = true;
            const res = await this.fetchApi('engines', { year, make, model, trim });
            engineSelect.disabled = false;
            if (res.success && res.engines && res.engines.length > 0) {
              engineSelect.innerHTML = optionsHtml('All Engines', res.engines);
            } else {
              engineSelect.innerHTML = `<option value="">Standard Engine</option>`;
            }
          }
        });
      }

      // Search Button Click
      if (searchBtn) {
        searchBtn.addEventListener('click', () => {
          const selected = {
            year: yearSelect.value,
            make: makeSelect.value,
            model: modelSelect.value,
            trim: trimSelect ? trimSelect.value : '',
            engine: engineSelect ? engineSelect.value : '',
            display_name: compactBlank([yearSelect.value, makeSelect.value, modelSelect.value, trimSelect?.value, engineSelect?.value]).join(' ')
          };

          this.saveActiveVehicle(selected);

          // Redirect to collection or search page with filter
          const filterParam = widget.dataset.filterParam || 'filter.v.m.custom.vehicle_fitment';
          const rawHandle = widget.dataset.collectionHandle || 'all';
          const collectionHandle = /^[a-zA-Z0-9_-]+$/.test(rawHandle) ? rawHandle : 'all';
          const token = `${selected.year}|${selected.make.toLowerCase()}|${selected.model.toLowerCase()}`;

          // On the public demo site, results render at /demo/collection
          // (the Shopify /collections/... path only exists inside a theme).
          const basePath = ON_DEMO_PAGE ? '/demo/collection' : `/collections/${encodeURIComponent(collectionHandle)}`;
          const targetUrl = `${basePath}?${encodeURIComponent(filterParam)}=${encodeURIComponent(token)}`;
          window.location.href = targetUrl;
        });
      }

      // Reset Button Click
      if (resetBtn) {
        resetBtn.addEventListener('click', () => {
          this.saveActiveVehicle(null);
          this.resetSelect(yearSelect, 'Select Year');
          this.resetSelect(makeSelect, 'Select Make');
          this.resetSelect(modelSelect, 'Select Model');
          if (trimSelect) this.resetSelect(trimSelect, 'Select Trim');
          if (engineSelect) this.resetSelect(engineSelect, 'Select Engine');
          if (searchBtn) searchBtn.disabled = true;
          // Repopulate years without re-attaching duplicate event listeners
          this.populateYears(yearSelect);
        });
      }

      // Garage Toggle
      if (garageBtn && garageDropdown) {
        garageBtn.addEventListener('click', (e) => {
          e.stopPropagation();
          garageDropdown.classList.toggle('vsp-show');
          this.renderGarageDropdowns();
        });
      }
    }

    async populateYears(yearSelect) {
      if (!yearSelect) return;
      const yearsData = await this.fetchApi('years');
      if (yearsData.success && yearsData.years) {
        yearSelect.innerHTML = optionsHtml('Select Year', yearsData.years);
      }
    }

    resetSelect(selectElement, defaultText) {
      if (!selectElement) return;
      selectElement.innerHTML = `<option value="">${esc(defaultText)}</option>`;
      selectElement.value = '';
    }

    // --- Garage Dropdown Render ---

    renderGarageDropdowns() {
      const dropdowns = document.querySelectorAll('.vsp-garage-dropdown');
      dropdowns.forEach(dropdown => {
        if (!this.garage || this.garage.length === 0) {
          dropdown.innerHTML = `<div style="padding: 12px; text-align: center; color: #888; font-size: 13px;">Your Garage is empty.<br/>Select a vehicle above to save it.</div>`;
          return;
        }

        dropdown.innerHTML = `
          <div style="padding: 6px 12px; font-size: 11px; font-weight: 700; text-transform: uppercase; color: #666; border-bottom: 1px solid #eee;">Saved in Garage</div>
          ${this.garage.map((veh, idx) => `
            <div class="vsp-garage-item ${this.activeVehicle && this.activeVehicle.display_name === veh.display_name ? 'active' : ''}" data-index="${idx}">
              <div>
                <strong>${esc(veh.year)} ${esc(veh.make)} ${esc(veh.model)}</strong>
                ${veh.trim || veh.engine ? `<div style="font-size: 11px; color: #888;">${compactBlank([veh.trim, veh.engine]).map(esc).join(' • ')}</div>` : ''}
              </div>
              <button type="button" class="vsp-garage-remove" data-remove-index="${idx}" aria-label="Remove ${esc(veh.year)} ${esc(veh.make)} ${esc(veh.model)} from garage" style="background: none; border: none; color: #999; cursor: pointer; font-size: 16px;">×</button>
            </div>
          `).join('')}
        `;

        dropdown.querySelectorAll('.vsp-garage-item').forEach(item => {
          item.addEventListener('click', (e) => {
            if (e.target.classList.contains('vsp-garage-remove')) return;
            const index = parseInt(item.dataset.index);
            const veh = this.garage[index];
            if (veh) {
              this.saveActiveVehicle(veh);
              dropdown.classList.remove('vsp-show');
            }
          });
        });

        dropdown.querySelectorAll('.vsp-garage-remove').forEach(btn => {
          btn.addEventListener('click', (e) => {
            e.stopPropagation();
            const index = parseInt(btn.dataset.removeIndex);
            this.removeFromGarage(index);
          });
        });
      });
    }

    renderAllActiveVehicleBars() {
      const bars = document.querySelectorAll('.vsp-active-vehicle-bar');
      bars.forEach(bar => {
        if (this.activeVehicle) {
          bar.style.display = 'flex';
          const nameSpan = bar.querySelector('.vsp-active-vehicle-name');
          if (nameSpan) nameSpan.textContent = this.activeVehicle.display_name;
        } else {
          bar.style.display = 'none';
        }
      });
    }

    // --- Product Detail Page (PDP) Fitment Badge ---

    initPdpFitmentBadges() {
      this.updateAllPdpBadges();
    }

    async updateAllPdpBadges() {
      const badges = document.querySelectorAll('.vsp-pdp-fitment-badge');
      if (badges.length === 0) return;

      for (const badge of badges) {
        const productId = badge.dataset.productId;
        if (!productId) continue;

        if (!this.activeVehicle) {
          badge.className = 'vsp-pdp-fitment-badge vsp-fit-unselected';
          badge.innerHTML = `
            <div class="vsp-badge-icon">🚗</div>
            <div class="vsp-badge-content">
              <div class="vsp-badge-title">Select Your Vehicle to Confirm Fitment</div>
              <div class="vsp-badge-description">Ensure this part matches your year, make, model, and trim before ordering.</div>
            </div>
          `;
          continue;
        }

        // Call fitment check endpoint
        const res = await this.fetchApi('check_fitment', {
          product_id: productId,
          year: this.activeVehicle.year,
          make: this.activeVehicle.make,
          model: this.activeVehicle.model,
          trim: this.activeVehicle.trim,
          engine: this.activeVehicle.engine
        });

        if (res.success && res.data) {
          const fit = res.data;
          if (fit.fitment_type === 'universal') {
            badge.className = 'vsp-pdp-fitment-badge vsp-fit-universal';
            badge.innerHTML = `
              <div class="vsp-badge-icon">🌐</div>
              <div class="vsp-badge-content">
                <div class="vsp-badge-title">Universal Fitment</div>
                <div class="vsp-badge-description">${esc(fit.notes || 'This product is designed to fit all vehicle configurations.')}</div>
              </div>
            `;
          } else if (fit.fits) {
            badge.className = 'vsp-pdp-fitment-badge vsp-fit-exact';
            badge.innerHTML = `
              <div class="vsp-badge-icon">✔</div>
              <div class="vsp-badge-content">
                <div class="vsp-badge-title">Guaranteed Exact Fit for ${esc(this.activeVehicle.display_name)}</div>
                <div class="vsp-badge-description">${esc(fit.notes || '100% Fitment Guarantee. Ready for installation.')}</div>
              </div>
            `;
          } else {
            badge.className = 'vsp-pdp-fitment-badge vsp-fit-none';
            badge.innerHTML = `
              <div class="vsp-badge-icon">✕</div>
              <div class="vsp-badge-content">
                <div class="vsp-badge-title">Does NOT Fit ${esc(this.activeVehicle.display_name)}</div>
                <div class="vsp-badge-description">${esc(fit.notes || 'This product is not compatible with your active vehicle.')}</div>
              </div>
            `;
          }
        }
      }
    }

    bindGlobalEvents() {
      // Close dropdowns on outside click
      document.addEventListener('click', () => {
        document.querySelectorAll('.vsp-garage-dropdown').forEach(d => d.classList.remove('vsp-show'));
      });

      // Cards loaded later (AJAX featured grid / infinite scroll) carry the
      // same badge markup but weren't present at init. Recompute fitment
      // badges whenever a batch of cards lands so they match the active
      // vehicle too.
      window.addEventListener('vsp:refreshFitments', () => this.updateAllPdpBadges());
    }
  }

  // Module-local helper (no Array.prototype patch: a global monkey-patch
  // could collide with the merchant theme or other apps on the storefront).
  function isValidVehicle(v) {
    return Boolean(
      v && typeof v === 'object' &&
      v.year !== undefined && v.year !== null &&
      typeof v.make === 'string' && typeof v.model === 'string'
    );
  }

  function compactBlank(arr) {
    return arr.filter(item => item !== null && item !== undefined && item !== '');
  }

  // Escape text before it is written into innerHTML. Vehicle names and
  // fitment notes come from merchant CSV imports (often supplier files) and
  // garage entries from localStorage, so none of it is trusted markup.
  const HTML_ESCAPES = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' };
  function esc(value) {
    return String(value ?? '').replace(/[&<>"']/g, ch => HTML_ESCAPES[ch]);
  }

  function optionsHtml(placeholder, values) {
    return `<option value="">${placeholder}</option>` +
      values.map(v => `<option value="${esc(v)}">${esc(v)}</option>`).join('');
  }

  // Auto-init on DOMContentLoaded
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', () => new VehicleSelectorClient());
  } else {
    new VehicleSelectorClient();
  }
})();
