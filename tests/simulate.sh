#!/bin/bash
# Walks through the app in a simulator (iPhone Duo when this Xcode has one). Screenshots go to out/shots.
mkdir -p out/shots
python3 tests/fake_imap.py > out/imap.log 2>&1 & M=$!
xcrun simctl list devices available > out/sims.txt
D=$( (grep "iPhone Duo" out/sims.txt; grep -E "iPhone 1[78] Pro \(" out/sims.txt | tail -1; grep iPhone out/sims.txt) | head -1 | grep -oE "[0-9A-F-]{36}")
if [ -z "$D" ]; then
  T=$(xcrun simctl list devicetypes | grep -E "iPhone Duo|iPhone 1[78] Pro \(" | sort | head -1 | grep -oE "com\.apple[^)]*"); R=$(xcrun simctl list runtimes | grep -oE "com\.apple\S*iOS\S*" | tail -1)
  D=$(xcrun simctl create ReupTest "$T" "$R")
fi
grep "$D" out/sims.txt; xcrun simctl boot "$D"; xcrun simctl bootstatus "$D" > /dev/null
xcodebuild test -project Reup.xcodeproj -scheme Reup -destination "id=$D" -derivedDataPath simbuild -resultBundlePath out/t.xcresult CODE_SIGN_IDENTITY=- > out/test.log 2>&1; R=$?
for n in 1 3; do xcrun simctl io "$D" screenshot --display=$n "out/shots/display$n.png" > /dev/null 2>&1; done
grep -E "error:|Test Case|^SEE|live card|^icon" out/test.log | cut -c1-900 | head -40
echo "App log:"; xcrun simctl spawn "$D" log show --last 6m --style compact --predicate 'subsystem == "com.reup.app" OR (eventMessage CONTAINS "com.reup.app" AND (eventMessage CONTAINS[c] "activity" OR eventMessage CONTAINS[c] "suspend") AND messageType >= 16)' 2>/dev/null | cut -c1-330 | tail -45
xcrun xcresulttool export attachments --path out/t.xcresult --output-path out/shots > /dev/null; rm -rf out/t.xcresult
echo "What the app sent to the mailbox:"; cut -c10- out/imap.log | sed -E "s/FETCH [0-9,]+/FETCH n/;s/UID [0-9]+:/UID n:/" | sort | uniq -c; echo "Around each new email (seconds):"; grep -A6 "ARRIVED" out/imap.log
python3 - <<'P'
import json,os
p='out/shots/manifest.json'
if os.path.exists(p):
    for t in json.load(open(p)):
        for a in t.get('attachments',[]):
            f='out/shots/'+a['exportedFileName']
            if os.path.exists(f):os.rename(f,'out/shots/'+a['suggestedHumanReadableName'].split('_')[0]+os.path.splitext(f)[1])
P
echo "On screen:"; swift tests/ocr.swift $(ls out/shots/*.png | sort -V); kill $M; exit $R
