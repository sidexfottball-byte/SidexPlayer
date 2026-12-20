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
    const inlineRequests = [];
    const observers = new Set();
    function makeMeta(value) {
        return {
            content: value,
            getAttribute(name) { assert.equal(name, 'content'); return this.content; },
            setAttribute() { assert.fail("SIDEX must never change the author viewport"); }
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
        cinemaSize: { postMessage: value => layoutRequests.push(value) },
        cinemaInline: { postMessage: value => inlineRequests.push(value) } } };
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
        video, bridge, inlineRequests, videoEvent,
        viewport: () => meta.content,
        siteUpdate: x => { meta.content = x; mutateHead(); },
        siteReplace: x => { previousMeta = meta; meta = makeMeta(x); mutateHead(); },
        oldMeta: () => previousMeta.content,
        multipleMeta: x => { additionalTag = x; mutateHead(); },
        mutateHead, layoutRequests,
        rotate: isWide => { wide.matches = isWide; changes.forEach(update => update()); },
        fullscreen: (active, prefix='') => {
            document[prefix ? 'webkitFullscreenElement' : 'fullscreenElement'] =
                active ? {querySelector: () => video} : null;
            document.dispatchEvent(new Event(prefix + 'fullscreenchange'));
        },
        hide: () => window.dispatchEvent(new Event('pagehide')),
        wait: () => { for (const [id, f] of timeoutJobs) { timeoutJobs.delete(id); f(); } }
    };
}

const original = 'width=device-width, initial-scale=1.0, minimum-scale=1.0, maximum-scale=1.0, user-scalable=no';
const normal = launch(original);
normal.videoEvent('playing');
assert.equal(normal.viewport(), original);
assert.deepEqual(normal.inlineRequests, [], 'portrait never activates bottom expansion');
normal.rotate(true);
assert.deepEqual(normal.inlineRequests, [true], 'inline landscape activates bottom expansion');
normal.video.paused = true;
normal.videoEvent('pause');
normal.wait();
assert.deepEqual(normal.inlineRequests, [true], 'pausing must not collapse the frame');
normal.rotate(false);
assert.deepEqual(normal.inlineRequests, [true,false], 'portrait clears expansion');
normal.rotate(true);
normal.hide();
assert.deepEqual(normal.inlineRequests, [true,false,true,false], 'page exit restores original layout');
assert.deepEqual(normal.bridge, [true,false], 'native orientation bridge unchanged');
assert.deepEqual(normal.layoutRequests, []);
assert.equal(normal.viewport(), original);

const author = launch(original, { initiallyWide:true });
author.videoEvent('playing');
author.siteUpdate('width=device-width,initial-scale=2');
author.siteReplace('width=device-width, initial-scale=1.5, viewport-fit=cover');
author.multipleMeta(true);
assert.equal(author.viewport(), 'width=device-width, initial-scale=1.5, viewport-fit=cover');
assert.equal(author.oldMeta(), 'width=device-width,initial-scale=2');
assert.deepEqual(author.inlineRequests,[true], 'author changes do not cause repeated layout requests');
author.hide();
assert.equal(author.viewport(), 'width=device-width, initial-scale=1.5, viewport-fit=cover');

const pip = launch(original, { initiallyWide:true });
pip.videoEvent('playing');
pip.video.webkitPresentationMode = 'picture-in-picture';
pip.videoEvent('webkitpresentationmodechanged');
assert.deepEqual(pip.inlineRequests,[true,false], 'release inline expansion during PiP transition');
pip.video.webkitPresentationMode = 'inline';
pip.videoEvent('webkitpresentationmodechanged');
assert.deepEqual(pip.inlineRequests,[true,false,true], 'readmit inline presentation');

const system = launch(original, { initiallyWide:true });
system.videoEvent('playing');
system.video.webkitDisplayingFullscreen = true;
system.video.webkitPresentationMode = 'fullscreen';
system.videoEvent('webkitbeginfullscreen');
assert.deepEqual(system.inlineRequests,[true,false], 'never expand active system fullscreen');
system.videoEvent('webkitendfullscreen');
assert.deepEqual(system.bridge,[true,false]);

for (const prefix of ['', 'webkit']) {
    const docFull = launch(original, { initiallyWide:true });
    docFull.videoEvent('playing');
    docFull.fullscreen(true,prefix);
    assert.deepEqual(docFull.inlineRequests,[true,false], 'leave document fullscreen untouched');
}
const preview = launch(original, { initiallyWide: true });
preview.video.duration = 90;
preview.videoEvent('playing');
assert.deepEqual(preview.bridge, []);
assert.deepEqual(preview.inlineRequests, []);
assert.doesNotMatch(swift,/scrollView\.contentInsetAdjustmentBehavior\s*=|meta\??\.setAttribute\(/);
assert.match(swift,/override var safeAreaInsets[\s\S]*?var insets = super.safeAreaInsets[\s\S]*?if extendsInlineLandscapeBottom \{ insets.bottom = 0 \}/);
assert.match(swift,/private final class WilyWebView[\s\S]*?window\?\.windowScene\?\.interfaceOrientation\.isLandscape == true[\s\S]*?fullscreenState != \.notInFullscreen/);
console.log('PASS Wily viewport: author metadata unchanged, inline activation, pause, portrait, page exit, PiP and fullscreen.');
