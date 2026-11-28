#!/bin/bash
# Builds, signs, notarizes and publishes a RackGlance release from this Mac.
#
#   ./scripts/release.sh v0.1.0
#
# codesign uses the Developer ID key already in your keychain; notarization uses the
# App Store Connect API key in ~/.appstoreconnect/private_keys. The issuer ID comes from
# $ASC_ISSUER_ID or ~/.appstoreconnect/issuer_id and stays out of this public repo.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:-}"
[ -n "$TAG" ] || { echo "usage: $0 vX.Y.Z" >&2; exit 2; }
VERSION="${TAG#v}"
REPO=mcpeixoto/RackGlance
step() { printf "\n\033[1m▸ %s\033[0m\n" "$1"; }
fail() { printf "\033[31m✗ %s\033[0m\n" "$1" >&2; exit 1; }

IDENTITY=$(security find-identity -v -p codesigning \
  | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)".*/\1/')
[ -n "$IDENTITY" ] || fail "No 'Developer ID Application' identity in your keychain."
TEAM=$(printf '%s' "$IDENTITY" | sed -E 's/.*\(([A-Z0-9]+)\)$/\1/')
ASC_KEY=$(ls -t "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -1 || true)
[ -n "$ASC_KEY" ] || fail "No App Store Connect key in ~/.appstoreconnect/private_keys/."
ASC_KEY_ID=$(basename "$ASC_KEY" .p8 | sed 's/^AuthKey_//')
ASC_ISSUER_ID="${ASC_ISSUER_ID:-$(cat "$HOME/.appstoreconnect/issuer_id" 2>/dev/null || true)}"
[ -n "$ASC_ISSUER_ID" ] || fail "No issuer ID in \$ASC_ISSUER_ID or ~/.appstoreconnect/issuer_id."

git fetch --quiet --tags origin
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || fail "Tag $TAG does not exist. Push it first."
WORK=$(mktemp -d)
trap 'git worktree remove --force "$WORK/src" >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
git worktree add --quiet --detach "$WORK/src" "$TAG"
cd "$WORK/src"
grep -q "MARKETING_VERSION: \"$VERSION\"" project.yml || fail "Tag $TAG but project.yml has another MARKETING_VERSION."

step "Building and signing"
xcodegen generate >/dev/null
xcodebuild -project RackGlance.xcodeproj -scheme RackGlance -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$WORK/dd" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$IDENTITY" DEVELOPMENT_TEAM="$TEAM" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS=--timestamp ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build -quiet
APP="$WORK/dd/Build/Products/Release/RackGlance.app"
codesign --verify --strict --deep "$APP"
# Notarization rejects get-task-allow, which Xcode injects unless told not to.
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  fail "Build carries get-task-allow; notarization would reject it."
fi

step "Notarizing"
ditto -c -k --keepParent "$APP" "$WORK/notarize.zip"
# notarytool exits 0 even when the submission is Invalid, so read the verdict.
NOTARY_OUT=$(xcrun notarytool submit "$WORK/notarize.zip" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" \
  --issuer "$ASC_ISSUER_ID" --wait --timeout 30m 2>&1) || true
echo "$NOTARY_OUT"
if ! printf '%s\n' "$NOTARY_OUT" | grep -q 'status: Accepted'; then
  ID=$(printf '%s\n' "$NOTARY_OUT" | awk '/^  id:/{print $2; exit}')
  [ -n "$ID" ] && xcrun notarytool log "$ID" --key "$ASC_KEY" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" || true
  fail "Notarization was not accepted."
fi
xcrun stapler staple "$APP"
spctl -a -vv -t exec "$APP"

step "Packaging"
DIST="$OLDPWD/dist"; mkdir -p "$DIST"
ditto -c -k --keepParent "$APP" "$DIST/RackGlance-$VERSION.zip"
STAGE="$WORK/dmg"; mkdir -p "$STAGE"; cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "RackGlance $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DIST/RackGlance-$VERSION.dmg"
codesign --sign "$IDENTITY" --timestamp "$DIST/RackGlance-$VERSION.dmg"
(cd "$DIST" && shasum -a 256 "RackGlance-$VERSION.zip" "RackGlance-$VERSION.dmg" > SHA256SUMS.txt && cat SHA256SUMS.txt)

step "Publishing"
NOTES="$WORK/notes.md"
{
  echo "RackGlance $VERSION for macOS 14+ (Apple Silicon and Intel)."
  echo
  echo "Download \`RackGlance-$VERSION.dmg\`, drag RackGlance to Applications, open it."
  echo "Signed with a Developer ID and notarized by Apple."
  if [ -f CHANGELOG.md ]; then echo; echo "### Changes"; echo; awk '/^## /{ if (seen) exit; seen=1; next } seen' CHANGELOG.md; fi
} > "$NOTES"
if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
  gh release upload "$TAG" "$DIST"/RackGlance-"$VERSION".* "$DIST/SHA256SUMS.txt" --repo "$REPO" --clobber
else
  gh release create "$TAG" "$DIST"/RackGlance-"$VERSION".* "$DIST/SHA256SUMS.txt" --repo "$REPO" --title "RackGlance $VERSION" --notes-file "$NOTES"
fi
echo "done: https://github.com/$REPO/releases/tag/$TAG"
