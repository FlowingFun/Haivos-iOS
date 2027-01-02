#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/screens
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
phones=[d for key,items in json.load(sys.stdin)["devices"].items() if "iOS" in key for d in items if d["name"].startswith("iPhone")]
print(next((d for d in phones if d["name"]=="iPhone 16"),phones[0])["udid"])')
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl boot "$device" || true
xcodebuild -quiet -project Haivos.xcodeproj -scheme Haivos -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/DerivedData COMPILER_INDEX_STORE_ENABLE=NO build
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time "9:41" --batteryLevel 100 || true
xcrun simctl install "$device" build/DerivedData/Build/Products/Debug-iphonesimulator/Haivos.app
container=$(xcrun simctl get_app_container "$device" app.haivos.ios data)
pages=(launch login register loginKeyboard registerKeyboard home avatar picker havi haviChat agent quote tools keyboard homeKeyboard office
       preferences projects directory reading devices models haviReduced search selection largeType dark pickerDark launchDark composeDark loginDark long haviDark toolsDark agentDark preferencesDark officeDark)
if [[ "${1:-}" = --sweep ]]; then
    # Let the simulator finish its first-use keyboard tutorial before the invitation field.
    pages=(launch login register loginKeyboard home homeKeyboard registerKeyboard cardColors homeOpen sidebar sidebarAccent
           tools toolsFull typedHome inputRefold computer computerOpen computerDraft computerLongDraft computerDismissed
           agent agentOpen activityOpen haviThread answerHavi answerCalc answerCompare answerFlow richReply questions
           haviWorking haviWaiting haviActivity preferences preferencesGeneral preferencesSearch profile usage
           reading memories projects library schedule models extensions
           homeLarge toolsLarge computerLarge preferencesLarge questionsLarge haviWorkingLarge
           launchDark loginDark registerDark dark homeOpenDark sidebarDark sidebarAccentDark toolsDark composeDark
           computerDark computerDraftDark preferencesDark preferencesColorsDark profileDark usageDark
           readingDark memoriesDark projectsDark libraryDark scheduleDark modelsDark extensionsDark
           haviThreadDark haviReplyDark haviActivityDark answerHaviDark agentDark activityOpenDark richReplyDark questionsDark)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(avatar cardColors toolsAvatar toolsFull haviThread haviWorking typedHome inputRefold computer computerDismissed
               agentOpen answerCompare questions login register profile preferences preferencesLarge sidebarAccent sendAccent
               loginDark registerDark composeDark toolsDark preferencesColorsDark questionsDark sidebarAccentDark)
    fi
elif [[ "${1:-}" = --island ]]; then
    pages=(cardColors homeOpen typedHome homeKeyboard computer computerDraft haviThread haviWorking haviWaiting haviWorkingLarge haviStatusMotion homeOpenDark haviReplyDark)
elif [[ "${1:-}" = --answers ]]; then
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(fileReview activityOpenDiff answerHaviGDP answerHavi answerHaviDark answerHaviLarge answerCompare answerCalc sidebarProbe sidebarMotion)
    else
        pages=(fileReview activityOpenDiff questions questionsDark questionsLarge questionsPermission questionsPermissionDark answerHaviGDP answerHaviGDPDark answerHaviGDPLarge answerHavi answerHaviDark answerHaviLarge answerCompare answerCalc answerFlow answerProgram richReply sidebarProbe)
    fi
elif [[ "${1:-}" = --profile ]]; then
    pages=(preferences profile usage usageLarge usageEmpty profileDark usageDark)
elif [[ "${1:-}" = --havi ]]; then
    pages=(haviThread haviActivity haviThreadDark haviActivityDark haviHelloDark haviThreadLarge haviActivityLarge haviTopics haviReduced)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages+=(home homeKeyboard agentOpen preferences tools computerDraft dark agentDark preferencesDark toolsDark)
    fi
elif [[ "${1:-}" = --turns ]]; then
    pages=(home homeKeyboard flowStart flowStream flowDone flowMotion agentOpen activityOpen haviThread haviArrival historyAdded questionsPermission questionsPermissionDark)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(haviThread haviThreadLarge haviActivity haviHelloDark haviThreadDark haviActivityDark
               home homeKeyboard flowMotion agentOpen computerDraft tools preferences dark toolsDark)
    fi
