/**
 * The Salesforce rules, ported to plain JavaScript.
 *
 * Every function here mirrors something that ships in force-app: an Apex method,
 * a validation rule, a roll-up summary or the Slot Status Sync flow. The demo UI
 * holds no logic of its own, exactly as the real Lightning component and screen
 * flow hold none -- they both call the services in force-app/main/default/classes.
 *
 * Where a rule is enforced in the org, the mirroring function names it in a
 * comment, so the two stay honest about each other.
 */

/* ------------------------------------------------------------------ *
 *  Constants -- mirrored from the Apex and the field definitions
 * ------------------------------------------------------------------ */

// StationRecommendationService
export const WEIGHT_DISTANCE = 0.5;
export const WEIGHT_AVAILABILITY = 0.3;
export const WEIGHT_WAIT = 0.2;
export const WAIT_SATURATION_MINUTES = 60;

// Booking_Duration_Within_Limits validation rule
export const MIN_DURATION_MINUTES = 15;
export const MAX_DURATION_MINUTES = 240;

// Booking_Cannot_Start_In_Past -- 0.00347 days of grace for clock drift
export const PAST_GRACE_MINUTES = 5;

// BookingTriggerHandler.ACTIVE_STATUSES
export const ACTIVE_BOOKING_STATUSES = ['Reserved', 'In Progress'];

export const EARTH_RADIUS_KM = 6371;

/* ------------------------------------------------------------------ *
 *  Geometry -- mirrors System.Location.getDistance(a, b, 'km')
 * ------------------------------------------------------------------ */

const toRadians = (degrees) => (degrees * Math.PI) / 180;

/** Great-circle distance in kilometres, the same measure Location.getDistance returns. */
export function distanceKm(lat1, lon1, lat2, lon2) {
    const dLat = toRadians(lat2 - lat1);
    const dLon = toRadians(lon2 - lon1);
    const a =
        Math.sin(dLat / 2) ** 2 +
        Math.cos(toRadians(lat1)) * Math.cos(toRadians(lat2)) * Math.sin(dLon / 2) ** 2;
    return 2 * EARTH_RADIUS_KM * Math.asin(Math.sqrt(a));
}

/* ------------------------------------------------------------------ *
 *  Roll-ups -- mirrors Total_Slots__c and Available_Slots__c
 * ------------------------------------------------------------------ */

export function stationRollups(station, slots) {
    const own = slots.filter((slot) => slot.stationId === station.id);
    return {
        totalSlots: own.length,
        availableSlots: own.filter((slot) => slot.status === 'Available').length
    };
}

/** Charging_Station__c.Occupancy_Percent__c */
export function occupancyPercent({ totalSlots, availableSlots }) {
    if (totalSlots <= 0) return 0;
    return ((totalSlots - availableSlots) / totalSlots) * 100;
}

/** Charging_Station__c.Has_Availability__c */
export function hasAvailability(station, rollups) {
    return station.status === 'Active' && rollups.availableSlots > 0;
}

/** Charging_Slot__c.Is_Bookable__c */
export function isBookable(slot, station) {
    return slot.status !== 'Under Maintenance' && station.status === 'Active';
}

/* ------------------------------------------------------------------ *
 *  Recommendation -- mirrors StationRecommendationService
 * ------------------------------------------------------------------ */

const clampToUnit = (value) => {
    if (value == null || value < 0) return 0;
    return value > 1 ? 1 : value;
};

/**
 * The blended 0-100 score. Each component is normalised to 0-1 first so the
 * weights stay meaningful regardless of the units involved.
 */
export function scoreStation({ distance, radiusKm, availableSlots, totalSlots, waitMinutes }) {
    const distanceScore = radiusKm <= 0 ? 0 : clampToUnit(1 - distance / radiusKm);
    const availabilityScore = totalSlots <= 0 ? 0 : clampToUnit(availableSlots / totalSlots);
    const waitScore = clampToUnit(1 - waitMinutes / WAIT_SATURATION_MINUTES);

    const blended =
        WEIGHT_DISTANCE * distanceScore +
        WEIGHT_AVAILABILITY * availabilityScore +
        WEIGHT_WAIT * waitScore;

    return {
        score: round(blended * 100, 2),
        // Kept so the UI can show *why* a station won, rather than an opaque number.
        components: {
            distance: round(distanceScore * 100, 1),
            availability: round(availabilityScore * 100, 1),
            wait: round(waitScore * 100, 1)
        }
    };
}

