/**
 * Shared fixtures for the test suite. Keeping record construction in one place
 * means a new required field breaks one class instead of five.
 */
@IsTest
public class EvTestDataFactory {
    // VIT Vellore campus, used as the reference point for distance assertions.
    public static final Decimal CAMPUS_LATITUDE = 12.9692;
    public static final Decimal CAMPUS_LONGITUDE = 79.1559;

    public static Charging_Station__c buildStation(String name, String code, Decimal latitude, Decimal longitude) {
        return new Charging_Station__c(
            Name = name,
            Station_Code__c = code,
            Address__c = name + ' Road',
            City__c = 'Vellore',
            Status__c = 'Active',
            Average_Wait_Minutes__c = 0,
            Operating_Hours__c = '24x7',
            Location__Latitude__s = latitude,
            Location__Longitude__s = longitude
        );
    }

    public static Charging_Station__c insertStation(String name, String code, Decimal latitude, Decimal longitude) {
        Charging_Station__c station = buildStation(name, code, latitude, longitude);
        insert station;
        return station;
    }

    public static Charging_Slot__c buildSlot(Id stationId, String slotCode) {
        return new Charging_Slot__c(
            Charging_Station__c = stationId,
            Slot_Code__c = slotCode,
            Status__c = 'Available',
            Charger_Type__c = 'CCS2',
            Power_Rating_kW__c = 50,
            Price_Per_kWh__c = 18
        );
    }

    public static List<Charging_Slot__c> insertSlots(Id stationId, Integer howMany) {
        List<Charging_Slot__c> slots = new List<Charging_Slot__c>();
        for (Integer i = 1; i <= howMany; i++) {
            slots.add(buildSlot(stationId, 'A' + i));
        }
        insert slots;
        return slots;
    }

    public static Booking__c buildBooking(Id slotId, Datetime startTime, Datetime endTime) {
        return new Booking__c(
            Charging_Slot__c = slotId,
            Driver__c = UserInfo.getUserId(),
            Start_Time__c = startTime,
            End_Time__c = endTime,
            Vehicle_Number__c = 'TN23AB1234',
            Status__c = 'Reserved'
        );
    }

    /** A start time comfortably in the future, so the past-dated validation rule stays out of the way. */
    public static Datetime futureStart(Integer hoursFromNow) {
        return Datetime.now().addHours(hoursFromNow);
    }
}
