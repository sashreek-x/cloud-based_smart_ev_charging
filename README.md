# Cloud-Based Smart EV Charging Station & Slot Management System

A Salesforce application that gives EV drivers and charging-network operators one
shared platform: drivers see which stations actually have a free charger and
reserve a time slot; operators manage stations, charger status and demand from a
single dashboard.

Built as a Salesforce DX project — every object, flow, class and permission set in
this repository deploys into a fresh org with one command.

**Team**
| Reg. No. | Name |
| --- | --- |
| 24BME0193 | Sashreek Das |
| 24BMV0008 | Shreyas Kumar |
| 24BME0622 | Sumit Nair |

---

## The problem

Drivers have no reliable way to know which station has a free slot, so they drive
to a station and queue. Slot information lives in whatever spreadsheet or app each
operator happens to use, and manual booking produces double bookings, conflicts and
no visibility for anyone.

## What this system does

| Capability | How it is built |
| --- | --- |
| Secure user access | Permission sets (`EV Driver`, `EV Station Admin`) over a private booking model |
| Station search | `Charging Station` object with geolocation, plus the Station Finder component |
| Live slot status | `Charging Slot` status rolled up to the station in real time |
| Slot booking | `Book a Charging Slot` screen flow, backed by Apex that refuses overlapping reservations |
| Admin dashboard | Lightning app, list views, reports and the Charging Network Overview dashboard |
| Smart recommendation | `StationRecommendationService` ranks stations on distance, availability and wait time |

---

## See it running without an org

There is a local prototype that runs the same rules — the recommendation score, the
availability check, the six validation rules and the overlap guard — in plain
JavaScript against the same sample data:

```bash
./scripts/serve-local-demo.sh     # http://localhost:3000/local-demo/
```

It needs no Salesforce CLI, no org and no login. See
[`local-demo/README.md`](local-demo/README.md) for a walkthrough of what to try.
It demonstrates the rules; it does not replace the deploy — the permission sets,
sharing model, reports and dashboard only exist in the org.

---

## Quick start

Requires the [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli)
and a Dev Hub. From the repository root:

```bash
./scripts/setup-scratch-org.sh
```

That script creates a scratch org, deploys the metadata, assigns both permission
sets, loads five sample stations with sixteen slots, runs the Apex tests and opens
the app.

To deploy into an org you already have:

```bash
sf org login web --alias my-org
sf project deploy start --target-org my-org
sf org assign permset --name EV_Station_Admin --target-org my-org
sf data import tree --plan data/ev-charging-plan.json --target-org my-org
```

Then open **App Launcher → EV Charging Management**.

---

## Data model

```
Charging_Station__c ──(master-detail)──> Charging_Slot__c ──(lookup)──> Booking__c
```

Slots are a master-detail child of the station, which is what lets
`Available_Slots__c` and `Total_Slots__c` stay accurate without any code — the
recommendation engine reads those roll-ups directly. Bookings use a lookup instead,
so reservation history survives decisions about the physical charger.

Full field-by-field reference: [`docs/data-model.md`](docs/data-model.md).

---

## How a booking is protected

Three layers, each catching what the layer above cannot see:

1. **Validation rules** check the record in front of them — end after start, 15
   minutes to 4 hours, no past-dated bookings, no reserving a charger that is out
   of service, no re-timing a completed session.
2. **`BookingTriggerHandler`** checks the records around them. A validation rule
   cannot see that another driver already holds the same charger for an overlapping
   window, so the trigger does — for conflicts already in the database *and* for
   conflicts inside a single bulk insert.
3. **`SlotBookingService.getAvailableSlots`** never offers a slot that is already
   held for the requested window, so drivers rarely reach layer 2 at all.

Booking windows are compared as half-open intervals: a booking that ends exactly
when the next one starts is a clean handover, not a conflict.

---

## The recommendation score

`StationRecommendationService` normalises three signals to 0–1, weights them, and
returns a 0–100 score:

| Signal | Weight | Normalised as |
| --- | --- | --- |
| Distance | 0.50 | `1 − distance / searchRadius` |
| Availability | 0.30 | `availableSlots / totalSlots` |
| Wait time | 0.20 | `1 − waitMinutes / 60` |

Distance leads because range is a driver's hard constraint; a free slot outranks a
short queue, so availability sits above wait time. Only active stations with at
least one free slot are considered.

Distance is computed in Apex from the station geolocation rather than with SOQL
`DISTANCE()`. At this scale the station list is small, and doing the maths in Apex
keeps the ranking deterministic and unit-testable instead of depending on org-side
geocoding.

---

## What is in the repository

```
force-app/main/default/
├── applications/     EV Charging Management Lightning app
├── classes/          Apex services, flow actions and tests
├── dashboards/       Charging Network Overview
├── flexipages/       EV Driver Home app page
├── flows/            Book a Charging Slot (screen), Slot Status Sync (record-triggered)
├── layouts/          Page layouts for all three objects
├── lwc/stationFinder Live station ranking component
├── objects/          Charging_Station__c, Charging_Slot__c, Booking__c
├── permissionsets/   EV Driver, EV Station Admin
├── reports/          Availability, booking status, demand by station
├── tabs/             Object tabs and the driver home tab
└── triggers/         BookingTrigger
local-demo/           Runnable local prototype of the same rules (no org needed)
data/                 Sample stations and slots with an import plan
docs/                 Data model, architecture and deployment notes
scripts/              Scratch-org setup, test runner, local demo server
```

---

## Apex classes

| Class | Responsibility |
| --- | --- |
| `StationRecommendationService` | Ranks stations by the blended score above |
| `SlotBookingService` | Slot search, booking creation and cancellation |
| `BookingTriggerHandler` | Prevents overlapping reservations on a slot |
| `RecommendStationsAction` | `@InvocableMethod` wrapper so Flow can call the ranking |
| `FindAvailableSlotsAction` | `@InvocableMethod` wrapper for slot search |
| `EvTestDataFactory` | Shared test fixtures |

Run the tests with `./scripts/run-tests.sh`.

---

## Documentation

- [`docs/data-model.md`](docs/data-model.md) — every object, field and rule
- [`docs/architecture.md`](docs/architecture.md) — how the layers fit together
- [`docs/deployment.md`](docs/deployment.md) — deploying, verifying and troubleshooting

## Roadmap

- Live charger telemetry so slot status updates itself instead of being set by staff
- Payments and invoicing against the estimated cost already calculated per booking
- Push notification when a reservation is about to start, and auto no-show after a grace period
- Experience Cloud site so drivers can book without a Salesforce licence
