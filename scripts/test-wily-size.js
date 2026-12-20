// Run: node scripts/test-wily-size.js
// Exercises the actual injected event script and inspects its CSS/frame updates.
const assert = require('node:assert/strict');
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
    const timers = new Map(); let tid = 0;
    vm.runInNewContext(code,{
        document,window,location:{origin:'https://wily-app.com'},HTMLVideoElement:Video,
        MutationObserver:class {observe(){} disconnect(){}},clearTimeout:id=>timers.delete(id),setTimeout:(fn,delay)=>{timers.set(++tid,{fn,delay});return tid},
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
    return {timers,video,document,window,landscape,messages,flush,fire,frame,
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
const home = swift.slice(swift.indexOf('struct PlayerHome: View'), swift.indexOf('private struct WilySurface'));
assert.doesNotMatch(home, /Размер SIDEX|wily-sidex-display|confirmationDialog|showDisplayGeometry/);
assert.doesNotMatch(swift, /WilyDisplayControlTiming|displayReveal|displayTap|revealDisplayControls/);
assert.match(swift, /gesture\.numberOfTouchesRequired = 2[\s\S]*web\.addGestureRecognizer\(gesture\)/);
assert.match(swift, /WilySurface\(client:client\)\s*\.ignoresSafeArea\(\.container,edges:client\.playing \? \.all : \[\]\)/);
console.log('PASS Wily size: 17pt gap restored to bottom in Fit/Height, Fill and exit; system/unusable layouts remain untouched');
assert.match(swift,/taps.numberOfTapsRequired = 2/);
assert.match(swift,/send\("seek",rewind/);
const t = fixture();
let plays = 0;
Object.assign(t.video,{currentTime:7,playbackRate:1.25,readyState:2,
    play(){plays++;return Promise.resolve()},pause(){this.paused=true}});
t.fire('playing');
const cmd = t.window.sidexTransport;
assert.equal(cmd('seek',-10),true);
assert.equal(t.video.currentTime,0);
cmd('seek',10);
assert.equal(t.video.currentTime,10);
cmd('fast'); cmd('fast');
assert.equal(t.video.playbackRate,2);
cmd('normal');
assert.equal(t.video.playbackRate,1.25);
const runTimer = ms => [...t.timers.values()].find(x=>x.delay===ms).fn();
t.fire('waiting'); cmd('network'); runTimer(900);
assert.equal(plays,1);
t.fire('playing'); t.fire('waiting'); t.video.currentTime+=2; runTimer(4200);
assert.equal(plays,1);
cmd('timer',15); cmd('timer',-1);
assert.ok(![...t.timers.values()].some(x=>x.delay===900000));
t.fire('ended'); assert.ok(t.video.paused);
t.video.paused=false; t.fire('play'); assert.ok(t.video.paused);
t.fire('touchstart'); t.video.paused=false; t.fire('play'); assert.ok(!t.video.paused);
console.log('PASS SIDEX transport: seek, speed, recovery, sleep and autoplay');
const auto = fixture();
let entries = 0;
Object.assign(auto.video,{readyState:4,webkitSupportsPresentationMode:m=>m==='picture-in-picture',
    webkitSetPresentationMode:m=>{assert.equal(m,'picture-in-picture');entries++}});
auto.fire('playing');
const phase = auto.window.sidexTransport;
auto.document.hidden = true;
auto.fire('visibilitychange');
phase('background');
assert.equal(entries,1);
auto.document.hidden = false;
auto.fire('visibilitychange');
for (const [k,v] of Object.entries({paused:true,ended:true,muted:true,readyState:1,
    webkitDisplayingFullscreen:true,webkitCurrentPlaybackTargetIsWireless:true,
    webkitPresentationMode:'picture-in-picture',disablePictureInPicture:true,isConnected:false})) {
    const orig = auto.video[k]; auto.video[k]=v;
    phase('background'); assert.equal(entries,1,k); auto.video[k]=orig;
}
phase('background'); assert.equal(entries,2);
phase('foreground'); phase('background'); assert.equal(entries,3);
phase('foreground'); auto.video.paused=true; phase('pip'); assert.equal(entries,4);
console.log('PASS PiP: lifecycle deduplication, pause, disconnect, AirPlay, manual fallback');
const early = fixture(), results = [];
early.window.webkit.messageHandlers.cinemaNotice={postMessage:s=>results.push(s)};
let fallbackCount=0, earlyCount=0;
Object.assign(early.video,{readyState:4,webkitSupportsPresentationMode:()=>true,
    webkitSetPresentationMode(){earlyCount++},
    requestPictureInPicture(){fallbackCount++;this.webkitPresentationMode='picture-in-picture';return Promise.resolve()}});
early.fire('playing');
const transport26=early.window.sidexTransport;
transport26('deactivate');
assert.equal(earlyCount,1);
assert.deepEqual(results,['pipRequest']);
early.video.paused=true;transport26('background');
assert.equal(earlyCount,1);
early.video.paused=false;
[...early.timers.values()].find(x=>x.delay===550).fn();
early.fire('webkitpresentationmodechanged');
assert.equal(fallbackCount,1);
assert.equal(results.at(-1),'pipOpen');
early.video.webkitPresentationMode='inline';early.fire('webkitpresentationmodechanged');
early.video.webkitSetPresentationMode=()=>{throw new Error()};
early.video.requestPictureInPicture=()=>{throw {name:'NotAllowedError'}};
transport26('deactivate');
assert.equal(results.at(-1),'pipDenied');
console.log('PASS PiP early request, silent WebKit fallback, confirmed transition and denial');
function pauseRace(mode) {
    const f=fixture(), v=f.video, send=f.window.sidexTransport;
    let requests=0, resumes=0;
    Object.assign(v,{currentSrc:'fixture',readyState:4,webkitSupportsPresentationMode:()=>true,
        webkitSetPresentationMode(){requests++},
        pause(){this.paused=true},play(){resumes++;this.paused=false;return Promise.resolve()}});
    f.fire('playing');
    if(mode==='touch') f.fire('touchstart');
    if(mode==='sleep') send('pause');
    if(mode==='pending') send('deactivate');
    v.paused=true;
    f.fire('pause');
    if(mode==='replace') v.currentSrc='next';
    f.document.hidden=true; f.fire('visibilitychange');send('background');
    assert.equal(resumes,0);
    if(['touch','sleep','replace'].includes(mode)) {assert.equal(requests,0,mode);return}
    assert.equal(requests,1);
    if(mode==='changedDuringRequest') v.currentSrc='next';
    v.webkitPresentationMode='picture-in-picture';f.fire('webkitpresentationmodechanged');
    f.fire('enterpictureinpicture');
    assert.equal(resumes,mode==='changedDuringRequest'?0:1,mode);
}
for (const mode of ['pauseFirst','pending','touch','sleep','replace','changedDuringRequest']) pauseRace(mode);
console.log('PASS PiP pause race: both orders, no audio before window, manual pause, sleep and source changes');
