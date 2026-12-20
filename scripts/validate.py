"""Static project/catalog test runnable without an Apple SDK or third-party packages."""
import json, plistlib, re, sys, xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlparse
root = Path(__file__).resolve().parents[1]
rows = json.loads((root / 'App/Resources/catalog.json').read_text())
assert len(rows) >= 5 and len(set(f['id'] for f in rows)) == len(rows)
for f in rows:
    assert f['country'] not in ('Россия', 'Узбекистан') and f['minutes'] > 5
    assert f['sources'] and f['credit'] and f['sourcePage'] and f['licensePage']
    assert all(urlparse(u).scheme == 'https' and urlparse(u).hostname for u in f['sources'])
    if f.get('poster'):
        path = root / 'App/Media.xcassets' / (f['poster'] + '.imageset')
        for image in json.loads((path/'Contents.json').read_text())['images']:
            assert (path/image['filename']).exists()
source = (root/'SidexPlayer.xcodeproj/project.pbxproj').read_text()
defs = set(re.findall(r'^([0-9A-F]{24})=\{',source,re.M))
assert set(re.findall(r'(?<![0-9A-F])[0-9A-F]{24}(?![0-9A-F])',source)) == defs
assert all(str(p.relative_to(root)) in source for p in (root/'App').glob('*.swift'))
info=plistlib.loads((root/'App/Info.plist').read_bytes()); assert info['CFBundlePackageType']=='APPL'
scheme=ET.parse(root/'SidexPlayer.xcodeproj/xcshareddata/xcschemes/SidexPlayer.xcscheme')
assert all(n.attrib['BlueprintIdentifier'] in defs for n in scheme.iter('BuildableReference'))
assert 'NSAllowsArbitraryLoads' not in info.get('NSAppTransportSecurity',{})
print(f'{len(rows)} films; HTTPS, credits, resources, scheme, project references OK.')

examples = json.loads((root / 'App/Resources/example-catalog.json').read_text())
assert examples['version'] == 1 and len(examples['movies']) == 2
hosts = set()
for film in examples['movies']:
    assert film['country'] not in ('RU', 'UZ') and film['credit'] and film['licensePage']
    for link in film['sources']:
        url = urlparse(link)
        assert url.scheme == 'https' and url.path.lower().endswith(('.m3u8', '.mp4'))
        hosts.add(url.hostname)
assert len(hosts) == 2
assert 'App/Resources/example-catalog.json' in source
assert 'MARKETING_VERSION=0.5.1' in source
assert not (root/'App/Sites.swift').exists() and not (root/'App/FilmRise.swift').exists()
print('Validated two independent example providers, native imports, and v0.5.1 packaging.')

features = [f for f in rows if f.get('runtimeSeconds',0) >= 2400]
shorts = [f for f in rows if 0 < f.get('runtimeSeconds',0) < 2400]
assert len(features) == 6 and len(shorts) == 4
for f in features:
    assert f['nativeHeight'] >= 240 and f['runtimeSeconds'] >= 4620
    assert all(urlparse(u).path.lower().endswith(('.m3u8','.mp4')) for u in f['sources'])
catalog_view = (root/'App/CatalogView.swift').read_text()
assert 'Button { start(f) }' in catalog_view and '.fullScreenCover(item:$playback)' in catalog_view
assert 'ScreeningView(film:request.film,resume:request.time' in catalog_view
assert 'Полнометражные' in catalog_view and 'Короткометражки' in catalog_view
player = (root/'App/Player.swift').read_text()
assert '.onAppear' in player and 'screening.start(urls:choices' in player.replace('urls: choices','urls:choices')
assert 'player.play()' in player and 'playImmediately(atRate:1)' in player and 'AVPlayerViewController' in player
assert 'if source.isFileURL || !probeUnverified' in player
assert 'начал воспроизведение за 24 сек.' in player and 'старт' in player.lower()
assert not any(x in (root/'App/SidexPlayerApp.swift').read_text() for x in ('DiscoverView','TabView','Safari'))
assert not any((root/'App'/x).exists() for x in ('DiscoverView.swift','Storefront.swift','Sites.swift'))
print(f'{len(features)} full films + {len(shorts)} shorts; direct native watch button, AVPlayer auto-start and catalog groups wired.')

import base64
proof = re.search(r'Data\(base64Encoded: """\n([A-Za-z0-9+/=\n]+)\n"""',player)
assert proof and base64.b64decode(proof.group(1).replace('\n',''),validate=True)[4:8] == b'ftyp'
assert '#if DEBUG\nenum DebugVideo' in player
assert "probe_playback '--sidex-local-smoke'" in (root/'scripts/simulator-smoke.sh').read_text()
pend = next(f for f in features if f['id'] == 'pendatang')
assert urlparse(pend['sources'][0]).hostname.endswith('.archive.org')
assert urlparse(pend['sources'][1]).hostname == 'archive.org'
print('Native surface and watchdog, Debug-only local MP4, direct CDN plus published Archive fallback checked.')
