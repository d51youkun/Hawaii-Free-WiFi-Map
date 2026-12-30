from pathlib import Path
def uid(i):return f'{i:024X}'
files=sorted(Path('App').glob('*.swift'))+sorted(Path('App/Data').glob('*.json'))+sorted(Path('App').glob('*.xcassets'))
lines=[]
def put(i,s):lines.append(uid(i)+' = { '+s+' };')
def refs(ids):return '('+','.join(uid(i) for i in ids)+')'
for i,f in enumerate(files):
 t='sourcecode.swift' if f.suffix=='.swift' else 'folder.assetcatalog' if f.suffix=='.xcassets' else 'text.json'
 put(100+i,f'isa = PBXFileReference; lastKnownFileType = {t}; path = "{f}"; sourceTree = "<group>";')
 put(200+i,f'isa = PBXBuildFile; fileRef = {uid(100+i)};')
put(1,f'isa = PBXProject; buildConfigurationList = {uid(7)}; compatibilityVersion = "Xcode 14.0"; developmentRegion = ja; knownRegions = (ja,Base); mainGroup = {uid(3)}; productRefGroup = {uid(4)}; targets = ({uid(2)});')
put(2,f'isa = PBXNativeTarget; buildConfigurationList = {uid(8)}; buildPhases = ({uid(5)},{uid(6)}); buildRules = (); dependencies = (); name = Hawaii; productName = Hawaii; productReference = {uid(9)}; productType = "com.apple.product-type.application";')
put(3,f'isa = PBXGroup; children = {refs([100+i for i in range(len(files))]+[4])}; sourceTree = "<group>";')
put(4,f'isa = PBXGroup; children = ({uid(9)}); name = Products; sourceTree = "<group>";')
put(9,'isa = PBXFileReference; explicitFileType = wrapper.application; path = Hawaii.app; sourceTree = BUILT_PRODUCTS_DIR;')
for i,t,ext in [(5,'Sources','.swift'),(6,'Resources','.json')]:
 put(i,f'isa = PBX{t}BuildPhase; buildActionMask = 2147483647; files = {refs([200+j for j,f in enumerate(files) if f.suffix==ext or (i==6 and f.suffix=='.xcassets')])}; runOnlyForDeploymentPostprocessing = 0;')
for i in (7,8):
 put(i,f'isa = XCConfigurationList; buildConfigurations = ({uid(i*2)},{uid(i*2+1)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
 for j,name in enumerate(['Debug','Release']):
  settings='SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SWIFT_VERSION = 5.0; CLANG_ENABLE_MODULES = YES;' if i==7 else '''ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; PRODUCT_NAME = Hawaii; PRODUCT_BUNDLE_IDENTIFIER = org.islandatlas.HawaiiFreeWiFi; TARGETED_DEVICE_FAMILY = 2; SUPPORTS_MACCATALYST = NO; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; INFOPLIST_FILE = Info.plist; CODE_SIGN_STYLE = Automatic; REPOSITORY = "d51youkun/Hawaii-Free-WiFi-Map";'''
  put(i*2+j,'isa = XCBuildConfiguration; name = '+name+'; buildSettings = { '+settings+' };')
Path('Hawaii.xcodeproj/project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(lines)+'\n}; rootObject = '+uid(1)+'; }')
import plistlib
Path('Info.plist').write_bytes(plistlib.dumps(dict(CFBundleName='Hawaii',CFBundleDisplayName='Hawaii Free Wi-Fi Map',CFBundleExecutable='$(EXECUTABLE_NAME)',CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)',CFBundlePackageType='APPL',CFBundleVersion='2',CFBundleShortVersionString='1.1.0',CFBundleDevelopmentRegion='ja',Repository='$(REPOSITORY)',NSLocationWhenInUseUsageDescription='現在地の表示と経路案内に使います。',NSMotionUsageDescription='測位中断時に歩数から移動を推定します。',UILaunchScreen={},UISupportedInterfaceOrientations=['UIInterfaceOrientation'+v for v in ('Portrait','PortraitUpsideDown','LandscapeLeft','LandscapeRight')])))