export function recommendStations(state, { latitude, longitude, radiusKm = 25, maxResults = 5 }) {
    if (latitude == null || longitude == null || Number.isNaN(latitude) || Number.isNaN(longitude)) {
        throw new Error('A driver latitude and longitude are required to rank stations.');
    }
    const radius = radiusKm > 0 ? radiusKm : 25;
    const limit = maxResults > 0 ? maxResults : 5;

    const ranked = [];
    for (const station of state.stations) {
        const rollups = stationRollups(station, state.slots);

        // The Apex query is WHERE Status__c = 'Active' AND Available_Slots__c > 0.
        if (station.status !== 'Active' || rollups.availableSlots <= 0) continue;
        if (station.latitude == null || station.longitude == null) continue;

        const distance = distanceKm(latitude, longitude, station.latitude, station.longitude);
        if (distance > radius) continue;

        const { score, components } = scoreStation({
            distance,
            radiusKm: radius,
            availableSlots: rollups.availableSlots,
            totalSlots: rollups.totalSlots,
            waitMinutes: station.averageWaitMinutes ?? 0
        });

        ranked.push({ station, ...rollups, distanceKm: round(distance, 2), score, components });
    }

    // Highest score first; the nearer station breaks a tie.
    ranked.sort((a, b) => (b.score - a.score) || (a.distanceKm - b.distanceKm));
    return ranked.slice(0, limit);
}

/* ------------------------------------------------------------------ *
 *  Availability -- mirrors SlotBookingService.getAvailableSlots
 * ------------------------------------------------------------------ */

/**
 * Half-open interval comparison, so a booking that ends exactly when the next one
 * starts is a clean handover rather than a conflict.
 */
export function overlaps(startA, endA, startB, endB) {
    return startA < endB && endA > startB;
}

export function activeBookingsForSlot(state, slotId, ignoreBookingId = null) {
    return state.bookings.filter(
        (booking) =>
            booking.slotId === slotId &&
            booking.id !== ignoreBookingId &&
            ACTIVE_BOOKING_STATUSES.includes(booking.status)
    );
}

export function isSlotFreeForWindow(state, slotId, start, end, ignoreBookingId = null) {
    return !activeBookingsForSlot(state, slotId, ignoreBookingId).some((booking) =>
        overlaps(start, end, booking.startTime, booking.endTime)
    );
}

export function getAvailableSlots(state, { stationId, chargerType, startTime, endTime }) {
    if (!stationId || !startTime || !endTime) {
        throw new Error('A station and a start and end time are required to search for slots.');
    }
    if (endTime <= startTime) {
        throw new Error('The end time must be later than the start time.');
    }

    const station = state.stations.find((s) => s.id === stationId);
    if (!station || station.status !== 'Active') return [];

    return state.slots
        .filter((slot) => slot.stationId === stationId)
        .filter((slot) => slot.status !== 'Under Maintenance')
        .filter((slot) => !chargerType || slot.chargerType === chargerType)
        .filter((slot) => isSlotFreeForWindow(state, slot.id, startTime, endTime))
        .sort((a, b) => a.slotCode.localeCompare(b.slotCode));
}

/* ------------------------------------------------------------------ *
 *  Estimates -- mirrors the Booking__c formula fields
 * ------------------------------------------------------------------ */

export function bookingEstimates(slot, startTime, endTime) {
    if (!slot || !startTime || !endTime) {
        return { durationMinutes: 0, energyKWh: 0, cost: 0 };
    }
    const durationMinutes = Math.round((endTime - startTime) / 60000);
    const energyKWh = (durationMinutes / 60) * slot.powerRatingKw;
    return {
        durationMinutes,
        energyKWh: round(energyKWh, 2),
        cost: round(energyKWh * slot.pricePerKwh, 2)
    };
}

/* ------------------------------------------------------------------ *
 *  Validation -- mirrors the six validation rules plus the overlap trigger
 * ------------------------------------------------------------------ */

/**
 * Returns the errors a save would raise, in the order Salesforce would hit them.
 * Each entry names the rule in the org that owns it, so a message seen here can
 * be traced to a file in force-app.
 */
