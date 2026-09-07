import { LightningElement, track } from 'lwc';
import recommendStations from '@salesforce/apex/StationRecommendationService.recommendStations';

// VIT Vellore campus. Used until the browser hands us a real fix, so the component
// shows something useful even when location permission is denied.
const FALLBACK_LATITUDE = 12.9692;
const FALLBACK_LONGITUDE = 79.1559;

const COLUMNS = [
    { label: 'Station', fieldName: 'stationUrl', type: 'url', typeAttributes: { label: { fieldName: 'stationName' }, target: '_self' } },
    { label: 'City', fieldName: 'city', type: 'text' },
    { label: 'Distance', fieldName: 'distanceKm', type: 'number', cellAttributes: { alignment: 'right' }, typeAttributes: { maximumFractionDigits: 2 } },
    { label: 'Free', fieldName: 'availableSlots', type: 'number', cellAttributes: { alignment: 'right' } },
    { label: 'Total', fieldName: 'totalSlots', type: 'number', cellAttributes: { alignment: 'right' } },
    { label: 'Wait (min)', fieldName: 'averageWaitMinutes', type: 'number', cellAttributes: { alignment: 'right' } },
    { label: 'Score', fieldName: 'score', type: 'number', cellAttributes: { alignment: 'right' }, typeAttributes: { maximumFractionDigits: 1 } }
];

export default class StationFinder extends LightningElement {
    columns = COLUMNS;

    @track stations = [];
    latitude = FALLBACK_LATITUDE;
    longitude = FALLBACK_LONGITUDE;
    radiusKm = 25;
    isLoading = false;
    errorMessage;
    usingFallbackLocation = true;

    connectedCallback() {
        this.locateThenSearch();
    }

    get hasResults() {
        return this.stations.length > 0;
    }

    get showEmptyState() {
        return !this.isLoading && !this.errorMessage && this.stations.length === 0;
    }

    get bestStation() {
        return this.stations.length > 0 ? this.stations[0] : undefined;
    }

    get locationNote() {
        return this.usingFallbackLocation
            ? 'Using the default campus location. Allow location access for results based on where you actually are.'
            : 'Using your current location.';
    }

    handleRadiusChange(event) {
        this.radiusKm = Number(event.target.value);
    }

    handleRefresh() {
        this.search();
    }

    locateThenSearch() {
        if (!navigator.geolocation) {
            this.search();
            return;
        }
        navigator.geolocation.getCurrentPosition(
            (position) => {
                this.latitude = position.coords.latitude;
                this.longitude = position.coords.longitude;
                this.usingFallbackLocation = false;
                this.search();
            },
            () => {
                // Permission denied or unavailable: fall back rather than showing nothing.
                this.search();
            },
            { timeout: 8000 }
        );
    }

    search() {
        this.isLoading = true;
        this.errorMessage = undefined;

        recommendStations({
            latitude: this.latitude,
            longitude: this.longitude,
            maxDistanceKm: this.radiusKm,
            maxResults: 10
        })
            .then((results) => {
                this.stations = results.map((station) => ({
                    ...station,
                    stationUrl: `/lightning/r/Charging_Station__c/${station.stationId}/view`
                }));
            })
            .catch((error) => {
                this.stations = [];
                this.errorMessage = this.readError(error);
            })
            .finally(() => {
                this.isLoading = false;
            });
    }

    readError(error) {
        if (error && error.body && error.body.message) {
            return error.body.message;
        }
        if (error && error.message) {
            return error.message;
        }
        return 'Something went wrong while looking for stations.';
    }
}
