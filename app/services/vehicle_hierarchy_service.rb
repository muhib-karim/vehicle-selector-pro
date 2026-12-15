class VehicleHierarchyService
  GLOBAL_CACHE_KEY = "vsp/global_ymm_tree".freeze

  def self.invalidate_global_cache
    Rails.cache.delete(GLOBAL_CACHE_KEY)
  end

  def self.full_tree
    Rails.cache.fetch(GLOBAL_CACHE_KEY, expires_in: 24.hours) do
      build_full_tree
    end
  end

  def self.build_full_tree
    rows = Vehicle.active.pluck(:year, :make, :model, :trim, :engine)
    FitmentFast.build_ymm_tree(rows)
  end
end