elif [[ "${1:-}" = --gestures ]]; then
    pages=(home sidebarProbe stackProbe haviThread sidebarMotion sidebarMotionSlow
           stackCardsOne stackCardsTwo stackCardsMotion homeOpen homeLarge stackCardsDark homeOpenDark
           toolsFull toolsLibraryClock toolsExtensionModel pinnedComputer sidebarFull navigationMarks
           toolsFullDark sidebarFullDark navigationMarksDark)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages+=(typedHome inputRefold computerDismissed login search questions sidebarLarge)
    fi
elif [[ "${1:-}" = --settings ]]; then
    pages=(preferences preferencesLarge preferencesSearch preferencesGeneral preferencesAbout profile reading memories haviMemories
           tools computerOpen haviThread agentOpen preferencesDark preferencesColorsDark memoriesDark toolsDark stackProbe sidebarProbe)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(home haviThread preferences preferencesLarge preferencesGeneral profile homeKeyboard preferencesSearch
               questions computer sidebar sidebarFull sidebarLarge sidebarProbe sidebarMotion
               toolsFull toolsLibraryClock toolsExtensionModel pinnedComputer toolsFullDark sidebarFullDark
               preferencesDark profileDark questionsDark sidebarDark)
    fi
elif [[ "${1:-}" = --sessions ]]; then
    pages=(home homeKeyboard flowMotion flowStart flowStream flowDone agent agentOpen activityOpen haviReduced haviThread dark composeDark agentDark activityOpenDark haviThreadDark)
elif [[ "${1:-}" = --home ]]; then
    pages=(home homeOpen homeLarge tools toolsFull loginKeyboard homeKeyboard stopping agent questions dark homeOpenDark composeDark toolsDark agentDark questionsDark)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(cardColors avatar toolsAvatar haviThread typedHome inputRefold computer computerDismissed homeKeyboard stopping sendAccent dark toolsDark composeDark)
    fi
elif [[ "${1:-}" = --navigation ]]; then
    # The UI tests capture interactive states again. In a follow-up
    # review keep one static pass through the main destinations.
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        pages=(home homeOpen sidebar tools preferences haviThread haviTopics haviActivity
               loginKeyboard homeKeyboard preferencesSearch computerOpen computerFocus computerDraft
               flowStart flowStream flowDone agentOpen activityOpen questions richReply reading
               homeLarge toolsLarge preferencesLarge richReplyLarge computerLarge haviActivityLarge
               dark homeOpenDark sidebarDark toolsDark computerDraftDark preferencesDark haviThreadDark
               haviActivityDark richReplyDark questionsDark)
    else
    # Present the simulator's first-use keyboard tip before the settings search.
    pages=(home homeOpen sidebar tools preferences preferencesColors haviThread haviTopics haviActivity
           toolsPin toolsFull toolsReplace toolsUnpin pinnedComputer sidebarPin sidebarFull sidebarUnpin sidebarReplace
           login loginKeyboard homeKeyboard preferencesSearch stopping computerOpen computerFocus computerDraft computerDismissed
           flowStart flowDone agentOpen activityOpen questions dark composeDark sidebarDark sidebarFullDark toolsDark loginDark computerDraftDark
           preferencesDark haviThreadDark haviActivityDark)
    fi
elif [[ "${1:-}" = --review ]]; then
    # Keep related states on the same simulator and switch appearance only once.
    # Let the simulator present any first-use keyboard tips before editing a draft.
    pages=(computerLoading computer computerOpen computerLarge loginKeyboard computerFocus computerDraft computerDismissed
           search send stopExpanded compactDraft activityOpenDiff
           havi haviActivity haviActivityLarge tools toolsSearch projects library schedule extensions modelsOpen
           preferencesColors preferencesLarge register registerKeyboard
           computerDark computerOpenDark computerDraftDark toolsDark preferencesColorsDark richReplyDark sendDark)
elif [[ "${1:-}" = --pages ]]; then
    pages=(home homeOpen devices computer computerOpen computerDraft computerLarge computerLoading computerEmpty computerNoHost computerSearch
           activity activityOpen activityOpenDiff activityEmpty activityLarge activityApproval computerPair
           dark homeOpenDark computerDark computerOpenDark activityOpenDark activityDark haviDark haviActivityDark toolsDark
           havi haviLarge haviReduced haviActivity haviActivityLarge tools toolsLarge toolsSearch)
