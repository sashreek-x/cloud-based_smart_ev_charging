# Architecture

## Layers

```
┌──────────────────────────────────────────────────────────────┐
│  Presentation                                                │
│  stationFinder LWC  ·  Book a Charging Slot screen flow       │
│  Lightning app, tabs, list views, reports & dashboard         │
└───────────────┬──────────────────────────────────────────────┘
                │ @AuraEnabled          │ @InvocableMethod
┌───────────────▼───────────────────────▼──────────────────────┐
│  Service                                                     │
│  StationRecommendationService   SlotBookingService            │
│  RecommendStationsAction        FindAvailableSlotsAction      │
└───────────────┬──────────────────────────────────────────────┘
                │
┌───────────────▼──────────────────────────────────────────────┐
│  Enforcement                                                  │
│  BookingTrigger → BookingTriggerHandler (overlap)              │
│  Validation rules (single-record integrity)                    │
│  Slot Status Sync record-triggered flow (live slot status)      │
└───────────────┬──────────────────────────────────────────────┘
                │
┌───────────────▼──────────────────────────────────────────────┐
│  Data                                                         │
│  Charging_Station__c · Charging_Slot__c · Booking__c           │
│  Roll-up summaries · Permission sets                           │
└──────────────────────────────────────────────────────────────┘
```

The rule the project holds to: **the user interface never contains logic.** Both the
LWC and the screen flow call the same Apex services, so a booking made through the
flow and a booking made through the component are validated identically. Adding a
mobile app or an API integration later means calling those services too, not
re-implementing the rules.

---

## Why the automation is split the way it is

Three mechanisms write to records, and each is chosen for what it can see:

| Mechanism | Sees | Used for |
| --- | --- | --- |
| Validation rule | One record | Field integrity: time order, duration limits, required plate |
| Apex trigger | Every related record | Overlap detection across bookings and across a bulk save |
| Record-triggered flow | The record plus one related update | Keeping live slot status in step with the booking |

Nothing is duplicated between them. The flow never validates and the trigger never
sets slot status, so there is exactly one owner for each behaviour and no automation
fights another.

### Slot Status Sync

Runs after save on `Booking__c` when the record is new or its status changed:

- Booking moves to **In Progress** → slot becomes **Occupied**
- Booking moves to **Completed / Cancelled / No Show** → slot returns to **Available**
- Booking is **Reserved** → the slot is left alone

A future reservation deliberately does not lock the slot. `Charging_Slot__c.Status__c`
means "what is happening at this charger right now", which is what the availability
roll-ups and the recommendation engine need. Protecting a future window is the
trigger's job, not the flow's.

Both update paths skip slots that are **Under Maintenance**, so booking activity can
never silently return a broken charger to service.

---

## The booking journey

1. **Trip details** — the driver enters vehicle, start time, duration and position.
2. **Recommend Stations** — `RecommendStationsAction` ranks nearby stations.
3. **Choose a station** — the ranked list, with the best option pre-selected and
   explained in one line.
4. **Find Free Slots** — `FindAvailableSlotsAction` returns only slots free for the
   whole window.
5. **Choose a slot** — a collection choice set built from that Apex result.
6. **Create Booking** — the record saves, validation rules and the overlap trigger
   run, and Slot Status Sync takes over from there.

Two dead-end screens handle the honest failure cases: nothing within the radius, and
no slot free at the chosen station.

---

## Concurrency

Two drivers can submit for the same charger and the same window at the same instant.
Neither transaction sees the other's uncommitted row, so the check that matters is
the one in `BookingTriggerHandler`, which runs inside the save. The second
transaction to commit finds the first booking and is rejected with a message the
driver can act on.

Within a single bulk insert the handler also compares candidates against each other,
so a data load cannot introduce conflicts that a record-by-record check would miss.

---

## Testing

| Test class | Covers |
| --- | --- |
| `BookingTriggerHandlerTest` | Non-overlapping saves, back-to-back handover, committed conflicts, in-batch conflicts, cancelled bookings freeing a slot, self-comparison on update, a 50-record bulk save |
| `StationRecommendationServiceTest` | Ranking order, availability and wait-time penalties, radius filtering, result limits, defaults, fully occupied stations, missing coordinates, both Flow entry points |
| `SlotBookingServiceTest` | Out-of-service slots, charger-type filter, time-window filtering, calculated totals, missing plate, overlap surfaced through the service, cancellation releasing a slot, invalid input |

The fixtures live in `EvTestDataFactory`, so a new required field breaks one class
rather than five.
