#!/bin/zsh
# Regenerates Zephyr's screenshots, light and dark, on the iPhone, the iPad
# and the Mac.
#
#   Scripts/screenshots.sh [-o <folder>] [--no-build] [--install] [iphone] [ipad] [macos]
#
# Each run builds the app and launches it in screenshot mode
# (Zephyr/ScreenshotMode.swift): signed in to Skylark Weather, an invented
# organization served from the app itself by ZulipDemo
# (Packages/ZulipKit/Sources/ZulipDemo), with generated avatars, a clock
# frozen at 9:41 on Tuesday 17 November 2026, no tips and no network. It
# captures every shot below in both appearances. With --install the images
# go into docs/screenshots/ as AVIF, where README.md (Zephyr's web page)
# shows them. Scripts/screenshots/kit.sh has the rest: the options, where
# files go, and what the Mac shots need.
#
# Every shot the page shows is made here; none is kept by hand. The tvOS
# monitor app isn't on the page, so it has no shots.
set -euo pipefail
cd "${0:A:h}/.."

APP=Zephyr
PLATFORMS=(iphone ipad macos)
source Scripts/screenshots/kit.sh
kit_start "$@"

APPEARANCES=(light dark)
BUNDLE_ID=com.twarge.zephyr
DERIVED=build/ScreenshotsDerivedData
IPHONE="iPhone 17 Pro"                    # 1206x2622, the App Store's 6.3-inch size
IPAD="iPad Pro 13-inch (M5)"              # 2064x2752, the App Store's 13-inch size
NOW=2026-11-17T09:41:00-05:00             # DemoRealm.referenceDate: the demo's "now"

# shot name : screen (-ScreenshotView), per platform. The names are the
# ones README.md shows; an empty name is the platform's main shot.
IPHONE_SHOTS=("Nav:sidebar" "Combined:combined" "Channel:topic")
IPAD_SHOTS=("Combined:combined" "Channels:channels" "Search1:filter" "Search2:search")
MAC_SHOTS=(":combined")

# The same dictionary order every launch (the search field's suggestions
# come from dictionaries), in the simulator's apps.
export SIMCTL_CHILD_SWIFT_DETERMINISTIC_HASHING=1

# US English and a 12-hour clock, whoever runs it.
shot_arguments() {  # screen
    print -rl -- -ScreenshotMode YES -ScreenshotNow $NOW -ScreenshotView "$1" \
        -AppleLanguages "(en)" -AppleLocale en_US -AppleICUForce24HourTime NO
}

# The status bar's clock (an iPad shows the date beside it) at 9:41 on the
# demo's day, in this Mac's zone, which is the simulator's. simctl takes
# only this spelling: fractional seconds and a zone with a colon.
status_time=$(date -j -f %Y-%m-%dT%H:%M:%S 2026-11-17T09:41:00 +%Y-%m-%dT%H:%M:%S.000%z \
    | sed -E 's/([0-9]{2})$/:\1/')

# sim_shots <platform> <device type> <shot entries...>
sim_shots() {
    local platform=$1 type=$2; shift 2
    local -a shots=("$@")
    kit_step "Preparing $APP Screenshots ($type)"
    local udid=$(kit_sim "$type")
    xcrun simctl status_bar $udid override --time "$status_time"
    kit_sim_install $udid $DERIVED/Build/Products/Debug-iphonesimulator/Zephyr.app
    local data=$(kit_sim_data $udid $BUNDLE_ID)
    local look entry name screen
    for look in $APPEARANCES; do
        # With the app closed, and time to settle: an app launched straight
        # after the switch can come up black.
        xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
        kit_sim_appearance $udid $look
        sleep 8
        for entry in $shots; do
            IFS=: read -r name screen <<< "$entry"
            kit_step "$platform $look ${name:-main}"
            # No restored scene: each shot opens as a fresh launch would.
            xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
            rm -rf "$data/Library/Saved Application State"
            KIT_SETTLE_DELAY=6 kit_sim_shot $udid $BUNDLE_ID "$(kit_name $platform "$name" $look)" "$type" -- \
                "${(@f)$(shot_arguments "$screen")}"
        done
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    kit_sim_appearance $udid light
    xcrun simctl shutdown $udid 2>/dev/null || true
}

if kit_wants iphone || kit_wants ipad; then
    if (( KIT_BUILD )); then
        kit_step "Building for the iOS Simulator"
        xcodebuild -project Zephyr.xcodeproj -scheme Zephyr -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath $DERIVED -quiet build
    fi
    kit_wants iphone && sim_shots iPhone "$IPHONE" $IPHONE_SHOTS
    kit_wants ipad && sim_shots iPad "$IPAD" $IPAD_SHOTS
fi

if kit_wants macos; then
    if (( KIT_BUILD )); then
        kit_step "Building for macOS"
        xcodebuild -project Zephyr.xcodeproj -scheme Zephyr -configuration Debug -destination platform=macOS \
            -derivedDataPath $DERIVED CODE_SIGNING_ALLOWED=NO -quiet build
    fi
    app=$(kit_mac_copy $DERIVED/Build/Products/Debug/Zephyr.app $BUNDLE_ID.screenshots)
    # The kit's lock, taken here at the top level: kit_mac_lock sets its
    # release trap inside a function, where zsh runs it as the function
    # returns. Other apps' screenshot runs wait for it to go.
    until mkdir "$KIT_LOCK" 2>/dev/null; do
        holder=$(cat "$KIT_LOCK/pid" 2>/dev/null || true)
        if [[ -n $holder ]] && ! kill -0 $holder 2>/dev/null; then
            rm -rf "$KIT_LOCK"
            continue
        fi
        kit_step "Waiting for another app's screenshots to finish with the Mac"
        sleep 5
    done
    print $$ > "$KIT_LOCK/pid"
    KIT_HAS_LOCK=1
    trap 'rm -rf "$KIT_LOCK"' EXIT INT TERM
    # A locked screen puts the login window in front, and every capture
    # would be thrown away as "not in front".
    if [[ $(lsappinfo info -only name "$(lsappinfo front)") == *loginwindow* ]]; then
        kit_fail "the Mac's screen is locked: unlock it and run again with macos"
    fi
    for look in $APPEARANCES; do
        for entry in $MAC_SHOTS; do
            IFS=: read -r name screen <<< "$entry"
            kit_step "macOS $look ${name:-main}"
            # pipefail off: kit_mac_shot's `pgrep | head` fails while the
            # app is still starting.
            set +o pipefail
            KIT_SETTLE_DELAY=8 kit_mac_shot "$app" "$(kit_name macOS "$name" $look)" -- \
                "${(@f)$(shot_arguments "$screen")}" \
                -ScreenshotWindow 1100x760 -ScreenshotAppearance $look
            set -o pipefail
        done
    done
fi

kit_finish