elif [[ "${1:-}" = --sidebar ]]; then
    # Let the simulator complete its first launch before measuring a new
    # process. Keep both appearances of the drawer ahead of keyboard scenes.
    pages=(home sidebarProbe homeOpen homeLarge sidebar sidebarAccent sidebarMotion sidebarMotionSlow sidebarLarge
           dark homeOpenDark sidebarDark sidebarAccentDark composeDark homeLoadingDark toolsDark loginDark computerDark
           sendAccent homeKeyboard tools toolsLarge toolsSearch login profile haviChat computer preferences reading directory richReply)
elif [[ "${1:-}" = --chat ]]; then
    pages=(flowStart flowStream flowDone streamPreview richReply richReplyLarge historyStart historyAdded activityOpen send stopping dark richReplyDark activityOpenDark sendDark)
elif [[ "${1:-}" = --layout ]]; then
    pages=(home tools computer directory projects office library schedule preferences preferencesColors haviMemories reading models modelsOpen memories extensions extensionsLarge picker approval activityOpen haviReduced haviChat dark computerDark toolsDark preferencesDark preferencesColorsDark memoriesDark extensionsDark activityOpenDark)
elif [[ "${1:-}" = --activity ]]; then
    pages=(home homeOpen sidebar homeKeyboard flowStart flowStream flowDone long historyStart historyAdded streamPreview activity activityOpen devices computer computerOpen computerLoading preferences projects directory agent office library schedule dark homeOpenDark sidebarDark activityOpenDark)
elif [[ "${1:-}" = --glass ]]; then
    pages=(home devices computer activity activityOpen tools projects office library schedule preferences preferencesColors memories login register haviReduced haviChat directory dark toolsDark activityDark activityOpenDark loginDark computerDark preferencesDark preferencesColorsDark memoriesDark)
elif [[ "${1:-}" = --sheets ]]; then
    pages=(search directory preferences preferencesSearch preferencesColors preferencesLarge avatar home tools picker approval agent
           compactDraft stopping emptyExpanded stopExpanded send access selection dark toolsDark preferencesDark preferencesColorsDark pickerDark sendDark agentDark)
elif [[ "${1:-}" = --essentials ]]; then
    pages=(launch login register loginKeyboard registerKeyboard home homeKeyboard havi tools agent keyboard quote search selection preferences office dark launchDark composeDark loginDark agentDark toolsDark preferencesDark officeDark haviDark)
fi
appearance=""
for page in "${pages[@]}"; do
    target=light
    if [[ "$page" = dark || "$page" = *Dark ]]; then target=dark; fi
    if [[ "$target" != "$appearance" ]]; then
        xcrun simctl ui "$device" appearance "$target"
        appearance="$target"
    fi
    echo "Rendering $page"
    ready="$container/Documents/ready-$page"
    rm -f "$ready" "$container/Documents/sidebar-frames.csv" "$container/Documents/sidebar-title.txt"
    accent=默认
    case "$page" in
        sendAccent|sidebarAccent) accent=松石青 ;;
        sidebarAccentDark) accent=鸢尾花紫 ;;
    esac
    rm -f "$container/Documents/motion-start" "$container/Documents/stack-done" "$container/Documents/sidebar-done" "$container/Documents/flow-done"
    # simctl can hang while replacing the previous app. Bound both launch
    # and readiness, keeping a diagnostic image even on the last attempt.
    marker="$ready"
    if [[ "$page" = stackProbe ]]; then marker="$container/Documents/stack-frames.csv"; fi
    if [[ "$page" = sidebarProbe ]]; then marker="$container/Documents/sidebar-frames.csv"; fi
    for attempt in 1 2; do
        rm -f "$marker"
        if SIMCTL_CHILD_GALLERY="$page" python3 - "$device" "$accent" <<'PYTHON'
import subprocess, sys
try:
    subprocess.run(["xcrun", "simctl", "launch", "--terminate-running-process", sys.argv[1], "app.haivos.ios",
                    "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN", "-appearance", "0", "-accent", sys.argv[2]],
                   timeout=90, check=True)
except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
    print(error, file=sys.stderr)
    sys.exit(1)
