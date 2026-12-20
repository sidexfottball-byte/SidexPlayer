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
function fixture({observer, perf, w = 320, h = 168, clip = true, native = false, inFlow = false} = {}) {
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
        PerformanceObserver:observer, performance:perf, innerWidth:width, innerHeight:height, matchMedia:() => landscape,
        requestAnimationFrame:fn => eventQueue.push(fn),
        visualViewport:new EventTarget(),
        webkit:{messageHandlers:{cinemaMode:{postMessage:()=>{}},
            cinemaSize:{postMessage: msg => messages.push(typeof msg==='string' ? msg : [msg.mode,msg.unavailable,msg.reason])}}}
    });
    function flush() { while (eventQueue.length) eventQueue.shift()(); }
    const timers = new Map(); let tid = 0;
    vm.runInNewContext(code,{
        document,window,URL,AbortController,TextDecoder,location:{origin:'https://wily-app.com'},HTMLVideoElement:Video,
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
const manual = fixture(), notes=[];
manual.window.webkit.messageHandlers.cinemaNotice={postMessage:s=>notes.push(s)};
let entries=0;
Object.assign(manual.video,{readyState:4,webkitSupportsPresentationMode:m=>m==='picture-in-picture',
    webkitSetPresentationMode:m=>{assert.equal(m,'picture-in-picture');entries++}});
manual.fire('playing');
const transport=manual.window.sidexTransport;
function touch(count) {
    const event=new Event('touchstart');
    Object.defineProperty(event,'touches',{value:Array(count)});
    manual.document.dispatchEvent(event);
}
touch(2); assert.equal(notes.length,0);
touch(1); assert.equal(notes.pop(),'pipReveal');
manual.document.hidden=true;
manual.fire('visibilitychange'); transport('background'); transport('deactivate');
assert.equal(entries,0);
manual.document.hidden=false;
assert.equal(transport('pip'),true);
transport('pip');assert.equal(entries,1);
manual.video.webkitPresentationMode='picture-in-picture';
manual.fire('webkitpresentationmodechanged');
assert.equal(notes.at(-1),'pipOpen');
touch(1);assert.equal(notes.at(-1),'pipOpen');
manual.video.webkitPresentationMode='inline';manual.fire('webkitpresentationmodechanged');
touch(1);assert.equal(notes.pop(),'pipReveal');
manual.video.paused=true;transport('pip');assert.equal(entries,2);
assert.equal(manual.video.paused,true);
assert.match(swift,/Button \{ tools\.pip\(\) \} label: \{\s*Image\(systemName:"pip.enter"\)/);
assert.doesNotMatch(swift,/prepareForBackground|resumeInPiP|autoPictureInPicture|send\("deactivate"\)/);
console.log('PASS PiP: single touch reveals, one explicit request, return, pause, no background launch');
const quality=fixture(), q=quality.window, movie=quality.video;
let played=0;
Object.assign(movie,{currentTime:42,currentSrc:'https://example.org/uhd.m3u8',
    canPlayType:type=>type.includes('hvc1')?'probably':'',
    play(){played++;this.paused=false;return Promise.resolve()},pause(){this.paused=true}});
quality.fire('playing');
movie.error={code:3};quality.fire('error');
movie.currentSrc='https://example.org/hd.m3u8';quality.fire('loadstart');
assert.deepEqual([...q.sidexQuality().urls],['https://example.org/hd.m3u8','https://example.org/uhd.m3u8']);
assert.equal(q.sidexQuality().error,3);
assert.equal(q.sidexHandoff('take'),42);
assert.equal(movie.paused,true);
assert.equal(q.sidexHandoff('return',80),true);
assert.equal(movie.currentTime,80);assert.equal(played,1);
movie.pause();q.sidexHandoff('take');q.sidexHandoff('return',90);assert.equal(played,1);
q.sidexHandoff('take');movie.currentSrc='https://example.org/next.mp4';
assert.equal(q.sidexHandoff('return',50),false);assert.equal(movie.currentTime,90);
movie.mediaKeys={};assert.equal(q.sidexQuality().urls.length,0);
const blobOnly=fixture();
blobOnly.video.currentSrc='blob:opaque';blobOnly.fire('playing');
assert.equal(blobOnly.window.sidexQuality().urls.length,0);
assert.equal(blobOnly.window.sidexQuality().kind,'blob');
console.log('PASS UHD: fallback history, diagnostic, pause, handoff, source change, protected and blob-only');
let pushEntries, time=100;
class PerfMonitor {
    constructor(fn){pushEntries=items=>fn({getEntries:()=>items})}
    observe(options){assert.equal(options.entryTypes[0],'resource')}
}
const listFixture=fixture({observer:PerfMonitor,perf:{now:()=>time}});
const entry=(name, overrides={})=>({name:'https://example.org/'+name,startTime:time,initiatorType:'fetch',...overrides});
const listVideo=listFixture.video;
listVideo.currentSrc='blob:local-video';
pushEntries([entry('master.m3u8?x=1'),entry('a.ts'),entry('film.mpd'),entry('chunk.m4s'),entry('error.m3u8',{responseStatus:403}),
    entry('bad.m3u8',{initiatorType:'img'}),entry('get',{contentType:'application/vnd.apple.mpegurl'}),
    entry('part.m3u8',{name:'http://example.org/movie.m3u8'}),entry('movie.mp4',{initiatorType:'video'})]);
listFixture.fire('playing');
const scan=listFixture.window.sidexQuality;
assert.equal(scan().lists.length,2);
assert.equal(scan().chunks,true);assert.equal(scan().dash,true);
assert.equal(scan().lists[0],'https://example.org/master.m3u8?x=1');
pushEntries([entry('2160p.m3u8'),entry('2160p.m3u8')]);
assert.equal(scan().lists.length,3);assert.equal(scan().lists[0],'https://example.org/2160p.m3u8');
listVideo.mediaKeys={};assert.equal(scan().lists.length,0);listVideo.mediaKeys=null;
time+=90001;assert.equal(scan().lists.length,0);assert.equal(scan().dash,false);
pushEntries([entry('master.m3u8')]);assert.equal(scan().lists.length,1);
listFixture.window.dispatchEvent(new Event('popstate'));assert.equal(scan().lists.length,0);
const buffered=fixture({perf:{now:()=>time,getEntriesByType:()=>[entry('backup.m3u8')]}});
buffered.video.currentSrc='blob:video';buffered.fire('playing');assert.equal(buffered.window.sidexQuality().lists.length,1);
console.log('PASS blob: HLS, MIME, MP4 filters, DASH & segments, expiry, navigation, duplicate and protected streams');
async function checkMaster(){
    const sample=fixture();
    const master='https://example.org/hls/main.m3u8';
    sample.video.currentSrc=master;sample.fire('playing');
    let body;
    sample.window.fetch=async url=>{
        assert.equal(url,master);
        const bytes=new TextEncoder().encode(body);
        let done=false;
        return {ok:true,url,body:{getReader:()=>({read:async()=>{if(done)return {done:true};done=true;return {value:bytes}}})}};
    };
    const inspect=()=>sample.window.sidexManifest(master);
    body='#EXTM3U\r\n#EXT-X-STREAM-INF:BANDWIDTH=4000,RESOLUTION=1920x800\r\nlow.m3u8\r\n#EXT-X-STREAM-INF:BANDWIDTH=20000,RESOLUTION=3840x1600\r\nuhd.m3u8?x=1';
    assert.equal((await inspect()).fixed,'https://example.org/hls/uhd.m3u8?x=1');
    body=body.replace('uhd.m3u8','https://other.example.org/uhd.m3u8');
    assert.equal((await inspect()).fixed,'');
    body=body.replace('https://other.example.org/','').replace('3840x1600','3840x1600,AUDIO="rus"');
    assert.equal((await inspect()).fixed,'');assert.equal((await inspect()).width,3840);
    body+='\n#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES';
    assert.equal((await inspect()).encrypted,true);
    body='#EXTM3U\n#EXT-X-MAP:URI="init.mp4"\n#EXTINF:6,\n001.m4s\n#EXT-X-ENDLIST\n';
    assert.equal((await inspect()).mapped,true);assert.equal((await inspect()).media,body);
    body=body.replace('#EXT-X-ENDLIST','');
    assert.equal((await inspect()).media,'');
    body+='#EXT-X-KEY:METHOD=AES-128\n#EXT-X-ENDLIST';
    assert.equal((await inspect()).encrypted,true);
    sample.window.fetch=async()=>({ok:false,status:403});
    assert.equal((await inspect()).http,403);
    sample.video.mediaKeys={};
    assert.equal((await inspect()).http,undefined);
    console.log("PASS HLS variant, separate audio, cross-origin, encryption and HTTP status");
}
checkMaster().catch(error=>{console.error(error);process.exitCode=1});
const navigation=fixture(), doc=navigation.document;
let homeClicks=0, selected=false;
const homeTab={getAttribute:key=>key==='aria-selected' && selected?'true':null,
    textContent:'Главная',closest:()=>true,disabled:false,
    getBoundingClientRect:()=>({width:70,height:40,top:350,bottom:390,left:20,right:90}),
    click:()=>homeClicks++};
doc.querySelector=()=>null;
doc.querySelectorAll=q=>q==='video'?[]:[homeTab];
const swipe=navigation.window.sidexHomeSwipe;
assert.equal(swipe(),'tab');assert.equal(homeClicks,1);
selected=true;assert.equal(swipe(),'already');
doc.activeElement={isContentEditable:true};assert.equal(swipe(),'blocked');doc.activeElement=null;
doc.querySelectorAll=()=>[];assert.equal(swipe(),'back');
doc.querySelector=q=>q.startsWith('flutter-view')?{}:null;assert.equal(swipe(),'canvas');
doc.querySelector=()=>null;
navigation.fire('playing');assert.equal(swipe(),'blocked');
navigation.video.paused=true;navigation.fire('pause');assert.equal(swipe(),'blocked');
assert.equal(homeClicks,1);
assert.match(swift,/homeEdge.isEnabled = !playing/);
assert.match(swift,/web.allowsBackForwardNavigationGestures = false/);
console.log('PASS home swipe: direct tab, already home, forms, back, canvas, playing and paused');
