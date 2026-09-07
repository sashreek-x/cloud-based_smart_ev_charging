@IsTest
private class StationRecommendationServiceTest {
    // Roughly 0.009 degrees of latitude is one kilometre, which makes the fixtures
    // easy to reason about against the search radius.
    private static final Decimal ONE_KM_IN_DEGREES = 0.009;

    /**
     * Three stations that isolate one signal each:
     *  - Near Hub:  right on top of the driver, fully free, no queue.
     *  - Busy Hub:  same location, almost full, long queue.
     *  - Far Hub:   fully free and no queue, but ten kilometres away.
     */
    @TestSetup
    static void makeData() {
        Charging_Station__c near = EvTestDataFactory.insertStation(
            'Near Hub',
            'STN-NEAR',
            EvTestDataFactory.CAMPUS_LATITUDE,
            EvTestDataFactory.CAMPUS_LONGITUDE
        );
        EvTestDataFactory.insertSlots(near.Id, 4);

        Charging_Station__c busy = EvTestDataFactory.insertStation(
            'Busy Hub',
            'STN-BUSY',
            EvTestDataFactory.CAMPUS_LATITUDE,
            EvTestDataFactory.CAMPUS_LONGITUDE
        );
        List<Charging_Slot__c> busySlots = EvTestDataFactory.insertSlots(busy.Id, 4);
        for (Integer i = 0; i < 3; i++) {
            busySlots[i].Status__c = 'Occupied';
        }
        update busySlots;
        busy.Average_Wait_Minutes__c = 45;
        update busy;

        Charging_Station__c far = EvTestDataFactory.insertStation(
            'Far Hub',
            'STN-FAR',
            EvTestDataFactory.CAMPUS_LATITUDE + (ONE_KM_IN_DEGREES * 10),
            EvTestDataFactory.CAMPUS_LONGITUDE
        );
        EvTestDataFactory.insertSlots(far.Id, 4);
    }

    @IsTest
    static void ranksTheNearFreeStationFirst() {
        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                25,
                10
            );
        Test.stopTest();

        Assert.areEqual(3, ranked.size(), 'All three stations are active with a free slot.');
        Assert.areEqual('Near Hub', ranked[0].stationName, 'The close, empty, queue-free station should win.');
        Assert.isTrue(ranked[0].score > ranked[1].score, 'Scores should be strictly ordered.');
    }

    @IsTest
    static void penalisesAStationWithAQueueAndFewFreeSlots() {
        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                25,
                10
            );
        Test.stopTest();

        Map<String, StationRecommendationService.StationRecommendation> byName =
            new Map<String, StationRecommendationService.StationRecommendation>();
        for (StationRecommendationService.StationRecommendation rec : ranked) {
            byName.put(rec.stationName, rec);
        }

        Assert.isTrue(
            byName.get('Near Hub').score > byName.get('Busy Hub').score,
            'Two stations at the same spot should be separated by availability and wait time.'
        );
        Assert.areEqual(1, byName.get('Busy Hub').availableSlots, 'Only one slot is left free at the busy hub.');
        Assert.areEqual(4, byName.get('Busy Hub').totalSlots, 'The roll-up should count every slot.');
        Assert.areEqual(45, byName.get('Busy Hub').averageWaitMinutes.intValue(), 'The queue length should be reported back.');
    }

    @IsTest
    static void reportsDistanceAndDropsStationsOutsideTheRadius() {
        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                5,
                10
            );
        Test.stopTest();

        for (StationRecommendationService.StationRecommendation rec : ranked) {
            Assert.areNotEqual('Far Hub', rec.stationName, 'A station 10 km out is outside a 5 km radius.');
            Assert.isTrue(rec.distanceKm <= 5, 'Every result must sit inside the requested radius.');
        }
        Assert.areEqual(2, ranked.size(), 'Only the two co-located stations are within 5 km.');
    }

    @IsTest
    static void honoursTheResultLimit() {
        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                25,
                1
            );
        Test.stopTest();

        Assert.areEqual(1, ranked.size(), 'The caller asked for a single suggestion.');
        Assert.areEqual('Near Hub', ranked[0].stationName, 'The single suggestion should be the best one.');
    }

    @IsTest
    static void appliesDefaultsForMissingRadiusAndLimit() {
        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                null,
                null
            );
        Test.stopTest();

        Assert.areEqual(3, ranked.size(), 'The default 25 km radius covers all three fixtures.');
    }

    @IsTest
    static void skipsStationsWithNoFreeSlots() {
        List<Charging_Slot__c> nearSlots = [
            SELECT Id, Status__c
            FROM Charging_Slot__c
            WHERE Charging_Station__r.Station_Code__c = 'STN-NEAR'
        ];
        for (Charging_Slot__c slot : nearSlots) {
            slot.Status__c = 'Occupied';
        }
        update nearSlots;

        Test.startTest();
        List<StationRecommendationService.StationRecommendation> ranked =
            StationRecommendationService.recommendStations(
                EvTestDataFactory.CAMPUS_LATITUDE,
                EvTestDataFactory.CAMPUS_LONGITUDE,
                25,
                10
            );
        Test.stopTest();

        for (StationRecommendationService.StationRecommendation rec : ranked) {
            Assert.areNotEqual('Near Hub', rec.stationName, 'A fully occupied station is not worth suggesting.');
        }
    }

    @IsTest
    static void requiresDriverCoordinates() {
        Boolean threw = false;
        Test.startTest();
        try {
            StationRecommendationService.recommendStations(null, EvTestDataFactory.CAMPUS_LONGITUDE, 25, 5);
        } catch (StationRecommendationService.RecommendationException e) {
            threw = true;
            Assert.isTrue(e.getMessage().contains('latitude'), 'The error should name the missing input.');
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Ranking without a driver position must be rejected.');
    }

    @IsTest
    static void exposesTheRankedListToFlow() {
        RecommendStationsAction.Request request = new RecommendStationsAction.Request();
        request.latitude = EvTestDataFactory.CAMPUS_LATITUDE;
        request.longitude = EvTestDataFactory.CAMPUS_LONGITUDE;
        request.maxDistanceKm = 25;
        request.maxResults = 3;

        Test.startTest();
        List<RecommendStationsAction.Result> results = RecommendStationsAction.recommend(
            new List<RecommendStationsAction.Request>{ request }
        );
        Test.stopTest();

        Assert.areEqual(1, results.size(), 'One request should produce one result.');
        Assert.areEqual(3, results[0].stations.size(), 'The flow should receive the ranked station records.');
        Assert.areEqual('Near Hub', results[0].stations[0].Name, 'Ranked order must survive the re-query.');
        Assert.isTrue(
            results[0].bestStationSummary.contains('Near Hub'),
            'The summary should describe the winning station.'
        );
    }

    @IsTest
    static void tellsFlowWhenNothingIsWithinRange() {
        RecommendStationsAction.Request request = new RecommendStationsAction.Request();
        request.latitude = 0;
        request.longitude = 0;
        request.maxDistanceKm = 1;
        request.maxResults = 3;

        Test.startTest();
        List<RecommendStationsAction.Result> results = RecommendStationsAction.recommend(
            new List<RecommendStationsAction.Request>{ request }
        );
        Test.stopTest();

        Assert.isTrue(results[0].stations.isEmpty(), 'Nothing sits within 1 km of the null island.');
        Assert.isTrue(
            results[0].bestStationSummary.contains('No active station'),
            'The flow needs a readable empty-state message.'
        );
    }
}
