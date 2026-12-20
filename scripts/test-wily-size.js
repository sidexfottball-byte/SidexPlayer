// Run: node scripts/test-wily-size.js
// Exercises the actual injected event script and inspects its CSS/frame updates.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const swift = fs.readFileSync(path.join(__dirname, '../App/Wily.swift'), 'utf8');
const code = swift.match(/private static let events = """\n([\s\S]*?)\n    """/)[1];

const width = 874, height = 402, gap = 17;
const rect = (x, y, w, h) => ({x, y, left:x, top:y, width:w, height:h, right:x+w, bottom:y+h});
const close = (actual, expected) => assert.ok(Math.abs(actual - expected) < 0.02, actual + ' != ' + expected);
function fixture({w = 320, h = 168, clip = true, native = false, inFlow = false} = {}) {
    const eventQueue = [], messages = [];
    const dimensions = {w, h};
    const CSS = {transform:'none', rotate:'none', translate:'none', scale:'none', perspective:'none',
        filter:'none', backdropFilter:'none', contain:'none', willChange:'auto', clipPath:'none',
        maskImage:'none', visibility:'visible', paddingTop:'0px', paddingLeft:'0px',
        paddingBottom:'0px', paddingRight:'0px',marginTop:'0px',marginLeft:'0px',marginBottom:'0px',marginRight:'0px'};
    let viewport = 'width=device-width, initial-scale=1';
    const meta = {getAttribute:() => viewport, setAttribute:(_, value) => { viewport = value; }};
    const parent = {clientLeft:0, clientTop:0, clientWidth:width, clientHeight:height-gap,
        getBoundingClientRect:() => rect(0,0,width,height-gap)};
    class Video {
        constructor() {
            const css = new Map([['object-fit', ['scale-down', '']]]);
            this.style = {
                getPropertyValue: key => css.get(key)?.[0] ?? '',
                getPropertyPriority: key => css.get(key)?.[1] ?? '',
                setProperty: (key, value, priority) => css.set(key,[value,priority]),
                removeProperty: key => css.delete(key)
            };
            Object.assign(this,{videoWidth:dimensions.w,videoHeight:dimensions.h,duration:185,
                paused:false,isConnected:true,controls:native,webkitDisplayingFullscreen:false,muted:false,
                offsetWidth:width,clientWidth:width,offsetHeight:height-gap,clientHeight:height-gap,
                parentElement:parent,getClientRects:() => [{}]});
        }
        getBoundingClientRect() {
            if (this.style.getPropertyValue('position') === 'fixed') {
                return rect(...['left','top','width','height'].map(p => parseFloat(this.style.getPropertyValue(p))));
            }
            const values = this.style.getPropertyValue('transform').match(/translate\(([-.0-9]+)px, ([-.0-9]+)px\) scale\(([-.0-9]+)\)/);
            if (!values) return rect(0,0,width,height-gap);
            const [dx,dy,s] = values.slice(1).map(Number);
            return rect(dx+(width-width*s)/2,dy+(height-gap-(height-gap)*s)/2,width*s,(height-gap)*s);
        }
    }
    const video = new Video();
    const document = new EventTarget();
    document.head = {querySelector:() => meta};
    document.documentElement = {};
    parent.parentElement = document.documentElement;
    const window = new EventTarget();
    const landscape = new EventTarget();
    landscape.matches = true;
    Object.assign(window,{
        innerWidth:width, innerHeight:height, matchMedia:() => landscape,
        requestAnimationFrame:fn => eventQueue.push(fn),
        visualViewport:new EventTarget(),
        webkit:{messageHandlers:{cinemaMode:{postMessage:()=>{}},
            cinemaSize:{postMessage: msg => messages.push(typeof msg==='string' ? msg : [msg.mode,msg.unavailable,msg.reason])}}}
    });
    function flush() { while (eventQueue.length) eventQueue.shift()(); }
    vm.runInNewContext(code,{
        document,window,location:{origin:'https://wily-app.com'},HTMLVideoElement:Video,
        MutationObserver:class {observe(){} disconnect(){}},clearTimeout:()=>{},setTimeout:()=>1,
        getComputedStyle:node=>node===video ? {...CSS,position:inFlow ? 'static' : 'absolute'}
            : {...CSS,overflowX:clip ? 'hidden':'visible', overflowY:clip ? 'hidden':'visible'}
    });
    function fire(name) {
        const event = new Event(name);
        Object.defineProperty(event,'target',{value:video});
        document.dispatchEvent(event); flush();
    }
    function frame() {
        const box = video.getBoundingClientRect();
        const scale = Math.min(box.width/w,box.height/h);
        return rect(box.x+(box.width-w*scale)/2,box.y+(box.height-h*scale)/2,w*scale,h*scale);
    }
    return {video,document,window,landscape,messages,flush,fire,frame,
        select:mode=>{ window.sidexCinemaSize(mode); flush(); }};
}

