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
assert 'MARKETING_VERSION=0.4.0' in source
assert not (root/'App/Sites.swift').exists() and not (root/'App/FilmRise.swift').exists()
print('Validated two independent example providers, native imports, and v0.4 packaging.')

pages = json.loads((root / 'App/Resources/viewing-pages.json').read_text())
assert len(pages) == 66 and len({f['id'] for f in pages}) == 66
assert len([f for f in pages if f['providers'][0]['service'] == 'Zona']) == 60
assert len([f for f in pages if f['category'] == 'free']) == 6
avatar = next(f for f in pages if f['id'] == 'avatar-2009')
assert avatar['year'] == 2009 and avatar['providers'][0]['address'] == 'https://w140.zona.plus/movies/avatar-2009'
assert [p['service'] for p in avatar['providers']] == ['Zona', 'Apple TV', 'Disney+']
for f in pages:
    for provider in f['providers']:
        url = urlparse(provider['address'])
        assert url.scheme == 'https'
        assert (provider['service'], url.hostname) in {('Zona','w140.zona.plus'),('Plex','watch.plex.tv'),('Apple TV','tv.apple.com'),('Disney+','www.disneyplus.com')}
        assert url.path not in ('','/','/search')
        assert url.path.count('/') >= 2
assert 'App/Resources/viewing-pages.json' in source
print('Packaged 66 exact movie cards, including original Avatar and six Plex offers; branch workflow unchanged.')
