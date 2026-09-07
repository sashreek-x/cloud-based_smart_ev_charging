@IsTest
private class SlotBookingServiceTest {
    @TestSetup
    static void makeData() {
        Charging_Station__c station = EvTestDataFactory.insertStation(
            'Service Hub',
            'STN-SVC',
            EvTestDataFactory.CAMPUS_LATITUDE,
            EvTestDataFactory.CAMPUS_LONGITUDE
        );

        List<Charging_Slot__c> slots = new List<Charging_Slot__c>();
        Charging_Slot__c ccs = EvTestDataFactory.buildSlot(station.Id, 'A1');
        Charging_Slot__c ac = EvTestDataFactory.buildSlot(station.Id, 'A2');
        ac.Charger_Type__c = 'AC Type 2';
        Charging_Slot__c broken = EvTestDataFactory.buildSlot(station.Id, 'A3');
        broken.Status__c = 'Under Maintenance';
        slots.add(ccs);
        slots.add(ac);
        slots.add(broken);
        insert slots;
    }

    private static Id stationId() {
        return [SELECT Id FROM Charging_Station__c WHERE Station_Code__c = 'STN-SVC' LIMIT 1].Id;
    }

    private static Charging_Slot__c slotByCode(String code) {
        return [SELECT Id, Slot_Code__c, Charger_Type__c FROM Charging_Slot__c WHERE Slot_Code__c = :code LIMIT 1];
    }

    @IsTest
    static void excludesSlotsThatAreOutOfService() {
        Datetime start = EvTestDataFactory.futureStart(2);

        Test.startTest();
        List<Charging_Slot__c> free = SlotBookingService.getAvailableSlots(stationId(), null, start, start.addMinutes(60));
        Test.stopTest();

        Assert.areEqual(2, free.size(), 'The slot under maintenance should not be offered.');
        for (Charging_Slot__c slot : free) {
            Assert.areNotEqual('A3', slot.Slot_Code__c, 'A3 is under maintenance.');
        }
    }

    @IsTest
    static void filtersByChargerType() {
        Datetime start = EvTestDataFactory.futureStart(2);

        Test.startTest();
        List<Charging_Slot__c> free = SlotBookingService.getAvailableSlots(
            stationId(),
            'AC Type 2',
            start,
            start.addMinutes(60)
        );
        Test.stopTest();

        Assert.areEqual(1, free.size(), 'Only one slot carries an AC Type 2 connector.');
        Assert.areEqual('A2', free[0].Slot_Code__c, 'A2 is the AC Type 2 slot.');
    }

    @IsTest
    static void hidesSlotsAlreadyReservedForTheWindow() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c taken = slotByCode('A1');
        insert EvTestDataFactory.buildBooking(taken.Id, start, start.addMinutes(60));

        Test.startTest();
        List<Charging_Slot__c> free = SlotBookingService.getAvailableSlots(
            stationId(),
            null,
            start.addMinutes(30),
            start.addMinutes(90)
        );
        Test.stopTest();