const app = fixture();
close(app.frame().bottom, height-gap);
app.fire('playing');
close(app.frame().bottom, height);
close(app.frame().top, 0);
assert.ok(app.frame().left > 0);
assert.equal(app.video.style.getPropertyValue('position'),'fixed');
assert.deepEqual(app.messages.at(-1),['fit',false,'']);
app.select('height');
close(app.frame().bottom,height);
assert.deepEqual(app.messages.at(-1),['height',false,'']);
app.select('fill');
close(app.frame().left,0);
close(app.frame().right,width);
assert.ok(app.frame().top < 0 && app.frame().bottom > height);
assert.deepEqual(app.messages.at(-1),['fill',false,'']);
app.select('original');
close(app.frame().bottom,height-gap);
assert.equal(app.video.style.getPropertyValue('object-fit'),'scale-down');
assert.equal(app.video.style.getPropertyValue('position'),'');
app.document.dispatchEvent(new Event('pointerdown'));
assert.notEqual(app.messages.at(-1),'reveal','native entry does not depend on webpage taps');
app.select('fit');
app.landscape.matches=false;
app.landscape.dispatchEvent(new Event('change'));
app.flush();
close(app.frame().bottom,height-gap);
assert.deepEqual(app.messages.at(-1),['',false,'']);
app.landscape.matches=true;
app.landscape.dispatchEvent(new Event('change')); app.flush();
app.window.dispatchEvent(new Event('pagehide')); app.flush();
close(app.frame().bottom,height-gap);
assert.deepEqual(app.messages.at(-1),['',false,'waiting']);

const wide = fixture({w:320,h:128,clip:false});
wide.fire('playing');
assert.ok(wide.frame().bottom < height); // Fit honestly preserves a wider-than-screen frame.
wide.select('height');
close(wide.frame().bottom,height);
assert.ok(wide.frame().left < 0); // Height fill intentionally crops the sides only for wider material.
wide.select('original');
assert.equal(wide.video.style.getPropertyValue('transform'),'');
const system = fixture({native:true});
system.fire('playing');
system.select('fill');
assert.deepEqual(system.messages.at(-1),['',false,'nativeControls']);
close(system.frame().bottom,height-gap);
const typed = fixture({inFlow:true});
typed.fire('playing');
assert.deepEqual(typed.messages.at(-1),['',false,'clipped']); // cannot safely take an in-flow video out of its clipped parent

const mediaFullscreen = fixture();
mediaFullscreen.video.webkitDisplayingFullscreen = true;
mediaFullscreen.fire('playing');
assert.deepEqual(mediaFullscreen.messages.at(-1),['',false,'systemFullscreen']);
const pip = fixture();
pip.video.webkitPresentationMode = 'picture-in-picture';
pip.fire('playing');
assert.deepEqual(pip.messages.at(-1),['',false,'pictureInPicture']);
const webFullscreen = fixture();
webFullscreen.document.fullscreenElement = webFullscreen.video;
webFullscreen.fire('playing');
assert.deepEqual(webFullscreen.messages.at(-1),['',false,'webFullscreen']);
const entry = swift.slice(swift.indexOf('.overlay(alignment:.bottom)'), swift.indexOf('.statusBarHidden(intro || client.playing)'));
assert.match(entry, /geometry.size.width > geometry.size.height/);
assert.match(entry, /Размер SIDEX/);
assert.doesNotMatch(entry, /if client.playing|client.displayMode != nil|displayPulse|\.onTapGesture/);
assert.match(entry, /pinned:voiceOver \|\| chooseDisplay \|\| showDisplayGeometry/);
assert.match(entry, /reveal:client.displayReveal/);
assert.match(entry, /Color\.clear\.allowsHitTesting\(false\)/);
assert.match(entry, /\.task\(id:timing\)[\s\S]*displayControlsRevealed = true[\s\S]*guard timing.canAutoHide[\s\S]*Task.sleep\(nanoseconds:3_500_000_000\)[\s\S]*guard !Task.isCancelled[\s\S]*displayControlsRevealed = false/);
assert.match(swift,/tap\.cancelsTouchesInView = false[\s\S]*tap\.delaysTouchesBegan = false[\s\S]*tap\.delaysTouchesEnded = false/);
assert.match(swift,/web\.addGestureRecognizer\(displayTap\)/);
assert.match(swift,/shouldRecognizeSimultaneouslyWith[\s\S]*gestureRecognizer === displayTap \|\| otherGestureRecognizer === displayTap/);
assert.match(swift,/guard tap\.state == \.ended, gestureRecognizerShouldBegin\(tap\)[\s\S]*displayReveal &\+= 1/);
const timing = swift.match(/private (struct WilyDisplayControlTiming: Equatable \{[\s\S]+?\n\})\n\nstruct PlayerHome/)[1];
assert.match(timing,/landscape && controlsAvailable && playing && !pinned/);
assert.match(timing,/landscape && controlsAvailable && \(revealed \|\| !canAutoHide\)/);
const timingChecks = [
    timing,
    'func policy(_ landscape: Bool = true, _ available: Bool = true, _ playing: Bool = true, _ pinned: Bool = false, _ reveal: UInt = 0) -> WilyDisplayControlTiming {',
    '    .init(landscape:landscape, controlsAvailable:available, playing:playing, pinned:pinned, reveal:reveal)',
    '}',
    'precondition(policy().canAutoHide)',
    'precondition(policy().showsButton(true) && !policy().showsButton(false))',
    'precondition(!policy(true,true,false).canAutoHide && policy(true,true,false).showsButton(false))',
    'precondition(!policy(true,true,true,true).canAutoHide && policy(true,true,true,true).showsButton(false))',
    'precondition(!policy(false).showsButton(true) && !policy(true,false).showsButton(true))',
    'precondition(policy() != policy(true,true,true,false,1))'
].join('\n');
const policy = spawnSync('swift',['-'],{input:timingChecks,encoding:'utf8'});
if (policy.error?.code === 'ENOENT') console.log('SKIP native visibility-policy execution: Swift unavailable here');
else assert.equal(policy.status,0,policy.stderr || String(policy.error || 'Swift visibility policy failed'));
assert.match(swift,/if client.canResizeVideo[\s\S]*?Проверить границы видео/);
console.log('PASS Wily size: 17pt gap restored to bottom in Fit/Height, Fill and exit; system/unusable layouts remain untouched');
