module AppProxy
  class GarageController < BaseController
    MAX_GARAGE_VEHICLES = 50

    # GET /apps/vehicle-selector/garage?vehicle_ids=1,2,3
    def index
      vehicle_ids = params[:vehicle_ids].to_s.split(",")
                                         .map(&:strip)
                                         .select { |id| id.match?(/\A\d+\z/) }
                                         .map(&:to_i)
                                         .uniq
                                         .first(MAX_GARAGE_VEHICLES)

      return render json: { success: true, vehicles: [] } if vehicle_ids.empty?

      vehicles = Vehicle.active.where(id: vehicle_ids).map(&:to_h)

      render json: {
        success: true,
        vehicles: vehicles
      }
    end
  end
end
