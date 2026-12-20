import json,plistlib,re,xml.etree.ElementTree as ET
from pathlib import Path
root=Path(__file__).resolve().parents[1]
app=root/'App'
catalog_file=app/'Resources'/'catalog.json'
assert catalog_file.read_bytes()==(root/'cinema.json').read_bytes()
titles=json.loads(catalog_file.read_text())['movies']
assert sum('series' not in row for row in titles)>=15
assert sum('episode' in row for row in titles)>=12
assert {p.name for p in (app/'Resources').iterdir()}=={'catalog.json'}
assert not any(p.suffix.lower() in {'.mp4','.mov','.m4v','.webm','.m3u8','.avi','.mkv','.srt','.jpg','.jpeg','.ogg','.mp3','.aac','.wav'}
               for p in app.rglob('*') if p.is_file())
assert {p.name for p in (app/'Media.xcassets').glob('*.imageset')} == {'CinemaMark.imageset'}
icon=(app/'Media.xcassets/AppIcon.appiconset/Icon.png').read_bytes()
assert icon[16:24]==bytes.fromhex('0000040000000400') and icon[25]==2
assert (app/'Media.xcassets/CinemaMark.imageset/Mark.png').is_file()
source=(root/'SidexPlayer.xcodeproj/project.pbxproj').read_text()
defs=set(re.findall(r'^([0-9A-F]{24})=\{',source,re.M))
assert set(re.findall(r'(?<![0-9A-F])[0-9A-F]{24}(?![0-9A-F])',source))==defs
assert all(str(p.relative_to(root)) in source for p in app.glob('*.swift'))
info=plistlib.loads((app/'Info.plist').read_bytes())
assert info['CFBundlePackageType']=='APPL' and info['CFBundleDisplayName']=='SIDEX Cinema'
assert 'NSAllowsArbitraryLoads' not in info.get('NSAppTransportSecurity',{})
assert 'PRODUCT_BUNDLE_IDENTIFIER=studio.sidex.player;' in source
assert 'CURRENT_PROJECT_VERSION=25;MARKETING_VERSION=0.8.1;' in source
assert 'example-catalog' not in source
scheme=ET.parse(root/'SidexPlayer.xcodeproj/xcshareddata/xcschemes/SidexPlayer.xcscheme')
assert all(n.attrib['BlueprintIdentifier'] in defs for n in scheme.iter('BuildableReference'))
player=(app/'Player.swift').read_text()
catalog=(app/'CatalogView.swift').read_text()
model=(app/'Model.swift').read_text()
state=(app/'SidexPlayerApp.swift').read_text()
imports=(app/'ImportsView.swift').read_text()
assert 'Каталог пуст' in catalog and 'ImportsView()' in catalog and 'ScreeningView(film:' in catalog
assert 'AVPlayerViewController' in player and 'playImmediately(atRate:1)' in player
assert 'DebugVideo' not in player and '--sidex-' not in player+catalog and 'Data(base64Encoded:' not in player
assert 'Добавить 2 примера' not in imports and 'example-catalog' not in imports
assert 'shelves.filter { $0.id != "sidex-examples" }' in model
assert 'CatalogImport.userShelves(savedShelves)' in state
assert 'store.set(updated,forKey:Self.shelvesKey)' in state
assert 'removeObject' not in state
assert not re.search(r'https://[^" ]+\.(?:mp4|m3u8)', '\n'.join(p.read_text() for p in app.glob('*.swift')),re.I)
print('0.8.1 build 25: bundled catalog, stream links and migration verified.')