PYTHON
        then
            for n in {1..180}; do
                if test -f "$marker"; then break; fi
                sleep 1
            done
            if test -f "$marker"; then break; fi
        fi
        echo "::warning::No readiness signal for $page (attempt $attempt)"
        xcrun simctl io "$device" screenshot "build/screens/diagnostic-$page-$attempt.png" || true
    done
    test -f "$marker" || exit 1
    if [[ "$page" = stackProbe ]]; then
        grep -q '^fold-4,' "$marker" || exit 1
        cp "$marker" build/screens/
        continue
    fi
    if [[ "$page" = sidebarProbe ]]; then
        test -s "$marker" && grep -q '^dragClose-3,' "$marker" || exit 1
        cp "$marker" "$container/Documents/sidebar-viewport.txt" build/screens/
        awk '{print "Sidebar history top / maximum shift (pt) / prewarmed:", $1, $2, $3; ok=($1 > 180 && $2 <= 0.5)} END {exit !ok}' build/screens/sidebar-viewport.txt
        continue
    fi
    xcrun simctl io "$device" screenshot "build/screens/$page.png"
    if [[ "$page" = sidebar ]]; then
        cp "$container/Documents/sidebar-title.txt" build/screens/
        awk '{print "Sidebar title button (pt):", $1, $2; ok=($1 >= 120 && $1 <= 156 && $2 >= 16 && $2 < 35)} END {exit !ok}' build/screens/sidebar-title.txt
    fi
    if [[ "$page" = flowMotion || "$page" = haviArrival || "$page" = haviStatusMotion || "$page" = sidebarMotion* || "$page" = stackCardsMotion || ( "$page" = havi && "${1:-}" != --essentials && "${1:-}" != --navigation ) ]]; then
        movie=build/screens/havi-motion.mp4
        if [[ "$page" = haviArrival ]]; then movie=build/screens/havi-arrival.mp4; fi
        if [[ "$page" = haviStatusMotion ]]; then movie=build/screens/havi-status.mp4; fi
        if [[ "$page" = flowMotion ]]; then movie=build/screens/home-send.mp4; fi
        if [[ "$page" = sidebarMotion* ]]; then
            movie=build/screens/sidebar-motion.mp4
            if [[ "$page" = sidebarMotionSlow ]]; then movie=build/screens/sidebar-slow.mp4; fi
        fi
        marker="$container/Documents/sidebar-done"
        if [[ "$page" = stackCardsMotion ]]; then
            movie=build/screens/stack-motion.mp4
            marker="$container/Documents/stack-done"
        fi
        xcrun simctl io "$device" recordVideo --codec=h264 "$movie" >build/movie.log 2>&1 &
        video=$!
        # simctl can spend longer than the whole gesture sequence connecting
        # to the display. Wait for the recorder instead of racing its startup.
        for attempt in {1..90}; do
            if grep -q "Recording started" build/movie.log; then break; fi
            if ! kill -0 "$video" 2>/dev/null; then break; fi
            sleep 1
        done
        if ! grep -q "Recording started" build/movie.log; then
            kill -TERM "$video" 2>/dev/null || true
            wait "$video" || true
            cat build/movie.log
            exit 1
        fi
        sleep 1
        touch "$container/Documents/motion-start"
        if [[ "$page" = sidebarMotion* || "$page" = stackCardsMotion ]]; then
            for n in {1..120}; do
                if test -f "$marker"; then break; fi
                sleep 1
            done
        elif [[ "$page" = flowMotion ]]; then
            for n in {1..90}; do
                if test -f "$container/Documents/flow-done"; then break; fi
                sleep 1
            done
            sleep 2
            xcrun simctl io "$device" screenshot build/screens/flowRecorded.png
        else
            sleep 15
        fi
        # SIGINT flushes the H.264 stream. SIGTERM before the temporary file
        # is finalized leaves a zero-byte MP4 on busy simulator hosts.
        sleep 1
        kill -INT "$video" || true
        for attempt in {1..120}; do
            if ! kill -0 "$video" 2>/dev/null; then break; fi
            sleep 1
        done
        if kill -0 "$video" 2>/dev/null; then
            kill -TERM "$video" 2>/dev/null || true
            wait "$video" || true
            cat build/movie.log
            exit 1
        fi
        wait "$video" || cat build/movie.log
        test -s "$movie" || { cat build/movie.log; exit 1; }
        if [[ "$page" = flowMotion ]]; then
            test -f "$container/Documents/flow-done" || { echo 'Recording ended before the reply completed'; exit 1; }
        elif [[ "$page" = sidebarMotion* || "$page" = stackCardsMotion ]]; then
            test -f "$marker" || { cat build/movie.log; exit 1; }
        fi
    fi
