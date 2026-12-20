#!/usr/bin/env bash
# Merges a prebuilt JS bundle directory into a compiled Release-iphoneos *.app, updates
# Info.plist, packages an unsigned Payload/*.app IPA, and verifies iOS 17 metadata.
set -euo pipefail

products_dir=${1:?usage: package-ios17-ipa.sh <products-dir> <bundle-dir> <output-ipa>}
bundle_dir=${2:?usage: package-ios17-ipa.sh <products-dir> <bundle-dir> <output-ipa>}
output_ipa=${3:?usage: package-ios17-ipa.sh <products-dir> <bundle-dir> <output-ipa>}

app=$(find "$products_dir" -maxdepth 1 -name '*.app' | head -1)
[ -n "$app" ] || { echo "::error::the saved native app is missing in $products_dir"; exit 1; }
[ -f "$bundle_dir/main.jsbundle" ] || { echo "::error::missing $bundle_dir/main.jsbundle"; exit 1; }

rm -rf "$app/assets" "$app/main.jsbundle"
cp "$bundle_dir/main.jsbundle" "$app/main.jsbundle"
if [ -d "$bundle_dir/assets" ]; then
  cp -R "$bundle_dir/assets" "$app/assets"
fi
if [ -f "$bundle_dir/EXConstants.bundle/app.config" ]; then
  mkdir -p "$app/EXConstants.bundle"
  cp "$bundle_dir/EXConstants.bundle/app.config" "$app/EXConstants.bundle/app.config"
fi

python3 - "$app/Info.plist" <<'EOF'
import os, plistlib, sys
path = sys.argv[1]
with open(path, "rb") as f:
    info = plistlib.load(f)
version = os.environ["T3CODE_MOBILE_VERSION"]
if info["CFBundleShortVersionString"] != version:
    info["CFBundleShortVersionString"] = version
    with open(path, "wb") as f:
        plistlib.dump(info, f)
EOF

read -r min_os short_version bundle_id < <(python3 - "$app/Info.plist" <<'EOF'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
print(info["MinimumOSVersion"], info["CFBundleShortVersionString"], info["CFBundleIdentifier"])
EOF
)
echo "bundle $bundle_id, version $short_version, minimum iOS $min_os"
[ "$min_os" = "17.0" ] || { echo "::error::MinimumOSVersion is $min_os, expected 17.0"; exit 1; }
[ "$short_version" = "$T3CODE_MOBILE_VERSION" ] \
  || { echo "::error::app version $short_version, expected $T3CODE_MOBILE_VERSION"; exit 1; }

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
cp -R "$app" "$stage/Payload/"
(cd "$stage" && zip -qry "$output_ipa" Payload)
unzip -l "$output_ipa" | grep -q 'Payload/[^/]*\.app/Info.plist' \
  || { echo "::error::$output_ipa has no Payload/*.app/Info.plist"; exit 1; }
ls -lh "$output_ipa"
