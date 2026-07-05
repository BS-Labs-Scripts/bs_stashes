const app = document.getElementById('app');
const stashList = document.getElementById('stashList');
const emptyState = document.getElementById('emptyState');
const searchInput = document.getElementById('searchInput');
const refreshButton = document.getElementById('refreshButton');
const closeButton = document.getElementById('closeButton');
const totalCount = document.getElementById('totalCount');
const nearbyCount = document.getElementById('nearbyCount');
const lockedCount = document.getElementById('lockedCount');
const coldCount = document.getElementById('coldCount');
const detailsEmpty = document.getElementById('detailsEmpty');
const detailsContent = document.getElementById('detailsContent');
const detailTitle = document.getElementById('detailTitle');
const detailDistance = document.getElementById('detailDistance');
const detailBadges = document.getElementById('detailBadges');
const detailSlots = document.getElementById('detailSlots');
const detailWeight = document.getElementById('detailWeight');
const detailMode = document.getElementById('detailMode');
const detailHeading = document.getElementById('detailHeading');
const detailCoords = document.getElementById('detailCoords');
const detailProp = document.getElementById('detailProp');
const trackButton = document.getElementById('trackButton');
const openButton = document.getElementById('openButton');
const filterButtons = Array.from(document.querySelectorAll('.filter-button'));

const isFiveM = typeof window.GetParentResourceName === 'function';
const isPreview = new URLSearchParams(window.location.search).get('preview') === '1'
    || window.location.hash === '#preview';
const resourceName = isFiveM ? window.GetParentResourceName() : 'bs_stashes';

let stashes = [];
let selectedId = null;
let activeFilter = 'all';
let searchTerm = '';

const sampleStashes = [
    {
        id: 1,
        label: 'Vespucci Evidence Locker',
        slots: 60,
        maxWeight: 120000,
        interactionMode: 'target',
        coords: { x: -1088.42, y: -837.18, z: 19.0 },
        heading: 88.5,
        zoneSize: { x: 1.4, y: 1.4, z: 2.2 },
        distance: 2.0,
        openDistance: 3.0,
        playerDistance: 1.6,
        propModel: 'prop_box_wood02a_pu',
        hasPasscode: true,
        isRefrigerator: false,
        canOpen: true,
    },
    {
        id: 2,
        label: 'Mirror Park Cold Storage',
        slots: 80,
        maxWeight: 150000,
        interactionMode: 'both',
        coords: { x: 1137.55, y: -982.31, z: 46.41 },
        heading: 182.0,
        zoneSize: { x: 1.4, y: 1.4, z: 2.2 },
        distance: 2.0,
        openDistance: 3.0,
        playerDistance: 238.4,
        propModel: 'prop_bar_fridge_01',
        hasPasscode: false,
        isRefrigerator: true,
        canOpen: false,
    },
    {
        id: 3,
        label: 'Downtown Drop Box',
        slots: 40,
        maxWeight: 75000,
        interactionMode: 'e',
        coords: { x: 254.2, y: -1013.83, z: 29.27 },
        heading: 12.3,
        zoneSize: { x: 1.4, y: 1.4, z: 2.2 },
        distance: 2.0,
        openDistance: 3.0,
        playerDistance: 62.8,
        propModel: null,
        hasPasscode: false,
        isRefrigerator: false,
        canOpen: false,
    },
];

function nuiPost(eventName, payload = {}) {
    if (!isFiveM) {
        return Promise.resolve({ ok: true });
    }

    return fetch(`https://${resourceName}/${eventName}`, {
        method: 'POST',
        headers: {
            'Content-Type': 'application/json; charset=UTF-8',
        },
        body: JSON.stringify(payload),
    })
        .then((response) => response.json())
        .catch(() => ({ ok: false }));
}

function formatWeight(value) {
    const grams = Number(value) || 0;

    if (grams >= 1000) {
        return `${(grams / 1000).toLocaleString(undefined, { maximumFractionDigits: 1 })} kg`;
    }

    return `${grams.toLocaleString()} g`;
}

function formatMode(mode) {
    if (mode === 'e') return 'E Interaction';
    if (mode === 'both') return 'Both';
    return '3rd Eye';
}

function formatCoords(coords) {
    if (!coords) return '0.00, 0.00, 0.00';

    return [coords.x, coords.y, coords.z]
        .map((value) => (Number(value) || 0).toFixed(2))
        .join(', ');
}

function makeBadge(text, className) {
    const badge = document.createElement('span');
    badge.className = `badge ${className || ''}`.trim();
    badge.textContent = text;
    return badge;
}

function getBadges(stash) {
    const badges = [];

    if (stash.canOpen) badges.push(['Nearby', 'nearby']);
    if (stash.hasPasscode) badges.push(['Locked', 'locked']);
    if (stash.isRefrigerator) badges.push(['Cold', 'cold']);
    badges.push([formatMode(stash.interactionMode), '']);

    return badges;
}

function getVisibleStashes() {
    return stashes.filter((stash) => {
        const haystack = `${stash.label || ''} ${stash.propModel || ''} ${formatMode(stash.interactionMode)}`.toLowerCase();
        const matchesSearch = !searchTerm || haystack.includes(searchTerm);

        if (!matchesSearch) return false;
        if (activeFilter === 'nearby') return stash.canOpen;
        if (activeFilter === 'locked') return stash.hasPasscode;
        if (activeFilter === 'cold') return stash.isRefrigerator;

        return true;
    });
}