done
if [[ "${1:-}" = --sidebar ]]; then
    swift scripts/CheckHome.swift build/screens/{home,homeKeyboard,homeLoadingDark,dark,composeDark,sidebar,sidebarDark,sidebarAccent,sidebarAccentDark,login,loginDark,profile,sendAccent,haviChat,computer}.png
fi
# Upload captured screens before spending time on XCTest. Pass the exact
# selection through a local file on the same runner, one argument per line.
run_checks() {
    if [[ "${PREVIEW_SPLIT_TESTS:-}" = 1 && -n "${GITHUB_OUTPUT:-}" ]]; then
        printf '%s\n' "$@" >build/navigation-args
        echo "device=$device" >>"$GITHUB_OUTPUT"
    else
        scripts/navigation-tests.sh "$device" "$@"
    fi
}

if [[ "${1:-}" = --sweep && "${PREVIEW_FOCUSED:-}" = true ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testSignInLayout \
        -only-testing:NavigationTests/NavigationTests/testRemoveImmediatelyAfterPin \
        -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove \
        -only-testing:NavigationTests/NavigationTests/testWorkspaceHeader \
        -only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity \
        -only-testing:NavigationTests/NavigationTests/testAnswerSelect \
        -only-testing:NavigationTests/NavigationTests/testQuestionQueue \
        -only-testing:NavigationTests/NavigationTests/testStableTurn \
        -only-testing:NavigationTests/NavigationTests/testFocusAndDismiss
elif [[ "${1:-}" = --sweep ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testSignInLayout \
        -only-testing:NavigationTests/NavigationTests/testFocusAndDismiss \
        -only-testing:NavigationTests/NavigationTests/testQuestionQueue \
        -only-testing:NavigationTests/NavigationTests/testStableTurn \
        -only-testing:NavigationTests/NavigationTests/testAnswerSelect \
        -only-testing:NavigationTests/NavigationTests/testExecutionSummary \
        -only-testing:NavigationTests/NavigationTests/testSettingsSections \
        -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse \
        -only-testing:NavigationTests/NavigationTests/testHaviStatusOpensActivity \
        -only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity \
        -only-testing:NavigationTests/NavigationTests/testHomeInputClearance \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening
elif [[ "${1:-}" = --island ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testHaviStatusOpensActivity \
        -only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity \
        -only-testing:NavigationTests/NavigationTests/testStableTurn \
        -only-testing:NavigationTests/NavigationTests/testHomeInputClearance \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening
elif [[ "${1:-}" = --answers && "${PREVIEW_FOCUSED:-}" = true ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testComputerFileReview \
        -only-testing:NavigationTests/NavigationTests/testFileReview \
        -only-testing:NavigationTests/NavigationTests/testAnswerSources
elif [[ "${1:-}" = --answers ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testQuestionQueue \
        -only-testing:NavigationTests/NavigationTests/testApprovalScopes \
        -only-testing:NavigationTests/NavigationTests/testComputerFileReview \
        -only-testing:NavigationTests/NavigationTests/testFileReview \
        -only-testing:NavigationTests/NavigationTests/testPhotoGroup \
        -only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity \
        -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse \
        -only-testing:NavigationTests/NavigationTests/testOpenThreadFromTools \
        -only-testing:NavigationTests/NavigationTests/testAnswerSelect \
        -only-testing:NavigationTests/NavigationTests/testAnswerSources \
        -only-testing:NavigationTests/NavigationTests/testAnswerProgram \
        -only-testing:NavigationTests/NavigationTests/testStableTurn
elif [[ "${1:-}" = --profile ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testSettingsSearchAndProfile \
        -only-testing:NavigationTests/NavigationTests/testProfileDraft \
        -only-testing:NavigationTests/NavigationTests/testUsagePeriods
elif [[ "${1:-}" = --havi ]]; then
    checks=(-only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity
            -only-testing:NavigationTests/NavigationTests/testHaviTopicOpensOutsideSheet)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        checks+=(-only-testing:NavigationTests/NavigationTests/testStableTurn
                 -only-testing:NavigationTests/NavigationTests/testHomeInputClearance
                 -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove
                 -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening)
    fi
    run_checks "${checks[@]}"
elif [[ "${1:-}" = --settings ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testRemoveImmediatelyAfterPin \
        -only-testing:NavigationTests/NavigationTests/testUnpinSelectedTab \
        -only-testing:NavigationTests/NavigationTests/testWorkspaceHeader \
        -only-testing:NavigationTests/NavigationTests/testProfileDraft \
        -only-testing:NavigationTests/NavigationTests/testQuestionQueue \
        -only-testing:NavigationTests/NavigationTests/testFocusAndDismiss \
        -only-testing:NavigationTests/NavigationTests/testSidebarKeepsControlsFixed \
        -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse \
        -only-testing:NavigationTests/NavigationTests/testSettingsSections \
        -only-testing:NavigationTests/NavigationTests/testSettingsSearchAndProfile \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes \
        -only-testing:NavigationTests/NavigationTests/testStableTurn \
        -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove
elif [[ "${1:-}" = --turns ]]; then
    checks=(-only-testing:NavigationTests/NavigationTests/testStableTurn
            -only-testing:NavigationTests/NavigationTests/testApprovalScopes
            -only-testing:NavigationTests/NavigationTests/testHomeInputClearance
            -only-testing:NavigationTests/NavigationTests/testInlineSend
            -only-testing:NavigationTests/NavigationTests/testExecutionSummary
            -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse
            -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening)
    if [[ "${PREVIEW_FOCUSED:-}" = true ]]; then
        checks+=(-only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity
                 -only-testing:NavigationTests/NavigationTests/testHaviTopicOpensOutsideSheet
                 -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove)
    fi
    run_checks "${checks[@]}"
elif [[ "${1:-}" = --gestures && "${PREVIEW_FOCUSED:-}" = true ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove \
        -only-testing:NavigationTests/NavigationTests/testWorkspaceHeader \
        -only-testing:NavigationTests/NavigationTests/testHaviStatusOpensActivity \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes \
        -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening \
        -only-testing:NavigationTests/NavigationTests/testRemoveImmediatelyAfterPin
elif [[ "${1:-}" = --gestures ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testSidebarKeepsControlsFixed \
        -only-testing:NavigationTests/NavigationTests/testHaviProfileShowsActivity \
        -only-testing:NavigationTests/NavigationTests/testLongPressAndRemove \
        -only-testing:NavigationTests/NavigationTests/testUnpinSelectedTab \
        -only-testing:NavigationTests/NavigationTests/testSidebarSwipeAndReverse \
        -only-testing:NavigationTests/NavigationTests/testOpenThreadFromTools \
        -only-testing:NavigationTests/NavigationTests/testRemoveImmediatelyAfterPin \
        -only-testing:NavigationTests/NavigationTests/testRemovePinnedCard \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening
elif [[ "${1:-}" = --navigation ]]; then
    run_checks
elif [[ "${1:-}" = --sessions ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testInlineSend \
        -only-testing:NavigationTests/NavigationTests/testExecutionSummary \
        -only-testing:NavigationTests/NavigationTests/testHomeModelControl \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening
elif [[ "${1:-}" = --home && "${PREVIEW_FOCUSED:-}" = true ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testWorkspaceHeader \
        -only-testing:NavigationTests/NavigationTests/testInlineSend \
        -only-testing:NavigationTests/NavigationTests/testHomeInputClearance \
        -only-testing:NavigationTests/NavigationTests/testHaviTopicOpensOutsideSheet \
        -only-testing:NavigationTests/NavigationTests/testStableTurn
elif [[ "${1:-}" = --home ]]; then
    run_checks -only-testing:NavigationTests/NavigationTests/testHomeInputClearance \
        -only-testing:NavigationTests/NavigationTests/testRecentStackExpandsBeforeOpening \
        -only-testing:NavigationTests/NavigationTests/testQuestionQueue \
        -only-testing:NavigationTests/NavigationTests/testHomeModelControl \
        -only-testing:NavigationTests/NavigationTests/testOpenThreadFromTools \
        -only-testing:NavigationTests/NavigationTests/testHomeStackSwipes
fi
