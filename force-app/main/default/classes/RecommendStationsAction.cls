/**
 * Flow entry point for the recommendation engine, so the booking Screen Flow can
 * suggest a station without any of the ranking logic leaking into the flow.
 */
public with sharing class RecommendStationsAction {
    public class Request {
        @InvocableVariable(label='Driver Latitude' required=true)
        public Decimal latitude;

        @InvocableVariable(label='Driver Longitude' required=true)
        public Decimal longitude;

        @InvocableVariable(label='Search Radius (km)')
        public Decimal maxDistanceKm;

        @InvocableVariable(label='Maximum Results')
        public Integer maxResults;
    }

    public class Result {
        @InvocableVariable(label='Recommended Stations')
        public List<Charging_Station__c> stations;

        @InvocableVariable(label='Best Station Id')
        public String bestStationId;

        @InvocableVariable(label='Best Station Summary')
        public String bestStationSummary;
    }

    @InvocableMethod(
        label='Recommend Charging Stations'
        description='Ranks nearby active stations by distance, availability and average wait time.'
        category='EV Charging'
    )
    public static List<Result> recommend(List<Request> requests) {
        List<Result> results = new List<Result>();

        for (Request request : requests) {
            List<StationRecommendationService.StationRecommendation> ranked =
                StationRecommendationService.recommendStations(
                    request.latitude,
                    request.longitude,
                    request.maxDistanceKm,
                    request.maxResults
                );

            Result result = new Result();
            result.stations = new List<Charging_Station__c>();

            if (!ranked.isEmpty()) {
                Set<Id> stationIds = new Set<Id>();
                for (StationRecommendationService.StationRecommendation rec : ranked) {
                    stationIds.add(rec.stationId);
                }

                // Re-read as records so the flow can bind them to a data table, then
                // restore the ranked order the query does not preserve.
                Map<Id, Charging_Station__c> byId = new Map<Id, Charging_Station__c>(
                    [
                        SELECT Id, Name, Station_Code__c, Address__c, City__c, Available_Slots__c, Total_Slots__c, Average_Wait_Minutes__c
                        FROM Charging_Station__c
                        WHERE Id IN :stationIds
                    ]
                );
                for (StationRecommendationService.StationRecommendation rec : ranked) {
                    if (byId.containsKey(rec.stationId)) {
                        result.stations.add(byId.get(rec.stationId));
                    }
                }

                StationRecommendationService.StationRecommendation best = ranked[0];
                result.bestStationId = best.stationId;
                result.bestStationSummary = String.format(
                    '{0} - {1} km away, {2} of {3} slots free, about {4} min wait (score {5}).',
                    new List<String>{
                        best.stationName,
                        String.valueOf(best.distanceKm),
                        String.valueOf(best.availableSlots),
                        String.valueOf(best.totalSlots),
                        String.valueOf(best.averageWaitMinutes),
                        String.valueOf(best.score)
                    }
                );
            } else {
                result.bestStationSummary = 'No active station with a free slot was found within the search radius.';
            }

            results.add(result);
        }

        return results;
    }
}
