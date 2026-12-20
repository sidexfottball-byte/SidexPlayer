// Offline regression test for the exact WKWebView event script. Run: node scripts/test-wily-viewport.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const swift = fs.readFileSync(path.join(__dirname, '../App/Wily.swift'), 'utf8');
const script = swift.match(/private static let events = """\n([\s\S]*?)\n    """/)[1];

function launch(content, { origin = 'https://wily-app.com', initiallyWide = false } = {}) {
    const bridge = [];
    const timeoutJobs = new Map();
    let nextJob = 0;
    class Video {
        constructor() {
            Object.assign(this, {
                paused: false, muted: false, videoWidth: 1920, videoHeight: 1080,
                duration: 7200, ended: false, isConnected: true, currentSrc: 'fixture.mp4',
                webkitPresentationMode: 'inline'
            });
        }
        getClientRects() { return [{}]; }
    }
    const video = new Video();
    const changes = [];
    const meta = {
        getAttribute: name => { assert.equal(name, 'content'); return content; },
        setAttribute: (name, value) => { assert.equal(name, 'content'); content = value; }
    };
    const wide = {
        matches: initiallyWide,
        addEventListener(name, callback) { assert.equal(name, 'change'); changes.push(callback); }
    };
    const document = new EventTarget();
    document.head = { querySelector: selector => {
        assert.equal(selector, 'meta[name=viewport i]'); return content === null ? null : meta;
    }};
    document.documentElement = {};
    const window = new EventTarget();
    window.matchMedia = query => { assert.equal(query, '(orientation: landscape)'); return wide; };
    window.webkit = { messageHandlers: { cinemaMode: { postMessage: value => bridge.push(value) } } };
    vm.runInNewContext(script, {
        document, window, location: { origin }, HTMLVideoElement: Video,
        MutationObserver: class { observe() {} disconnect() {} },
        setTimeout: fn => { timeoutJobs.set(++nextJob, fn); return nextJob; },
        clearTimeout: id => timeoutJobs.delete(id)
    });
    function videoEvent(name) {
        const event = new Event(name);
        Object.defineProperty(event, 'target', { value: video });
        document.dispatchEvent(event);
    }
    return {
        video, bridge, videoEvent,
        viewport: () => content,
        siteUpdate: x => { content = x; },
        rotate: isWide => { wide.matches = isWide; changes.forEach(update => update()); },
        hide: () => window.dispatchEvent(new Event('pagehide')),
        wait: () => { for (const [id, f] of timeoutJobs) { timeoutJobs.delete(id); f(); } }
    };
}

const original = 'width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no';
const expanded = original + ', viewport-fit=cover';
const normal = launch(original);
assert.equal(normal.viewport(), original);
normal.videoEvent('playing');
assert.equal(normal.viewport(), original, 'portrait playback keeps the original viewport');
normal.rotate(true);
assert.equal(normal.viewport(), expanded, 'playing in landscape uses the full viewport');
normal.video.paused = true;
normal.videoEvent('pause');
normal.wait();
assert.equal(normal.viewport(), expanded, 'pausing must not restore the viewport');
normal.rotate(false);
assert.equal(normal.viewport(), original, 'portrait restores the exact content');
normal.rotate(true);
assert.equal(normal.viewport(), expanded, 'returning to landscape expands again');
normal.hide();
assert.equal(normal.viewport(), original, 'leaving playback restores exact viewport');
assert.deepEqual(normal.bridge, [true, false], 'native orientation bridge unchanged');

const other = launch('width=device-width; viewport-fit=contain; initial-scale=1', { initiallyWide: true });
other.videoEvent('playing');
assert.equal(other.viewport(), 'width=device-width, initial-scale=1, viewport-fit=cover');
other.siteUpdate('width=device-width,initial-scale=2');
other.hide();
assert.equal(other.viewport(), 'width=device-width,initial-scale=2', 'do not overwrite newer site changes');

const preview = launch(original, { initiallyWide: true });
preview.video.duration = 90;
preview.videoEvent('playing');
assert.equal(preview.viewport(), original);
assert.deepEqual(preview.bridge, []);

const existing = 'width=device-width,viewport-fit=cover';
for (const [content, origin] of [[existing, 'https://wily-app.com'], [null, 'https://wily-app.com'], [original, 'about:blank']]) {
    const protectedViewport = launch(content, { origin, initiallyWide: true });
    protectedViewport.videoEvent('playing');
    assert.equal(protectedViewport.viewport(), content, 'leave unchanged or unrelated pages alone');
}
console.log('PASS Wily viewport: portrait, landscape, pause, exit, existing settings and preview');
