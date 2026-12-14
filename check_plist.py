import plistlib, sys
for p in ['JiheDrive/Info.plist','JiheDriveWidget/Info.plist']:
    with open(p,'rb') as f: d=plistlib.load(f)
    print(p, d.get('CFBundleShortVersionString'), d.get('CFBundleVersion'), len(d.get('CFBundleDocumentTypes',[])))
