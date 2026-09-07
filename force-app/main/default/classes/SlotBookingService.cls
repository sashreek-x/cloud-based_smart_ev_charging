/**
 * Slot search and reservation.
 *
 * Everything that creates or cancels a booking funnels through here so the
 * Lightning components, the booking Screen Flow and any future integration all
 * enforce the same rules. The overlap check itself lives in BookingTriggerHandler,
 * which runs no matter how the record was created; this class filters the choices
 * a driver is offered so they rarely hit that error in the first place.
 */
public with sharing class SlotBookingService {
    private static final Set<String> ACTIVE_STATUSES = new Set<String>{ 'Reserved', 'In Progress' };

    public class BookingException extends Exception {
    }

    /**
     * Slots at a station that are in service and free for the whole requested window.
     */
    @AuraEnabled(cacheable=true)
    public static List<Charging_Slot__c> getAvailableSlots(
        Id stationId,
        String chargerType,
        Datetime startTime,
        Datetime endTime
    ) {
        if (stationId == null || startTime == null || endTime == null) {
            throw new BookingException('A station and a start and end time are required to search for slots.');
        }
        if (endTime <= startTime) {
            throw new BookingException('The end time must be later than the start time.');
        }

        List<Charging_Slot__c> slots = [
            SELECT
                Id,
                Name,
                Slot_Code__c,
                Charger_Type__c,
                Power_Rating_kW__c,
                Price_Per_kWh__c,
                Status__c,
                Charging_Station__c,
                Charging_Station__r.Name
            FROM Charging_Slot__c
            WHERE Charging_Station__c = :stationId
                AND Status__c != 'Under Maintenance'
                AND Charging_Station__r.Status__c = 'Active'
            WITH USER_MODE
            ORDER BY Slot_Code__c
            LIMIT 200
        ];

        Boolean filterByType = String.isNotBlank(chargerType);
        List<Charging_Slot__c> candidates = new List<Charging_Slot__c>();
        for (Charging_Slot__c slot : slots) {
            if (!filterByType || chargerType.equals(slot.Charger_Type__c)) {
                candidates.add(slot);
            }
        }
        if (candidates.isEmpty()) {
            return candidates;
        }

        Set<Id> busySlotIds = busySlotIds(new Map<Id, Charging_Slot__c>(candidates).keySet(), startTime, endTime);

        List<Charging_Slot__c> free = new List<Charging_Slot__c>();
        for (Charging_Slot__c slot : candidates) {
            if (!busySlotIds.contains(slot.Id)) {
                free.add(slot);
            }
        }
        return free;
    }

    /**
     * Creates a reservation. Returns the saved booking with its calculated fields
     * populated so the caller can show a confirmation without a second round trip.
     */
    @AuraEnabled
    public static Booking__c createBooking(
        Id slotId,
        Datetime startTime,
        Datetime endTime,
        String vehicleNumber
    ) {
        if (slotId == null || startTime == null || endTime == null) {
            throw new BookingException('A slot, a start time and an end time are required.');
        }
        if (String.isBlank(vehicleNumber)) {
            throw new BookingException('A vehicle registration number is required to reserve a slot.');
        }

        Booking__c booking = new Booking__c(
            Charging_Slot__c = slotId,
            Driver__c = UserInfo.getUserId(),
            Start_Time__c = startTime,
            End_Time__c = endTime,
            Vehicle_Number__c = vehicleNumber,
            Status__c = 'Reserved'
        );

        try {
            insert booking;
        } catch (DmlException e) {
            // Surface the validation rule or overlap message rather than a raw stack.
            throw new AuraHandledException(e.getDmlMessage(0));
        }

        return [
            SELECT
                Id,
                Name,
                Status__c,
                Start_Time__c,
                End_Time__c,
                Vehicle_Number__c,
                Duration_Minutes__c,
                Estimated_Energy_kWh__c,
                Estimated_Cost__c,
                Station_Name__c,
                Charging_Slot__r.Slot_Code__c
            FROM Booking__c
            WHERE Id = :booking.Id
        ];
    }

    /**
     * Cancels a reservation. Completed sessions are financial records and are
     * rejected by a validation rule, so this only ever releases a live hold.
     */
    @AuraEnabled
    public static Booking__c cancelBooking(Id bookingId) {
        if (bookingId == null) {
            throw new BookingException('A booking id is required.');
        }

        List<Booking__c> bookings = [
            SELECT Id, Status__c
            FROM Booking__c
            WHERE Id = :bookingId
            WITH USER_MODE
            LIMIT 1
        ];
        if (bookings.isEmpty()) {
            throw new BookingException('That booking could not be found.');
        }

        Booking__c booking = bookings[0];
        if (!ACTIVE_STATUSES.contains(booking.Status__c)) {
            throw new BookingException('Only a reserved or in-progress booking can be cancelled.');
        }

        booking.Status__c = 'Cancelled';
        try {
            update booking;
        } catch (DmlException e) {
            throw new AuraHandledException(e.getDmlMessage(0));
        }
        return booking;
    }

    /**
     * Slots from the given set that already carry an active booking overlapping
     * the window. Half-open comparison, matching BookingTriggerHandler.
     */
    private static Set<Id> busySlotIds(Set<Id> slotIds, Datetime startTime, Datetime endTime) {
        Set<Id> busy = new Set<Id>();
        for (
            Booking__c booking : [
                SELECT Id, Charging_Slot__c
                FROM Booking__c
                WHERE Charging_Slot__c IN :slotIds
                    AND Status__c IN :ACTIVE_STATUSES
                    AND Start_Time__c < :endTime
                    AND End_Time__c > :startTime
            ]
        ) {
            busy.add(booking.Charging_Slot__c);
        }
        return busy;
    }
}
