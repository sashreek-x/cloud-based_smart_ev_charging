/**
 * Guards the one rule declarative validation cannot express: a slot may not be
 * held by two active reservations whose time windows overlap.
 */
trigger BookingTrigger on Booking__c (before insert, before update) {
    BookingTriggerHandler.preventDoubleBooking(Trigger.new);
}
