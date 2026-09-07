/**
 * Booking automation that has to see other records.
 *
 * A validation rule can only look at the row being saved, so it cannot tell that
 * two drivers reserved the same charger for overlapping windows. This handler
 * closes that gap for both directions of the problem: conflicts with bookings
 * already in the database, and conflicts inside a single bulk save.
 */
public with sharing class BookingTriggerHandler {
    @TestVisible
    private static final Set<String> ACTIVE_STATUSES = new Set<String>{ 'Reserved', 'In Progress' };

    public static final String OVERLAP_MESSAGE =
        'This slot is already reserved for an overlapping time window. Pick another time or another slot.';

    public static void preventDoubleBooking(List<Booking__c> bookings) {
        List<Booking__c> candidates = new List<Booking__c>();
        Set<Id> slotIds = new Set<Id>();
        Set<Id> candidateIds = new Set<Id>();
        Datetime windowStart;
        Datetime windowEnd;

        for (Booking__c booking : bookings) {
            if (!isActiveAndScheduled(booking)) {
                continue;
            }
            candidates.add(booking);
            slotIds.add(booking.Charging_Slot__c);
            if (booking.Id != null) {
                candidateIds.add(booking.Id);
            }
            if (windowStart == null || booking.Start_Time__c < windowStart) {
                windowStart = booking.Start_Time__c;
            }
            if (windowEnd == null || booking.End_Time__c > windowEnd) {
                windowEnd = booking.End_Time__c;
            }
        }

        if (candidates.isEmpty()) {
            return;
        }

        // One query for the whole batch, narrowed to the slots and the outer time
        // window the batch actually touches.
        Map<Id, List<Booking__c>> committedBySlot = new Map<Id, List<Booking__c>>();
        for (
            Booking__c existing : [
                SELECT Id, Charging_Slot__c, Start_Time__c, End_Time__c
                FROM Booking__c
                WHERE Charging_Slot__c IN :slotIds
                    AND Status__c IN :ACTIVE_STATUSES
                    AND Start_Time__c < :windowEnd
                    AND End_Time__c > :windowStart
            ]
        ) {
            if (candidateIds.contains(existing.Id)) {
                // The record's own stored version is not a conflict with itself.
                continue;
            }
            if (!committedBySlot.containsKey(existing.Charging_Slot__c)) {
                committedBySlot.put(existing.Charging_Slot__c, new List<Booking__c>());
            }
            committedBySlot.get(existing.Charging_Slot__c).add(existing);
        }

        Map<Id, List<Booking__c>> acceptedBySlot = new Map<Id, List<Booking__c>>();
        for (Booking__c booking : candidates) {
            if (hasConflict(booking, committedBySlot.get(booking.Charging_Slot__c))) {
                booking.Charging_Slot__c.addError(OVERLAP_MESSAGE);
                continue;
            }
            if (hasConflict(booking, acceptedBySlot.get(booking.Charging_Slot__c))) {
                booking.Charging_Slot__c.addError(OVERLAP_MESSAGE);
                continue;
            }
            if (!acceptedBySlot.containsKey(booking.Charging_Slot__c)) {
                acceptedBySlot.put(booking.Charging_Slot__c, new List<Booking__c>());
            }
            acceptedBySlot.get(booking.Charging_Slot__c).add(booking);
        }
    }

    private static Boolean isActiveAndScheduled(Booking__c booking) {
        return ACTIVE_STATUSES.contains(booking.Status__c)
            && booking.Charging_Slot__c != null
            && booking.Start_Time__c != null
            && booking.End_Time__c != null;
    }

    private static Boolean hasConflict(Booking__c booking, List<Booking__c> others) {
        if (others == null) {
            return false;
        }
        for (Booking__c other : others) {
            if (overlaps(booking.Start_Time__c, booking.End_Time__c, other.Start_Time__c, other.End_Time__c)) {
                return true;
            }
        }
        return false;
    }

    /**
     * Half-open interval comparison, so a booking that ends exactly when the next
     * one starts is a clean handover rather than a conflict.
     */
    @TestVisible
    private static Boolean overlaps(Datetime startA, Datetime endA, Datetime startB, Datetime endB) {
        return startA < endB && endA > startB;
    }
}
