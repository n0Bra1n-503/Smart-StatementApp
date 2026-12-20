#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
project="$(mktemp -d)"
trap 'rm -r "$project"' EXIT
flutter create --platforms=ios --org com.smartstatement --project-name smart_statement "$project"
if [ ! -d ios ]; then
  mv "$project/ios" ios
fi
cp native/AppDelegate.swift ios/Runner/AppDelegate.swift
plist=ios/Runner/Info.plist
/usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName Smart Statement" "$plist"
for key in UIFileSharingEnabled LSSupportsOpeningDocumentsInPlace; do
  /usr/libexec/PlistBuddy -c "Set :$key true" "$plist" 2>/dev/null ||
    /usr/libexec/PlistBuddy -c "Add :$key bool true" "$plist"
done
flutter pub get
