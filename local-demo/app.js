/**
 * Demo UI. Holds no rules of its own -- every decision comes from engine.js,
 * which is the JavaScript port of the Apex services and validation rules.
 */
import {
    recommendStations,
    getAvailableSlots,
    createBooking,
    cancelBooking,
    changeBookingStatus,
    validateBooking,
    stationRollups,
    occupancyPercent,
    bookingEstimates,
    round
} from './engine.js';

const STORE_KEY = 'ev-charging-demo-bookings';

const state = { stations: [], slots: [], bookings: [] };
let ranked = [];
let chosenStationId = null;
let foundSlots = [];

const $ = (id) => document.getElementById(id);
const esc = (value) =>
    String(value ?? '').replace(/[&<>"']/g, (c) =>
        ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]
    );

/* ------------------------------------------------------------------ *
 *  Load the same sample data the org imports
 * ------------------------------------------------------------------ */

async function loadData() {
    const [stationFile, slotFile] = await Promise.all([
        fetch('../data/Charging_Station__c.json').then((r) => r.json()),
        fetch('../data/Charging_Slot__c.json').then((r) => r.json())
    ]);

    state.stations = stationFile.records.map((r) => ({
        id: r.attributes.referenceId,
        name: r.Name,
        code: r.Station_Code__c,
        address: r.Address__c,
        city: r.City__c,
        status: r.Status__c,
        operatingHours: r.Operating_Hours__c,
        averageWaitMinutes: r.Average_Wait_Minutes__c ?? 0,
        latitude: r.Location__Latitude__s,
        longitude: r.Location__Longitude__s
    }));

    state.slots = slotFile.records.map((r) => ({
        id: r.attributes.referenceId,
        stationId: r.Charging_Station__c.replace('@', ''),
        slotCode: r.Slot_Code__c,
        status: r.Status__c,
        chargerType: r.Charger_Type__c,
        powerRatingKw: r.Power_Rating_kW__c,
        pricePerKwh: r.Price_Per_kWh__c
    }));

    restoreBookings();
}

function restoreBookings() {
    try {
        const saved = JSON.parse(localStorage.getItem(STORE_KEY) ?? '[]');
        state.bookings = saved.map((b) => ({
            ...b,
            startTime: new Date(b.startTime),
            endTime: new Date(b.endTime)
        }));
        // Replay slot status from the surviving bookings so a reload does not
        // resurrect a charger the demo had already marked occupied.
        for (const booking of state.bookings) {
            const slot = state.slots.find((s) => s.id === booking.slotId);
            if (slot && slot.status !== 'Under Maintenance' && booking.status === 'In Progress') {
                slot.status = 'Occupied';
            }
        }
    } catch {
        state.bookings = [];
    }
}

const persist = () => {
    try {
        localStorage.setItem(STORE_KEY, JSON.stringify(state.bookings));
    } catch {
        /* private browsing: the demo still works, it just will not remember. */
    }
};

/* ------------------------------------------------------------------ *
 *  Formatting
 * ------------------------------------------------------------------ */

