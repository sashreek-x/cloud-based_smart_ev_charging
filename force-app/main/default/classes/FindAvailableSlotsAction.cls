/**
 * Flow entry point for slot search. The booking Screen Flow uses this to show the
 * driver only slots that are genuinely free for the window they asked for.
 */
public with sharing class FindAvailableSlotsAction {
    public class Request {
        @InvocableVariable(label='Station Id' required=true)
        public String stationId;

        @InvocableVariable(label='Start Time' required=true)
        public Datetime startTime;

        @InvocableVariable(label='End Time' required=true)
        public Datetime endTime;

        @InvocableVariable(label='Charger Type')
        public String chargerType;
    }

    public class Result {
        @InvocableVariable(label='Available Slots')
        public List<Charging_Slot__c> slots;

        @InvocableVariable(label='Available Slot Count')
        public Integer slotCount;

        @InvocableVariable(label='Has Availability')
        public Boolean hasAvailability;
    }

    @InvocableMethod(
        label='Find Available Charging Slots'
        description='Returns the slots at a station that are in service and free for a time window.'
        category='EV Charging'
    )
    public static List<Result> findSlots(List<Request> requests) {
        List<Result> results = new List<Result>();

        for (Request request : requests) {
            List<Charging_Slot__c> slots = SlotBookingService.getAvailableSlots(
                (Id) request.stationId,
                request.chargerType,
                request.startTime,
                request.endTime
            );

            Result result = new Result();
            result.slots = slots;
            result.slotCount = slots.size();
            result.hasAvailability = !slots.isEmpty();
            results.add(result);
        }

        return results;
    }
}
