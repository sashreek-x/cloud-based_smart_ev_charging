# Local prototype

A runnable stand-in for the Salesforce app, for showing the system working without
deploying to an org.

```bash
./scripts/serve-local-demo.sh          # then open http://localhost:3000/local-demo/
./scripts/serve-local-demo.sh 8080     # or pick a port
```

It has to be served over HTTP — the page reads the sample data from `/data`, and a
browser blocks that over `file://`.

## What it actually is

`engine.js` is a JavaScript port of the rules that ship in `force-app`. The UI holds
no logic of its own, exactly as the real Lightning component and screen flow hold
none — both call the Apex services instead.

| In the org | Mirrored here |
| --- | --- |
| `StationRecommendationService.recommendStations` | `recommendStations` — same 0.50 / 0.30 / 0.20 weights, same normalisation |
| `System.Location.getDistance` | `distanceKm` — great-circle, same measure |
| `Total_Slots__c`, `Available_Slots__c` roll-ups | `stationRollups` |
| `Occupancy_Percent__c`, `Has_Availability__c`, `Is_Bookable__c` | `occupancyPercent`, `hasAvailability`, `isBookable` |
| `SlotBookingService.getAvailableSlots` | `getAvailableSlots` |
| `BookingTriggerHandler.preventDoubleBooking` | `isSlotFreeForWindow` + the overlap check in `validateBooking` |
| The six `Booking__c` validation rules | `validateBooking`, each error tagged with the rule that owns it |
| `Slot Status Sync` record-triggered flow | `syncSlotStatus` |
| `Duration_Minutes__c`, `Estimated_Energy_kWh__c`, `Estimated_Cost__c` | `bookingEstimates` |

The data is the same `data/Charging_Station__c.json` and `data/Charging_Slot__c.json`
the org imports, so the two show identical stations and chargers.

## What to try

**Driver tab**

1. **Rank stations.** The winner is not simply the nearest: Katpadi Junction is 2 km
   away but scores 67.7 because only 1 of 3 chargers is free and there is a 25 minute
   queue, while Vellore Fort is 6 km out and scores 87.8 on a completely free forecourt.
   The three components under each bar show exactly why.
2. **Narrow the radius to 5 km** and Chennai OMR drops out.
3. **Reserve a slot**, then search the same window again — the slot you took is gone.
4. **Set the start time to yesterday**, or ask for 300 minutes, or clear the vehicle
   number. Each is refused, and the error names the validation rule in the org that
   would have caught it.
5. **Book every charger at Vellore Fort** (it only has two) and the window comes back
   empty.

**Admin tab**

6. **Set a booking to In Progress** — the charger flips to Occupied, the roll-ups drop
   and the driver ranking re-sorts. That is the Slot Status Sync flow.
7. **Set it to Completed**, then try to change it again. The control is replaced by a
   locked badge: `Completed_Booking_Is_Locked`.
8. **Put a charger Under Maintenance** and watch it leave both the availability count
   and the bookable list — and note that a booking closing out never returns a
   maintenance charger to service.

## Limits

Bookings live in `localStorage`, so they are per-browser and cleared with site data.
There is no authentication, no sharing model and no persistence beyond that: the
permission sets, record-level sharing, reports and dashboard only exist in the org.
This prototype is for demonstrating the *rules*, not for replacing the deploy.
