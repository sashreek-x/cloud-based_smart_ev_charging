# Data model

```
Charging_Station__c
      │ master-detail (roll-ups flow up)
      ▼
Charging_Slot__c
      │ lookup (history survives the charger)
      ▼
Booking__c ──lookup──> User
```

The relationship types are deliberate. Slots are a **master-detail** child of the
station so `Total_Slots__c` and `Available_Slots__c` are maintained by the platform
rather than by code — the recommendation engine reads them straight off the parent.
Bookings use a **lookup** to the slot with a `Restrict` delete constraint, so a
charger cannot be deleted out from under its reservation history.

---

## Charging_Station__c

A physical site that hosts one or more chargers.

| Field | Type | Notes |
| --- | --- | --- |
| `Name` | Text | Station name |
| `Station_Code__c` | Text(20), unique, external ID, required | e.g. `STN-VLR-001` |
| `Location__c` | Geolocation (6 dp) | Drives the distance component of the score |
| `Address__c` | Text(255) | |
| `City__c` | Text(100) | Grouping field for the availability report |
| `Status__c` | Picklist, required | Active / Under Maintenance / Inactive |
| `Average_Wait_Minutes__c` | Number(5,0) | Observed queue length; third input to the score |
| `Operating_Hours__c` | Text(50) | Defaults to `24x7` |
| `Contact_Phone__c` | Phone | |
| `Total_Slots__c` | Roll-up COUNT | Every child slot |
| `Available_Slots__c` | Roll-up COUNT | Child slots with `Status__c = Available` |
| `Has_Availability__c` | Formula (checkbox) | Active **and** at least one free slot |
| `Occupancy_Percent__c` | Formula (percent) | `(total − available) / total × 100` |

**Validation rules**

- `Wait_Time_Cannot_Be_Negative` — a negative wait would corrupt the score.
- `Active_Station_Needs_Location` — an active station without coordinates can never
  be recommended, so it cannot be activated without them.

---

## Charging_Slot__c

An individual charger. Auto-numbered `SLOT-{00000}`.

| Field | Type | Notes |
| --- | --- | --- |
| `Charging_Station__c` | Master-detail, required | Parent station, not reparentable |
| `Slot_Code__c` | Text(20), required | Label on the physical bay, e.g. `A1` |
| `Status__c` | Picklist, required | Available / Reserved / Occupied / Under Maintenance |
| `Charger_Type__c` | Picklist, required | AC Type 2 / CCS2 / CHAdeMO / Bharat DC-001 |
| `Power_Rating_kW__c` | Number(6,2), required | Used to estimate energy delivered |
| `Price_Per_kWh__c` | Currency(8,2), required | Tariff |
| `Is_Bookable__c` | Formula (checkbox) | Slot in service **and** parent station active |

`Status__c` tracks what is happening at the charger **right now**. It is not a
booking calendar — a reservation for tomorrow does not flip the slot to Reserved,
because time-window conflicts are handled by `BookingTriggerHandler`. Keeping these
separate is what lets the same charger be booked for several different windows.

**Validation rules**

- `Power_Rating_Must_Be_Positive`
- `Price_Cannot_Be_Negative`

---

## Booking__c

A driver's reservation. Auto-numbered `BKG-{000000}`. Sharing model is **Private**,
so a driver sees only their own bookings; `EV Station Admin` gets View All.

| Field | Type | Notes |
| --- | --- | --- |
| `Charging_Slot__c` | Lookup, required, Restrict delete | The reserved charger |
| `Driver__c` | Lookup(User) | Who owns the reservation |
| `Start_Time__c` | DateTime, required | |
| `End_Time__c` | DateTime, required | |
| `Status__c` | Picklist, required | Reserved / In Progress / Completed / Cancelled / No Show |
| `Vehicle_Number__c` | Text(20) | Plate, matched on arrival |
| `Station_Name__c` | Formula (text) | Denormalised for report grouping |
| `Duration_Minutes__c` | Formula (number) | `(end − start) × 24 × 60` |
| `Estimated_Energy_kWh__c` | Formula (number) | `duration ÷ 60 × slot kW` |
| `Estimated_Cost__c` | Formula (currency) | `energy × price per kWh` |
| `Is_Active_Reservation__c` | Formula (checkbox) | Reserved or In Progress |

**Validation rules**

| Rule | Rejects |
| --- | --- |
| `End_Time_After_Start_Time` | An end time at or before the start |
| `Booking_Cannot_Start_In_Past` | A new booking dated in the past (5 min grace for clock drift) |
| `Booking_Duration_Within_Limits` | Anything shorter than 15 minutes or longer than 4 hours |
| `Slot_Must_Be_In_Service` | Reserving a charger or station that is out of service |
| `Vehicle_Number_Required_To_Reserve` | An active reservation with no plate |
| `Completed_Booking_Is_Locked` | Re-opening or re-timing a finished session |

The one rule that is **not** here is the overlap check: no validation rule can see
another record. That lives in `BookingTriggerHandler`.

---

## Field-level security note

Universally required fields and master-detail fields are deliberately absent from
the permission sets' `fieldPermissions`. Salesforce refuses field-level security on
them and grants them automatically with object access, so listing them would fail
the deploy.
