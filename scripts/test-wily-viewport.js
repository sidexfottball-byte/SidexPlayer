// Offline regression test for the exact WKWebView event script. Run: node scripts/test-wily-viewport.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const swift = fs.readFileSync(process.env.SIDEX_WILY_BASELINE || path.join(__dirname, '../App/Wily.swift'), 'utf8');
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
    const layoutRequests = [];
    const observers = new Set();
    function makeMeta(value) {
        return {
            content: value,
            getAttribute(name) { assert.equal(name, 'content'); return this.content; },
            setAttribute(name, content) { assert.equal(name, 'content'); this.content = content; }
        };
    }
    let meta = makeMeta(content);
    let additionalTag = false;
    let previousMeta;
    const mutateHead = () => [...observers].filter(o => o.target === document.head).forEach(o => o.notify());
    const wide = {
        matches: initiallyWide,
        addEventListener(name, callback) { assert.equal(name, 'change'); changes.push(callback); }
    };
    const document = new EventTarget();
    document.head = { querySelector: selector => {
        assert.equal(selector, 'meta[name=viewport i]'); return meta.content === null ? null : meta;
    }, querySelectorAll:() => additionalTag ? [meta, makeMeta('width=device-width')] : meta.content === null ? [] : [meta]};
    document.documentElement = {};
    const window = new EventTarget();
    window.matchMedia = query => { assert.equal(query, '(orientation: landscape)'); return wide; };
    window.webkit = { messageHandlers: { cinemaMode: { postMessage: value => bridge.push(value) },
        cinemaSize: { postMessage: value => layoutRequests.push(value) } } };
    vm.runInNewContext(script, {
        document, window, location: { origin }, HTMLVideoElement: Video,
        MutationObserver: class {
            constructor(notify) { this.notify = notify; }
            observe(target) { this.target = target; observers.add(this); }
            disconnect() { observers.delete(this); }
        },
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
        viewport: () => meta.content,
        siteUpdate: x => { meta.content = x; mutateHead(); },
        siteReplace: x => { previousMeta = meta; meta = makeMeta(x); mutateHead(); },
        oldMeta: () => previousMeta.content,
        multipleMeta: x => { additionalTag = x; mutateHead(); },
        mutateHead, layoutRequests,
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
assert.equal(other.viewport(), 'width=device-width, initial-scale=2, viewport-fit=cover',
             'restore cover when the page updates the active meta element');
other.siteReplace('width=device-width, initial-scale=1.5');
assert.equal(other.oldMeta(), 'width=device-width,initial-scale=2', 'release the detached meta');
assert.equal(other.viewport(), 'width=device-width, initial-scale=1.5, viewport-fit=cover',
             'restore cover when the page replaces the meta element');
other.mutateHead();
assert.deepEqual(other.layoutRequests,['viewport-layout','viewport-layout','viewport-layout'],
                 'only notify UIKit after actual viewport writes');
other.siteUpdate('width=device-width, initial-scale=1.6');
assert.equal(other.viewport(), 'width=device-width, initial-scale=1.6', 'retry cap prevents a page-vs-app loop');
other.hide();
assert.equal(other.viewport(), 'width=device-width, initial-scale=1.6', 'do not overwrite newer site changes');
const changedOnce = launch(original, { initiallyWide: true });
changedOnce.videoEvent('playing');
changedOnce.siteUpdate('width=device-width,initial-scale=1.2');
changedOnce.hide();
assert.equal(changedOnce.viewport(),'width=device-width,initial-scale=1.2','restore latest author settings upon exit');
const ambiguous = launch(original, { initiallyWide: true });
ambiguous.videoEvent('playing');
ambiguous.multipleMeta(true);
assert.equal(ambiguous.viewport(),original,'release override instead of rewriting conflicting meta tags');
const fullscreen = launch(original, { initiallyWide: true });
fullscreen.videoEvent('playing');
fullscreen.video.webkitDisplayingFullscreen = true;
fullscreen.videoEvent('webkitbeginfullscreen');
assert.equal(fullscreen.viewport(),original,'leave separate fullscreen presentation untouched');
assert.doesNotMatch(swift,/scrollView\.contentInsetAdjustmentBehavior\s*=/);
assert.match(swift,/web\.setNeedsLayout\(\)[\s\S]*?web\.layoutIfNeeded\(\)/);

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
console.log('PASS Wily viewport: portrait, landscape, pause, exit, meta replacement, retry cap and relayout signal');
