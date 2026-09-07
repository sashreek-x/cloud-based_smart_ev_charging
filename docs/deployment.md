# Deployment

## Prerequisites

- [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli) (`sf`)
- A Dev Hub for the scratch-org path, or any Developer/Sandbox org for a direct deploy

Check the CLI can see a Dev Hub:

```bash
sf org list
```

---

## Option 1 — scratch org (recommended)

```bash
./scripts/setup-scratch-org.sh            # alias defaults to ev-charging, 7 days
./scripts/setup-scratch-org.sh demo 30    # or name it yourself
```

The script deletes any org on that alias, creates a fresh one, deploys, assigns both
permission sets, imports the sample data, runs the tests and opens the app.

## Option 2 — an existing org

```bash
sf org login web --alias my-org
sf project deploy start --target-org my-org
sf org assign permset --name EV_Station_Admin --target-org my-org
sf data import tree --plan data/ev-charging-plan.json --target-org my-org
sf org open --target-org my-org --path lightning/app/EV_Charging_Management
```

Preview without writing anything:

```bash
sf project deploy start --dry-run --target-org my-org
```

---

## Verifying the deploy

```bash
sf apex run test --code-coverage --result-format human --wait 20 --target-org my-org
```

Then, in the org:

1. **App Launcher → EV Charging Management**.
2. **Find a Station** — the Station Finder ranks the sample stations. Allow location
   access for real distances, or accept the campus fallback.
3. **Charging Stations** — open *VIT Main Gate Hub*; Total and Available slot
   roll-ups should read 4 and 3.
4. Run the **Book a Charging Slot** flow (Setup → Flows) and reserve a slot.
5. Try to book the same slot for an overlapping window — it should be refused with
   "This slot is already reserved for an overlapping time window."
6. Set the booking to **In Progress** and confirm the slot flips to **Occupied**;
   set it to **Completed** and confirm it returns to **Available**.

---

## Assigning access to other users

```bash
sf org assign permset --name EV_Driver --on-behalf-of someone@example.com --target-org my-org
```

`EV Driver` gives read access to stations and slots plus create/read/edit on their
own bookings. `EV Station Admin` gives full control of the network and every
booking. Nobody is granted delete on stations or slots by the driver set.

---

## Troubleshooting

**"Cannot deploy Report: report type not found"** — the standard report type for a
custom object appears once the object exists. Deploy the objects first, then the
reports:

```bash
sf project deploy start --source-dir force-app/main/default/objects --target-org my-org
sf project deploy start --target-org my-org
```

**Flow deploys but will not activate** — flows are shipped as `Active`. If the org
rejects that, deploy the flow, open it in Flow Builder, and activate it there; the
Apex actions it calls are already deployed.

**Dashboard fails with a running-user error** — the dashboard is a dynamic dashboard
(`LoggedInUser`). Developer Edition allows three. If the org has none left, delete
an existing dynamic dashboard or change `dashboardType` to `SpecifiedUser` and add a
`<runningUser>` for your org.

**Geolocation fields look empty after import** — `sf data import tree` writes the
component fields `Location__Latitude__s` and `Location__Longitude__s`, which is what
`data/Charging_Station__c.json` uses. Check the compound field on the layout, not the
components.

**Nothing appears in the Station Finder** — it only shows stations that are `Active`
**and** have at least one slot in `Available` status, inside the search radius. The
sample data deliberately includes an out-of-service station (`Ranipet Highway Stop`)
that should not appear.
