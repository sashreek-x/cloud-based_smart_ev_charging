@IsTest
private class BookingTriggerHandlerTest {
    private static Charging_Slot__c slot;

    private static void setup() {
        Charging_Station__c station = EvTestDataFactory.insertStation(
            'Gate 1 Hub',
            'STN-VLR-001',
            EvTestDataFactory.CAMPUS_LATITUDE,
            EvTestDataFactory.CAMPUS_LONGITUDE
        );
        slot = EvTestDataFactory.insertSlots(station.Id, 1)[0];
    }

    @IsTest
    static void allowsNonOverlappingBookingsOnTheSameSlot() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);

        Booking__c first = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        Booking__c second = EvTestDataFactory.buildBooking(slot.Id, start.addMinutes(90), start.addMinutes(150));

        Test.startTest();
        insert new List<Booking__c>{ first, second };
        Test.stopTest();

        Assert.areEqual(2, [SELECT COUNT() FROM Booking__c], 'Both non-overlapping bookings should be saved.');
    }

    @IsTest
    static void treatsBackToBackBookingsAsAHandoverNotAConflict() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);

        insert EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));

        Test.startTest();
        insert EvTestDataFactory.buildBooking(slot.Id, start.addMinutes(60), start.addMinutes(120));
        Test.stopTest();

        Assert.areEqual(2, [SELECT COUNT() FROM Booking__c], 'A booking starting exactly at the previous end is allowed.');
    }

    @IsTest
    static void rejectsABookingThatOverlapsACommittedOne() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);
        insert EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));

        Booking__c clash = EvTestDataFactory.buildBooking(slot.Id, start.addMinutes(30), start.addMinutes(90));

        Test.startTest();
        Database.SaveResult result = Database.insert(clash, false);
        Test.stopTest();

        Assert.isFalse(result.isSuccess(), 'An overlapping booking must be rejected.');
        Assert.isTrue(
            result.getErrors()[0].getMessage().contains('already reserved'),
            'The driver should be told the slot is already reserved. Got: ' + result.getErrors()[0].getMessage()
        );
    }

    @IsTest
    static void rejectsTwoOverlappingBookingsInsideOneBulkSave() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);

        Booking__c first = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        Booking__c clash = EvTestDataFactory.buildBooking(slot.Id, start.addMinutes(15), start.addMinutes(75));

        Test.startTest();
        List<Database.SaveResult> results = Database.insert(new List<Booking__c>{ first, clash }, false);
        Test.stopTest();

        Assert.isTrue(results[0].isSuccess(), 'The first booking in the batch should succeed.');
        Assert.isFalse(results[1].isSuccess(), 'The conflicting booking in the same batch must be rejected.');
    }

    @IsTest
    static void ignoresCancelledBookingsWhenLookingForConflicts() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);

        Booking__c cancelled = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        insert cancelled;
        cancelled.Status__c = 'Cancelled';
        update cancelled;

        Test.startTest();
        Database.SaveResult result = Database.insert(
            EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60)),
            false
        );
        Test.stopTest();

        Assert.isTrue(result.isSuccess(), 'A cancelled booking must not block the slot.');
    }

    @IsTest
    static void doesNotFlagARecordAgainstItsOwnStoredVersion() {
        setup();
        Datetime start = EvTestDataFactory.futureStart(2);
        Booking__c booking = EvTestDataFactory.buildBooking(slot.Id, start, start.addMinutes(60));
        insert booking;

        booking.Vehicle_Number__c = 'TN23ZZ9999';

        Test.startTest();
        Database.SaveResult result = Database.update(booking, false);
        Test.stopTest();

        Assert.isTrue(result.isSuccess(), 'Editing a booking must not conflict with its own saved time window.');
    }

    @IsTest
    static void handlesABulkSaveAcrossManySlots() {
        Charging_Station__c station = EvTestDataFactory.insertStation(
            'Bulk Hub',
            'STN-VLR-BULK',
            EvTestDataFactory.CAMPUS_LATITUDE,
            EvTestDataFactory.CAMPUS_LONGITUDE
        );
        List<Charging_Slot__c> slots = EvTestDataFactory.insertSlots(station.Id, 50);
        Datetime start = EvTestDataFactory.futureStart(3);

        List<Booking__c> bookings = new List<Booking__c>();
        for (Charging_Slot__c s : slots) {
            bookings.add(EvTestDataFactory.buildBooking(s.Id, start, start.addMinutes(60)));
        }

        Test.startTest();
        insert bookings;
        Test.stopTest();

        Assert.areEqual(50, [SELECT COUNT() FROM Booking__c], 'One booking per slot should save in a single batch.');
    }
}