export function validateBooking(state, draft) {
    const errors = [];
    const { slotId, startTime, endTime, vehicleNumber, status = 'Reserved' } = draft;

    const slot = state.slots.find((s) => s.id === slotId);
    const station = slot ? state.stations.find((s) => s.id === slot.stationId) : null;

    if (!slot) {
        errors.push({ rule: 'Charging_Slot__c required', message: 'Choose a charging slot.' });
        return errors;
    }
    if (!startTime || !endTime) {
        errors.push({ rule: 'Start_Time__c / End_Time__c required', message: 'Enter a start and end time.' });
        return errors;
    }

    // End_Time_After_Start_Time
    if (endTime <= startTime) {
        errors.push({
            rule: 'End_Time_After_Start_Time',
            message: 'End time must be later than the start time.'
        });
    }

    // Booking_Cannot_Start_In_Past
    const graceCutoff = new Date(Date.now() - PAST_GRACE_MINUTES * 60000);
    if (!draft.id && startTime < graceCutoff) {
        errors.push({
            rule: 'Booking_Cannot_Start_In_Past',
            message: 'A new booking cannot start in the past.'
        });
    }

    // Booking_Duration_Within_Limits
    if (endTime > startTime) {
        const minutes = (endTime - startTime) / 60000;
        if (minutes < MIN_DURATION_MINUTES || minutes > MAX_DURATION_MINUTES) {
            errors.push({
                rule: 'Booking_Duration_Within_Limits',
                message: 'A booking must last between 15 minutes and 4 hours.'
            });
        }
    }

    // Slot_Must_Be_In_Service
    if (!draft.id && !isBookable(slot, station)) {
        errors.push({
            rule: 'Slot_Must_Be_In_Service',
            message: 'This slot is not available for booking. Its station or charger is out of service.'
        });
    }

    // Vehicle_Number_Required_To_Reserve
    if (ACTIVE_BOOKING_STATUSES.includes(status) && !String(vehicleNumber ?? '').trim()) {
        errors.push({
            rule: 'Vehicle_Number_Required_To_Reserve',
            message: 'Enter the vehicle registration number for an active reservation.'
        });
    }

    // BookingTriggerHandler.preventDoubleBooking -- the rule no validation rule can express,
    // because it has to look at other records.
    if (
        ACTIVE_BOOKING_STATUSES.includes(status) &&
        endTime > startTime &&
        !isSlotFreeForWindow(state, slotId, startTime, endTime, draft.id ?? null)
    ) {
        errors.push({
            rule: 'BookingTriggerHandler.preventDoubleBooking',
            message:
                'This slot is already reserved for an overlapping time window. Pick another time or another slot.'
        });
    }

    return errors;
}

/* ------------------------------------------------------------------ *
 *  Writes -- mirrors SlotBookingService and the Slot Status Sync flow
 * ------------------------------------------------------------------ */

let bookingSequence = 1;

export function createBooking(state, draft) {
    const errors = validateBooking(state, draft);
    if (errors.length) {
        const error = new Error(errors[0].message);
        error.errors = errors;
        throw error;
    }

    const slot = state.slots.find((s) => s.id === draft.slotId);
    const booking = {
        id: `bkg-${Date.now()}-${bookingSequence++}`,
        name: `BKG-${String(state.bookings.length + 1).padStart(6, '0')}`,
        slotId: draft.slotId,
        stationId: slot.stationId,
        driver: draft.driver ?? 'You',
        startTime: draft.startTime,
        endTime: draft.endTime,
        vehicleNumber: draft.vehicleNumber.trim().toUpperCase(),
        status: 'Reserved'
    };

    state.bookings.push(booking);
    syncSlotStatus(state, booking);
    return booking;
}

/** SlotBookingService.cancelBooking */
export function cancelBooking(state, bookingId) {
    const booking = state.bookings.find((b) => b.id === bookingId);
    if (!booking) throw new Error('That booking could not be found.');
    if (!ACTIVE_BOOKING_STATUSES.includes(booking.status)) {
        throw new Error('Only a reserved or in-progress booking can be cancelled.');
    }
    booking.status = 'Cancelled';
    syncSlotStatus(state, booking);
    return booking;
}

/**
 * Completed_Booking_Is_Locked -- a closed session is a financial record.
 */
export function changeBookingStatus(state, bookingId, nextStatus) {
    const booking = state.bookings.find((b) => b.id === bookingId);
    if (!booking) throw new Error('That booking could not be found.');
    if (booking.status === 'Completed') {
        throw new Error('A completed booking cannot be re-opened or re-timed.');
    }
    booking.status = nextStatus;
    syncSlotStatus(state, booking);
    return booking;
}

/**
 * The Slot Status Sync record-triggered flow.
 *
 * A future reservation deliberately does not lock the slot: Status__c means "what
 * is happening at this charger right now", which is what the availability roll-ups
 * and the recommendation engine read. Protecting a future window is the trigger's
 * job, not this one's.
 */
export function syncSlotStatus(state, booking) {
    const slot = state.slots.find((s) => s.id === booking.slotId);
    if (!slot) return;

    // Both update paths skip a charger that is out of service, so booking activity
    // can never silently return a broken slot to service.
    if (slot.status === 'Under Maintenance') return;

    if (booking.status === 'In Progress') {
        slot.status = 'Occupied';
    } else if (['Completed', 'Cancelled', 'No Show'].includes(booking.status)) {
        slot.status = 'Available';
    }
}

/* ------------------------------------------------------------------ *
 *  Helpers
 * ------------------------------------------------------------------ */

export function round(value, places) {
    const factor = 10 ** places;
    return Math.round((value + Number.EPSILON) * factor) / factor;
}
