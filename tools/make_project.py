# Writes Reup.xcodeproj. Run after adding a source file: python3 tools/make_project.py
import hashlib,os
V,B='5.5','10'
# The keyboard's themes come straight from the page, so both always match.
import re
_h=open('index.html').read();_t=_h[_h.index('const T={'):_h.index('const LT={')];_l=re.search(r'const LT=\{([^}]*)\}',_h)[1]
_a=re.findall(r"(\w+):\['([^']+)',((?:'#[0-9a-f]+',?)+)\]",_t);assert len(_a)>=21
open('ReupKeys/Themes.swift','w').write('// Written by tools/make_project.py from index.html.\nstruct Theme { let key: String; let name: String; let c: [String]; let light: Bool }\nenum Themes {\n    static let all: [Theme] = [\n'+''.join(f'        Theme(key: "{k}", name: "{n}", c: [{c.replace(chr(39),chr(34)).replace(",",", ")}], light: {str(k+":" in _l).lower()}),\n' for k,n,c in _a)+'    ]\n}\n')
o={}
def uid(k): return hashlib.md5(k.encode()).hexdigest()[:24].upper()
def q(v,ind=3):
    t='\t'*ind
    if isinstance(v,dict): return '{\n'+''.join(f'{t}\t{k} = {q(x,ind+1)};\n' for k,x in v.items())+t+'}'
    if isinstance(v,list): return '(\n'+''.join(f'{t}\t{q(x,ind+1)},\n' for x in v)+t+')'
    v=str(v); return v if v and all(c.isalnum() or c in '_./' for c in v) else '"'+v.replace('"','\\"')+'"'
def add(k,**d): o[uid(k)]=d; return uid(k)
KIND={'.swift':'sourcecode.swift','.xcassets':'folder.assetcatalog','.html':'text.html','.js':'sourcecode.javascript','.plist':'text.plist.xml'}
def ref(p):
    e=os.path.splitext(p)[1]; assert os.path.exists(p),p
    return add('f'+p,isa='PBXFileReference',lastKnownFileType=KIND.get(e,'folder'),path=p,name=os.path.basename(p),sourceTree='SOURCE_ROOT')
def bf(t,p): return add('b'+t+p,isa='PBXBuildFile',fileRef=ref(p))
T={'Reup':dict(src=['Reup/ReupApp.swift','Reup/WebScreen.swift','Reup/Engine.swift','Reup/Hub.swift','Reup/Watch.swift','Reup/Online.swift','Reup/Push.swift','Reup/Mail.swift','Shared/ReupActivity.swift','Shared/KeySet.swift'],res=['Reup/Assets.xcassets','index.html','core.js','icons'],type='com.apple.product-type.application',ext='app',ft='wrapper.application'),
'ReupLive':dict(src=['ReupLive/ReupLive.swift','Shared/ReupActivity.swift'],res=['ReupLive/Assets.xcassets'],type='com.apple.product-type.app-extension',ext='appex',ft='wrapper.app-extension'),
'ReupKeys':dict(src=['ReupKeys/Keyboard.swift','ReupKeys/Parts.swift','ReupKeys/Look.swift','ReupKeys/Themes.swift','Shared/KeySet.swift'],res=[],type='com.apple.product-type.app-extension',ext='appex',ft='wrapper.app-extension'),
'ReupUITests':dict(src=['ReupUITests/ReupUITests.swift'],res=[],type='com.apple.product-type.bundle.ui-testing',ext='xctest',ft='wrapper.cfbundle')}
S={'Reup':{'ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS':'YES','ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME':'AccentColor','INFOPLIST_FILE':'Reup/Info.plist','PRODUCT_BUNDLE_IDENTIFIER':'com.reup.app','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks']},
'ReupLive':{'INFOPLIST_FILE':'ReupLive/Info.plist','PRODUCT_BUNDLE_IDENTIFIER':'com.reup.app.live','SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks','@executable_path/../../Frameworks']},
'ReupKeys':{'INFOPLIST_FILE':'ReupKeys/Info.plist','PRODUCT_BUNDLE_IDENTIFIER':'com.reup.app.keys','SKIP_INSTALL':'YES','APPLICATION_EXTENSION_API_ONLY':'YES','LD_RUNPATH_SEARCH_PATHS':['$(inherited)','@executable_path/Frameworks','@executable_path/../../Frameworks']},
'ReupUITests':{'GENERATE_INFOPLIST_FILE':'YES','PRODUCT_BUNDLE_IDENTIFIER':'com.reup.app.uitests','TEST_TARGET_NAME':'Reup'}}
def cfg(k,rel,dbg):
    ids=[add(f'c{k}{n}',isa='XCBuildConfiguration',buildSettings=s,name=n) for n,s in(('Debug',dbg),('Release',rel))]
    return add('cl'+k,isa='XCConfigurationList',buildConfigurations=ids,defaultConfigurationIsVisible=0,defaultConfigurationName='Release')