        Assert.areEqual(1, free.size(), 'A1 is held for an overlapping window.');
        Assert.areEqual('A2', free[0].Slot_Code__c, 'Only the untouched slot should remain.');
    }

    @IsTest
    static void offersASlotAgainOnceTheEarlierBookingHasEnded() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c taken = slotByCode('A1');
        insert EvTestDataFactory.buildBooking(taken.Id, start, start.addMinutes(60));

        Test.startTest();
        List<Charging_Slot__c> free = SlotBookingService.getAvailableSlots(
            stationId(),
            null,
            start.addMinutes(60),
            start.addMinutes(120)
        );
        Test.stopTest();

        Assert.areEqual(2, free.size(), 'A later window should see both in-service slots as free.');
    }

    @IsTest
    static void rejectsAnInvertedSearchWindow() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Boolean threw = false;

        Test.startTest();
        try {
            SlotBookingService.getAvailableSlots(stationId(), null, start, start.addMinutes(-30));
        } catch (SlotBookingService.BookingException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'An end time before the start time must be rejected.');
    }

    @IsTest
    static void createsABookingWithCalculatedTotals() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c slot = slotByCode('A1');

        Test.startTest();
        Booking__c booking = SlotBookingService.createBooking(slot.Id, start, start.addMinutes(60), 'TN23AB1234');
        Test.stopTest();

        Assert.areEqual('Reserved', booking.Status__c, 'A new booking starts as Reserved.');
        // Compared as integers so a difference in decimal scale does not fail the assertion.
        Assert.areEqual(60, booking.Duration_Minutes__c.intValue(), 'The duration formula should read 60 minutes.');
        // 50 kW for one hour at 18 per kWh.
        Assert.areEqual(50, booking.Estimated_Energy_kWh__c.intValue(), 'One hour at 50 kW is 50 kWh.');
        Assert.areEqual(900, booking.Estimated_Cost__c.intValue(), '50 kWh at 18 per kWh is 900.');
        Assert.areEqual('Service Hub', booking.Station_Name__c, 'The station name should be carried across.');
    }

    @IsTest
    static void requiresAVehicleNumberToBook() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c slot = slotByCode('A1');
        Boolean threw = false;

        Test.startTest();
        try {
            SlotBookingService.createBooking(slot.Id, start, start.addMinutes(60), '   ');
        } catch (SlotBookingService.BookingException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Station staff cannot match a car without a plate.');
    }

    @IsTest
    static void surfacesTheOverlapErrorFromTheTrigger() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c slot = slotByCode('A1');
        insert EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        Boolean threw = false;

        Test.startTest();
        try {
            SlotBookingService.createBooking(slot.Id, start.addMinutes(15), start.addMinutes(75), 'TN23CD5678');
        } catch (Exception e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'A double booking made through the service must fail loudly.');
        Assert.areEqual(1, [SELECT COUNT() FROM Booking__c], 'The conflicting booking must not be saved.');
    }

    @IsTest
    static void cancellingReleasesTheSlot() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c slot = slotByCode('A1');
        Booking__c booking = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        insert booking;

        Test.startTest();
        SlotBookingService.cancelBooking(booking.Id);
        List<Charging_Slot__c> free = SlotBookingService.getAvailableSlots(stationId(), null, start, start.addMinutes(60));
        Test.stopTest();

        Assert.areEqual(
            'Cancelled',
            [SELECT Status__c FROM Booking__c WHERE Id = :booking.Id].Status__c,
            'The booking should be cancelled.'
        );
        Assert.areEqual(2, free.size(), 'The released slot should be bookable again.');
    }

    @IsTest
    static void refusesToCancelABookingThatIsAlreadyClosed() {
        Datetime start = EvTestDataFactory.futureStart(2);
        Charging_Slot__c slot = slotByCode('A1');
        Booking__c booking = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        insert booking;
        booking.Status__c = 'Cancelled';
        update booking;

        Boolean threw = false;
        Test.startTest();
        try {
            SlotBookingService.cancelBooking(booking.Id);
        } catch (SlotBookingService.BookingException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'Cancelling twice should be rejected.');
    }

    @IsTest
    static void rejectsAnUnknownBookingId() {
        Boolean threw = false;
        Test.startTest();
        try {
            SlotBookingService.cancelBooking(null);
        } catch (SlotBookingService.BookingException e) {
            threw = true;
        }
        Test.stopTest();

        Assert.isTrue(threw, 'A missing booking id must be rejected.');
    }

    @IsTest
    static void exposesSlotSearchToFlow() {
        Datetime start = EvTestDataFactory.futureStart(2);
        FindAvailableSlotsAction.Request request = new FindAvailableSlotsAction.Request();
        request.stationId = stationId();
        request.startTime = start;
        request.endTime = start.addMinutes(60);
        request.chargerType = 'CCS2';

        Test.startTest();
        List<FindAvailableSlotsAction.Result> results = FindAvailableSlotsAction.findSlots(
            new List<FindAvailableSlotsAction.Request>{ request }
        );
        Test.stopTest();

        Assert.areEqual(1, results[0].slotCount, 'One CCS2 slot is free at this station.');
        Assert.isTrue(results[0].hasAvailability, 'The flow needs a simple boolean to branch on.');
    }
}