const money = (n) => `₹${Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
const clock = (d) => d.toLocaleString(undefined, { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' });
const badge = (status) => `<span class="badge" data-status="${esc(status)}">${esc(status)}</span>`;
const stationOf = (id) => state.stations.find((s) => s.id === id);
const slotOf = (id) => state.slots.find((s) => s.id === id);

function severityFor(percent) {
    if (percent >= 90) return 'critical';
    if (percent >= 70) return 'warning';
    return 'normal';
}

function meter(percent) {
    const pct = Math.max(0, Math.min(100, percent));
    return `<div class="meter">
        <div class="meter__track"><div class="meter__fill" data-severity="${severityFor(pct)}" style="width:${pct}%"></div></div>
        <span class="meter__value">${Math.round(pct)}%</span>
    </div>`;
}

/* ------------------------------------------------------------------ *
 *  Driver view
 * ------------------------------------------------------------------ */

function renderRanking() {
    const host = $('stationResults');
    const radius = Number($('radius').value);

    if (!ranked.length) {
        host.innerHTML = `<p class="empty">No active station with a free charger inside ${esc(radius)} km.
            Widen the radius, or check the Admin tab — a station that is out of service is deliberately excluded.</p>`;
        return;
    }

    host.innerHTML = ranked
        .map((entry, index) => {
            const s = entry.station;
            return `<article class="station" data-best="${index === 0}">
                <div class="station__head">
                    <span class="station__rank">${index + 1}</span>
                    <span class="station__name">${esc(s.name)}</span>
                    ${index === 0 ? '<span class="station__pill">Recommended</span>' : ''}
                    ${badge(s.status)}
                </div>
                <div class="station__meta">
                    ${esc(s.city)} · ${entry.distanceKm} km away ·
                    ${entry.availableSlots} of ${entry.totalSlots} free ·
                    about ${s.averageWaitMinutes} min wait · ${esc(s.operatingHours)}
                </div>
                <div class="station__foot">
                    <div class="scorebar">
                        <div class="scorebar__track"><div class="scorebar__fill" style="width:${entry.score}%"></div></div>
                        <span class="scorebar__value">${entry.score}</span>
                    </div>
                    <button type="button" class="action small" data-choose="${esc(s.id)}">Choose</button>
                </div>
                <div class="breakdown">
                    <span>distance ${entry.components.distance}</span>
                    <span>availability ${entry.components.availability}</span>
                    <span>wait ${entry.components.wait}</span>
                    <span class="srkey">weighted 0.50 / 0.30 / 0.20</span>
                </div>
            </article>`;
        })
        .join('');

    host.querySelectorAll('[data-choose]').forEach((button) => {
        button.addEventListener('click', () => chooseStation(button.dataset.choose));
    });
}

function rank() {
    try {
        ranked = recommendStations(state, {
            latitude: Number($('lat').value),
            longitude: Number($('lon').value),
            radiusKm: Number($('radius').value),
            maxResults: 10
        });
    } catch (error) {
        ranked = [];
        $('stationResults').innerHTML = `<p class="empty">${esc(error.message)}</p>`;
        return;
    }
    renderRanking();
}

function chooseStation(stationId) {
    chosenStationId = stationId;
    foundSlots = [];
    $('bookingStationName').textContent = stationOf(stationId).name;
    $('bookingCard').hidden = false;
    $('slotResults').innerHTML = '';
    $('bookingMessages').innerHTML = '';
    if (!$('startTime').value) $('startTime').value = defaultStart();
    $('bookingCard').scrollIntoView({ behavior: 'smooth', block: 'nearest' });
}

function defaultStart() {
    // Next half hour, comfortably clear of the past-dated validation rule.
    const d = new Date(Date.now() + 30 * 60000);
    d.setSeconds(0, 0);
    d.setMinutes(d.getMinutes() >= 30 ? 30 : 0);
    const pad = (n) => String(n).padStart(2, '0');
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function readWindow() {
    const raw = $('startTime').value;
    if (!raw) return null;
    const startTime = new Date(raw);
    const endTime = new Date(startTime.getTime() + Number($('duration').value) * 60000);
    return { startTime, endTime };
}

function showErrors(hostId, errors) {
    $(hostId).innerHTML = `<div class="errors">
        <div class="errors__title">Rejected by ${errors.length === 1 ? 'a rule that also runs' : 'rules that also run'} in the org</div>
        <ul>${errors.map((e) => `<li>${esc(e.message)}<br><code>${esc(e.rule)}</code></li>`).join('')}</ul>
    </div>`;
}

function findSlots() {
    $('bookingMessages').innerHTML = '';
    const window = readWindow();
    if (!window) {
        $('bookingMessages').innerHTML = '<div class="errors"><div class="errors__title">Enter a start time</div></div>';
        return;
    }

    try {
        foundSlots = getAvailableSlots(state, {
            stationId: chosenStationId,
            chargerType: $('chargerType').value || null,
            startTime: window.startTime,
            endTime: window.endTime
        });
    } catch (error) {
        foundSlots = [];
        $('bookingMessages').innerHTML = `<div class="errors"><div class="errors__title">${esc(error.message)}</div></div>`;
        return;
    }

    renderSlots(window);
}

function renderSlots({ startTime, endTime }) {
    const host = $('slotResults');
    if (!foundSlots.length) {
        host.innerHTML = `<p class="empty">Every charger here is taken for
            ${esc(clock(startTime))} – ${esc(clock(endTime))}. Try another time or another station.</p>`;
        return;
    }

    host.innerHTML = `<p class="srkey" style="margin:0 0 10px">
            Free for ${esc(clock(startTime))} – ${esc(clock(endTime))}. A charger that is busy
            right now still appears here if nothing is booked over your window — live status and
            window availability are different questions.
        </p>
        <div class="tablewrap"><table>
        <thead><tr><th>Slot</th><th>Type</th><th class="num">kW</th><th class="num">Est. energy</th><th class="num">Est. cost</th><th></th></tr></thead>
        <tbody>${foundSlots
            .map((slot) => {
                const est = bookingEstimates(slot, startTime, endTime);
                return `<tr>
                    <td><strong>${esc(slot.slotCode)}</strong> ${badge(slot.status)}</td>
                    <td>${esc(slot.chargerType)}</td>
                    <td class="num">${slot.powerRatingKw}</td>
                    <td class="num">${est.energyKWh} kWh</td>
                    <td class="num">${money(est.cost)}</td>
                    <td><button type="button" class="action small" data-book="${esc(slot.id)}">Reserve</button></td>
                </tr>`;
            })
            .join('')}</tbody></table></div>`;

    host.querySelectorAll('[data-book]').forEach((button) => {
        button.addEventListener('click', () => reserve(button.dataset.book));
    });
}

function reserve(slotId) {
    const window = readWindow();
    const draft = {
        slotId,
        startTime: window.startTime,
        endTime: window.endTime,
        vehicleNumber: $('vehicle').value,
        status: 'Reserved'
    };

    const errors = validateBooking(state, draft);
    if (errors.length) {
        showErrors('bookingMessages', errors);
        return;
    }

    const booking = createBooking(state, draft);
    persist();

    // findSlots() clears this container, so refresh the list before confirming.
    findSlots();
    $('bookingMessages').innerHTML =
        `<div class="notice">Reserved <strong>${esc(booking.name)}</strong> —
         ${esc(slotOf(slotId).slotCode)} at ${esc(stationOf(booking.stationId).name)},
         ${esc(clock(booking.startTime))} to ${esc(clock(booking.endTime))}.</div>`;

    renderAll();
}

function renderMyBookings() {
    const host = $('myBookings');
    if (!state.bookings.length) {
        host.innerHTML = '<p class="empty">Nothing booked yet. Rank the stations above and reserve a slot.</p>';
        return;
    }

    host.innerHTML = `<div class="tablewrap"><table>
        <thead><tr><th>Booking</th><th>Station</th><th>Slot</th><th>Window</th><th class="num">Est. cost</th><th>Status</th><th></th></tr></thead>
        <tbody>${[...state.bookings]
            .reverse()
            .map((b) => {
                const slot = slotOf(b.slotId);
                const est = bookingEstimates(slot, b.startTime, b.endTime);
                const cancellable = ['Reserved', 'In Progress'].includes(b.status);
                return `<tr>
                    <td><strong>${esc(b.name)}</strong></td>
                    <td>${esc(stationOf(b.stationId)?.name ?? '—')}</td>
                    <td>${esc(slot?.slotCode ?? '—')}</td>
                    <td>${esc(clock(b.startTime))} – ${esc(clock(b.endTime))}</td>
                    <td class="num">${money(est.cost)}</td>
                    <td>${badge(b.status)}</td>
                    <td>${cancellable ? `<button type="button" class="action ghost small" data-cancel="${esc(b.id)}">Cancel</button>` : ''}</td>
                </tr>`;
            })
            .join('')}</tbody></table></div>`;

    host.querySelectorAll('[data-cancel]').forEach((button) => {
        button.addEventListener('click', () => {
            cancelBooking(state, button.dataset.cancel);
            persist();
            renderAll();
        });
    });
}

/* ------------------------------------------------------------------ *
 *  Admin view
 * ------------------------------------------------------------------ */

function renderAdmin() {
    const rows = state.stations.map((s) => ({ station: s, ...stationRollups(s, state.slots) }));
    const totalSlots = rows.reduce((sum, r) => sum + r.totalSlots, 0);
    const freeSlots = rows.reduce((sum, r) => sum + r.availableSlots, 0);
    const active = state.bookings.filter((b) => ['Reserved', 'In Progress'].includes(b.status)).length;

    $('heroFree').textContent = freeSlots;
    $('kpiStations').textContent = state.stations.length;
    $('kpiSlots').textContent = totalSlots;
    $('kpiActive').textContent = active;
    $('kpiOccupancy').textContent = `${Math.round(occupancyPercent({ totalSlots, availableSlots: freeSlots }))}%`;

    $('adminStations').innerHTML = rows
        .map(
            (r) => `<tr>
                <td><strong>${esc(r.station.name)}</strong><br><span class="muted">${esc(r.station.code)}</span></td>
                <td>${esc(r.station.city)}</td>
                <td>${badge(r.station.status)}</td>
                <td class="num">${r.availableSlots}</td>
                <td class="num">${r.totalSlots}</td>
                <td>${meter(occupancyPercent(r))}</td>
                <td class="num">${r.station.averageWaitMinutes}</td>
            </tr>`
        )
        .join('');

    const slotStatuses = ['Available', 'Reserved', 'Occupied', 'Under Maintenance'];
    $('adminSlots').innerHTML = state.slots
        .map(
            (slot) => `<tr>
                <td><strong>${esc(slot.slotCode)}</strong></td>
                <td>${esc(stationOf(slot.stationId)?.name ?? '—')}</td>
                <td>${esc(slot.chargerType)}</td>
                <td class="num">${slot.powerRatingKw}</td>
                <td class="num">${slot.pricePerKwh.toFixed(2)}</td>
                <td><select data-slot="${esc(slot.id)}">${slotStatuses
                    .map((s) => `<option${s === slot.status ? ' selected' : ''}>${s}</option>`)
                    .join('')}</select></td>
            </tr>`
        )
        .join('');

    $('adminSlots').querySelectorAll('[data-slot]').forEach((select) => {
        select.addEventListener('change', () => {
            slotOf(select.dataset.slot).status = select.value;
            renderAll();
        });
    });

    const bookingStatuses = ['Reserved', 'In Progress', 'Completed', 'Cancelled', 'No Show'];
    $('adminBookings').innerHTML = state.bookings.length
        ? [...state.bookings]
              .reverse()
              .map((b) => {
                  const slot = slotOf(b.slotId);
                  const est = bookingEstimates(slot, b.startTime, b.endTime);
                  const locked = b.status === 'Completed';
                  return `<tr>
                    <td><strong>${esc(b.name)}</strong></td>
                    <td>${esc(stationOf(b.stationId)?.name ?? '—')}</td>
                    <td>${esc(slot?.slotCode ?? '—')}</td>
                    <td>${esc(b.vehicleNumber)}</td>
                    <td>${esc(clock(b.startTime))} – ${esc(clock(b.endTime))}</td>
                    <td class="num">${money(est.cost)}</td>
                    <td>${
                        locked
                            ? `${badge(b.status)} <span class="srkey">locked</span>`
                            : `<select data-booking="${esc(b.id)}">${bookingStatuses
                                  .map((s) => `<option${s === b.status ? ' selected' : ''}>${s}</option>`)
                                  .join('')}</select>`
                    }</td>
                  </tr>`;
              })
              .join('')
        : '<tr><td colspan="7" class="empty">No bookings yet.</td></tr>';

    $('adminBookings').querySelectorAll('[data-booking]').forEach((select) => {
        select.addEventListener('change', () => {
            $('adminBookingMessages').innerHTML = '';
            try {
                changeBookingStatus(state, select.dataset.booking, select.value);
                persist();
            } catch (error) {
                $('adminBookingMessages').innerHTML =
                    `<div class="errors"><div class="errors__title">${esc(error.message)}</div>
                     <code>Completed_Booking_Is_Locked</code></div>`;
            }
            renderAll();
        });
    });
}

/* ------------------------------------------------------------------ *
 *  Wiring
 * ------------------------------------------------------------------ */

function renderAll() {
    // Slot status may have moved, so the ranking and roll-ups are recomputed together.
    if (ranked.length) rank();
    renderMyBookings();
    renderAdmin();
}

function setRole(role) {
    const driver = role === 'driver';
    $('viewDriver').hidden = !driver;
    $('viewAdmin').hidden = driver;
    $('roleDriver').setAttribute('aria-pressed', String(driver));
    $('roleAdmin').setAttribute('aria-pressed', String(!driver));
}

$('roleDriver').addEventListener('click', () => setRole('driver'));
$('roleAdmin').addEventListener('click', () => setRole('admin'));
$('rank').addEventListener('click', rank);
$('findSlots').addEventListener('click', findSlots);
$('useMyLocation').addEventListener('click', () => {
    if (!navigator.geolocation) return;
    navigator.geolocation.getCurrentPosition(
        (pos) => {
            $('lat').value = round(pos.coords.latitude, 4);
            $('lon').value = round(pos.coords.longitude, 4);
            rank();
        },
        () => {
            /* Denied or unavailable: keep the campus default rather than showing nothing. */
        },
        { timeout: 8000 }
    );
});

loadData()
    .then(() => {
        $('startTime').value = defaultStart();
        rank();
        renderMyBookings();
        renderAdmin();
    })
    .catch((error) => {
        document.querySelector('main').innerHTML = `<div class="card"><div class="errors">
            <div class="errors__title">Could not load the sample data</div>
            <p>${esc(error.message)}</p>
            <p>This page reads <code>../data/*.json</code>, so it has to be served over HTTP —
            opening the file directly with <code>file://</code> will not work.
            Run <code>./scripts/serve-local-demo.sh</code> from the repository root.</p>
        </div></div>`;
    });