function updateSummary(summary) {
    const fallback = stashes.reduce((counts, stash) => {
        counts.total += 1;
        if (stash.canOpen) counts.nearby += 1;
        if (stash.hasPasscode) counts.locked += 1;
        if (stash.isRefrigerator) counts.refrigerated += 1;
        return counts;
    }, { total: 0, nearby: 0, locked: 0, refrigerated: 0 });

    const counts = summary || fallback;

    totalCount.textContent = counts.total || 0;
    nearbyCount.textContent = counts.nearby || 0;
    lockedCount.textContent = counts.locked || 0;
    coldCount.textContent = counts.refrigerated || 0;
}

function selectDefault(visibleStashes) {
    if (visibleStashes.some((stash) => stash.id === selectedId)) {
        return;
    }

    selectedId = visibleStashes.length ? visibleStashes[0].id : null;
}

function renderList(visibleStashes) {
    stashList.replaceChildren();
    emptyState.hidden = visibleStashes.length > 0;

    visibleStashes.forEach((stash) => {
        const card = document.createElement('button');
        card.type = 'button';
        card.className = `stash-card ${stash.id === selectedId ? 'is-selected' : ''}`.trim();

        const main = document.createElement('div');
        main.className = 'stash-card-main';

        const title = document.createElement('p');
        title.className = 'stash-card-title';
        title.textContent = stash.label || `Stash ${stash.id}`;

        const meta = document.createElement('div');
        meta.className = 'stash-meta';
        getBadges(stash).forEach(([text, className]) => meta.appendChild(makeBadge(text, className)));

        const distance = document.createElement('span');
        distance.className = 'stash-card-distance';
        distance.textContent = `${Number(stash.playerDistance || 0).toFixed(1)}m`;

        main.append(title, meta);
        card.append(main, distance);

        card.addEventListener('click', () => {
            selectedId = stash.id;
            render();
        });

        stashList.appendChild(card);
    });
}

function renderDetails() {
    const selected = stashes.find((stash) => stash.id === selectedId);

    detailsEmpty.hidden = Boolean(selected);
    detailsContent.hidden = !selected;

    if (!selected) return;

    detailTitle.textContent = selected.label || `Stash ${selected.id}`;
    detailDistance.textContent = `${Number(selected.playerDistance || 0).toFixed(1)}m`;
    detailBadges.replaceChildren(...getBadges(selected).map(([text, className]) => makeBadge(text, className)));
    detailSlots.textContent = Number(selected.slots || 0).toLocaleString();
    detailWeight.textContent = formatWeight(selected.maxWeight);
    detailMode.textContent = formatMode(selected.interactionMode);
    detailHeading.textContent = Number(selected.heading || 0).toFixed(1);
    detailCoords.textContent = formatCoords(selected.coords);
    detailProp.textContent = selected.propModel || 'None';
    openButton.disabled = !selected.canOpen;
    openButton.textContent = selected.canOpen ? 'Open' : 'Move closer';
}

function render(summary) {
    const visibleStashes = getVisibleStashes();
    selectDefault(visibleStashes);
    updateSummary(summary);
    renderList(visibleStashes);
    renderDetails();
}

function setStashes(nextStashes, summary) {
    stashes = Array.isArray(nextStashes) ? nextStashes : [];
    render(summary);
}

function openApp() {
    document.body.classList.add('is-ui-open');
    app.classList.add('is-open');
}

function closeApp(sendToGame = true) {
    app.classList.remove('is-open');
    document.body.classList.remove('is-ui-open');

    if (sendToGame) {
        nuiPost('close');
    }
}

filterButtons.forEach((button) => {
    button.addEventListener('click', () => {
        activeFilter = button.dataset.filter || 'all';
        filterButtons.forEach((item) => item.classList.toggle('is-active', item === button));
        render();
    });
});

searchInput.addEventListener('input', () => {
    searchTerm = searchInput.value.trim().toLowerCase();
    render();
});

refreshButton.addEventListener('click', () => {
    nuiPost('refresh');
});

closeButton.addEventListener('click', () => closeApp(true));

trackButton.addEventListener('click', () => {
    if (!selectedId) return;
    nuiPost('trackStash', { id: selectedId });
});

openButton.addEventListener('click', () => {
    if (!selectedId || openButton.disabled) return;
    nuiPost('openStash', { id: selectedId });
});

window.addEventListener('keydown', (event) => {
    if (event.key === 'Escape') {
        closeApp(true);
    }
});

window.addEventListener('message', (event) => {
    const data = event.data || {};

    if (data.action === 'open') {
        openApp();
    }

    if (data.action === 'close') {
        closeApp(false);
    }

    if (data.action === 'setStashes') {
        setStashes(data.stashes, data.summary);
    }
});

if (isPreview) {
    document.body.classList.add('is-preview');
    document.body.classList.add('is-ui-open');
    app.classList.add('is-open');
    setStashes(sampleStashes);
} else {
    document.body.classList.remove('is-preview');
    document.body.classList.remove('is-ui-open');
    app.classList.remove('is-open');
}
