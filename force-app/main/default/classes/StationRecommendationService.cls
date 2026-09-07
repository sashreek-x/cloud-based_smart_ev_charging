/**
 * Smart station recommendation.
 *
 * Ranks active stations for a driver by blending the three signals the project
 * brief calls out: how far the station is, how much of it is free, and how long
 * people are currently waiting there.
 *
 * Distance is computed in Apex from the station's geolocation rather than with
 * SOQL DISTANCE(). At the scale this system runs on the station list is small,
 * and doing the maths here keeps the ranking deterministic and unit testable
 * instead of depending on org-side geocoding.
 */
public with sharing class StationRecommendationService {
    // Weights sum to 1. Distance dominates because a driver's first constraint is
    // range; availability outranks wait time because a free slot beats a short queue.
    @TestVisible
    private static final Decimal WEIGHT_DISTANCE = 0.50;
    @TestVisible
    private static final Decimal WEIGHT_AVAILABILITY = 0.30;
    @TestVisible
    private static final Decimal WEIGHT_WAIT = 0.20;

    /** Waits at or beyond this many minutes score zero on the wait component. */
    @TestVisible
    private static final Decimal WAIT_SATURATION_MINUTES = 60;

    private static final Integer CANDIDATE_QUERY_LIMIT = 500;

    public class RecommendationException extends Exception {
    }

    /**
     * One ranked station, shaped for Lightning and Flow consumption.
     */
    public class StationRecommendation implements Comparable {
        @AuraEnabled
        public Id stationId { get; set; }
        @AuraEnabled
        public String stationName { get; set; }
        @AuraEnabled
        public String stationCode { get; set; }
        @AuraEnabled
        public String address { get; set; }
        @AuraEnabled
        public String city { get; set; }
        @AuraEnabled
        public Decimal distanceKm { get; set; }
        @AuraEnabled
        public Integer availableSlots { get; set; }
        @AuraEnabled
        public Integer totalSlots { get; set; }
        @AuraEnabled
        public Decimal averageWaitMinutes { get; set; }
        @AuraEnabled
        public Decimal score { get; set; }

        public Integer compareTo(Object other) {
            StationRecommendation that = (StationRecommendation) other;
            if (this.score == that.score) {
                // Stable tiebreak: the nearer station wins.
                return this.distanceKm < that.distanceKm ? -1 : (this.distanceKm > that.distanceKm ? 1 : 0);
            }
            return this.score > that.score ? -1 : 1;
        }
    }

    /**
     * @param latitude Driver latitude in decimal degrees.
     * @param longitude Driver longitude in decimal degrees.
     * @param maxDistanceKm Stations beyond this radius are dropped.
     * @param maxResults How many ranked stations to return.
     */
    @AuraEnabled(cacheable=true)
    public static List<StationRecommendation> recommendStations(
        Decimal latitude,
        Decimal longitude,
        Decimal maxDistanceKm,
        Integer maxResults
    ) {
        if (latitude == null || longitude == null) {
            throw new RecommendationException('A driver latitude and longitude are required to rank stations.');
        }
        Decimal radiusKm = (maxDistanceKm == null || maxDistanceKm <= 0) ? 25 : maxDistanceKm;
        Integer resultLimit = (maxResults == null || maxResults <= 0) ? 5 : maxResults;

        Location driver = Location.newInstance(latitude.doubleValue(), longitude.doubleValue());

        List<StationRecommendation> ranked = new List<StationRecommendation>();
        for (Charging_Station__c station : queryCandidateStations()) {
            if (station.Location__Latitude__s == null || station.Location__Longitude__s == null) {
                continue;
            }
            Decimal distanceKm = distanceInKm(driver, station);
            if (distanceKm > radiusKm) {
                continue;
            }
            ranked.add(buildRecommendation(station, distanceKm, radiusKm));
        }

        ranked.sort();
        if (ranked.size() > resultLimit) {
            List<StationRecommendation> trimmed = new List<StationRecommendation>();
            for (Integer i = 0; i < resultLimit; i++) {
                trimmed.add(ranked[i]);
            }
            return trimmed;
        }
        return ranked;
    }

    private static List<Charging_Station__c> queryCandidateStations() {
        return [
            SELECT
                Id,
                Name,
                Station_Code__c,
                Address__c,
                City__c,
                Average_Wait_Minutes__c,
                Available_Slots__c,
                Total_Slots__c,
                Location__Latitude__s,
                Location__Longitude__s
            FROM Charging_Station__c
            WHERE Status__c = 'Active' AND Available_Slots__c > 0
            WITH USER_MODE
            LIMIT :CANDIDATE_QUERY_LIMIT
        ];
    }

    private static StationRecommendation buildRecommendation(
        Charging_Station__c station,
        Decimal distanceKm,
        Decimal radiusKm
    ) {
        Integer available = station.Available_Slots__c == null ? 0 : station.Available_Slots__c.intValue();
        Integer total = station.Total_Slots__c == null ? 0 : station.Total_Slots__c.intValue();
        Decimal waitMinutes = station.Average_Wait_Minutes__c == null ? 0 : station.Average_Wait_Minutes__c;

        StationRecommendation rec = new StationRecommendation();
        rec.stationId = station.Id;
        rec.stationName = station.Name;
        rec.stationCode = station.Station_Code__c;
        rec.address = station.Address__c;
        rec.city = station.City__c;
        rec.distanceKm = distanceKm.setScale(2, System.RoundingMode.HALF_UP);
        rec.availableSlots = available;
        rec.totalSlots = total;
        rec.averageWaitMinutes = waitMinutes;
        rec.score = score(distanceKm, radiusKm, available, total, waitMinutes);
        return rec;
    }

    /**
     * Blends the three signals into a 0-100 score. Each component is normalised to
     * 0-1 first so the weights stay meaningful regardless of the units involved.
     */
    @TestVisible
    private static Decimal score(
        Decimal distanceKm,
        Decimal radiusKm,
        Integer availableSlots,
        Integer totalSlots,
        Decimal waitMinutes
    ) {
        Decimal distanceScore = radiusKm <= 0 ? 0 : clampToUnit(1 - (distanceKm / radiusKm));
        Decimal availabilityScore = totalSlots <= 0
            ? 0
            : clampToUnit(Decimal.valueOf(availableSlots) / Decimal.valueOf(totalSlots));
        Decimal waitScore = clampToUnit(1 - (waitMinutes / WAIT_SATURATION_MINUTES));

        Decimal blended = (WEIGHT_DISTANCE * distanceScore)
            + (WEIGHT_AVAILABILITY * availabilityScore)
            + (WEIGHT_WAIT * waitScore);

        return (blended * 100).setScale(2, System.RoundingMode.HALF_UP);
    }

    @TestVisible
    private static Decimal distanceInKm(Location driver, Charging_Station__c station) {
        Location stationLocation = Location.newInstance(
            station.Location__Latitude__s,
            station.Location__Longitude__s
        );
        Double distance = Location.getDistance(driver, stationLocation, 'km');
        return distance == null ? 0 : Decimal.valueOf(distance);
    }

    private static Decimal clampToUnit(Decimal value) {
        if (value == null || value < 0) {
            return 0;
        }
        return value > 1 ? 1 : value;
    }
}