proj=uid('project');targets=[];prods=[]
def dep(a,b):
    px=add('px'+a+b,isa='PBXContainerItemProxy',containerPortal=proj,proxyType=1,remoteGlobalIDString=uid('t'+b),remoteInfo=b)
    return add('d'+a+b,isa='PBXTargetDependency',target=uid('t'+b),targetProxy=px)
for n,t in T.items():
    pr=add('p'+n,isa='PBXFileReference',explicitFileType=t['ft'],includeInIndex=0,path=f"{n}.{t['ext']}",sourceTree='BUILT_PRODUCTS_DIR');prods.append(pr)
    ph=[add('s'+n,isa='PBXSourcesBuildPhase',buildActionMask=2147483647,files=[bf(n,p) for p in t['src']],runOnlyForDeploymentPostprocessing=0),
        add('w'+n,isa='PBXFrameworksBuildPhase',buildActionMask=2147483647,files=[],runOnlyForDeploymentPostprocessing=0),
        add('r'+n,isa='PBXResourcesBuildPhase',buildActionMask=2147483647,files=[bf(n,p) for p in t['res']],runOnlyForDeploymentPostprocessing=0)]
    deps=[]
    if n=='Reup':
        e=[add('embed'+x,isa='PBXBuildFile',fileRef=uid('p'+x),settings={'ATTRIBUTES':['RemoveHeadersOnCopy']}) for x in('ReupLive','ReupKeys')]
        ph.append(add('eReup',isa='PBXCopyFilesBuildPhase',buildActionMask=2147483647,dstPath='',dstSubfolderSpec=13,files=e,name='Embed Foundation Extensions',runOnlyForDeploymentPostprocessing=0));deps=[dep('Reup','ReupLive'),dep('Reup','ReupKeys')]
    if n=='ReupUITests':deps=[dep('ReupUITests','Reup')]
    b={'CODE_SIGN_STYLE':'Automatic','PRODUCT_NAME':'$(TARGET_NAME)','TARGETED_DEVICE_FAMILY':'1,2',**S[n]}
    targets.append(add('t'+n,isa='PBXNativeTarget',buildConfigurationList=cfg(n,b,b),buildPhases=ph,buildRules=[],dependencies=deps,name=n,productName=n,productReference=pr,productType=t['type']))
base={'ALWAYS_SEARCH_USER_PATHS':'NO','CLANG_ENABLE_MODULES':'YES','CURRENT_PROJECT_VERSION':B,'MARKETING_VERSION':V,'IPHONEOS_DEPLOYMENT_TARGET':'27.0','SDKROOT':'iphoneos','SWIFT_VERSION':'5.0','GENERATE_INFOPLIST_FILE':'NO','ENABLE_USER_SCRIPT_SANDBOXING':'YES'}
files=sorted({p for t in T.values() for p in t['src']+t['res']}|{'Reup/Info.plist','ReupLive/Info.plist','ReupKeys/Info.plist'})
g=add('prods',isa='PBXGroup',children=prods,name='Products',sourceTree='<group>')
main=add('main',isa='PBXGroup',children=[ref(p) for p in files]+[g],sourceTree='<group>')
o[proj]=dict(isa='PBXProject',attributes={'BuildIndependentTargetsInParallel':1,'LastUpgradeCheck':2600},buildConfigurationList=cfg('proj',{**base,'SWIFT_COMPILATION_MODE':'wholemodule','SWIFT_OPTIMIZATION_LEVEL':'-O','VALIDATE_PRODUCT':'YES'},{**base,'ONLY_ACTIVE_ARCH':'YES','ENABLE_TESTABILITY':'YES','SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG','SWIFT_OPTIMIZATION_LEVEL':'-Onone','GCC_OPTIMIZATION_LEVEL':0}),compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings=0,knownRegions=['en','Base'],mainGroup=main,productRefGroup=g,projectDirPath='',projectRoot='',targets=targets)
os.makedirs('Reup.xcodeproj/xcshareddata/xcschemes',exist_ok=True)
open('Reup.xcodeproj/project.pbxproj','w').write('// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n'+''.join(f'\t\t{k} = {q(v,2)};\n' for k,v in sorted(o.items(),key=lambda x:x[1]['isa']))+f'\t}};\n\trootObject = {proj};\n}}\n')
br=lambda n:f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("t"+n)}" BuildableName="{n}.{T[n]["ext"]}" BlueprintName="{n}" ReferencedContainer="container:Reup.xcodeproj"/>'
open('Reup.xcodeproj/xcshareddata/xcschemes/Reup.xcscheme','w').write(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{br('Reup')}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{br('ReupUITests')}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{br('Reup')}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
