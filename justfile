# Snip — build and release
# Usage: just <command>

default:
    @just --list

# Build build/Snip.app for local use (ad-hoc signed)
build:
    ./scripts/bundle.sh

# Build and install the "git snip" command for this build
install: build
    build/Snip.app/Contents/MacOS/Snip --install

# Redraw Resources/AppIcon.{png,icns}
icon:
    ./scripts/make-icon.sh

# Store notarization credentials in the keychain (once)
notary-setup:
    xcrun notarytool store-credentials snip

# Build, sign, notarize and zip the tagged commit
release tag:
    ./scripts/release.sh {{tag}}

# Push the tag and create the GitHub release with the notarized zip
publish tag:
    git push origin main {{tag}}
    gh release create {{tag}} "build/release/Snip-$(echo {{tag}} | sed 's/^v//').zip" --title "Snip {{tag}}" --generate-notes
